#!/usr/bin/env python3
"""Lab Monitor history recorder.

Runs on the Pi all the time, so charts can show the last hour, day or week even
when the Mac app was closed. Every SAMPLE_EVERY seconds it reads the same
counters the collector does, turns them into the same numbers the app charts
(CPU %, bytes/s, requests/min...), and saves one average per minute to SQLite,
plus hourly averages for long windows. Rows older than KEEP_DAYS are deleted. Standard library only.

The Mac app installs it (see HistoryStore.swift) into ~/.local/share/lab-monitor
next to a copy of collector.py, whose functions it reuses:

    recorder.py install '<config json>' <version>   save config, add the cron line, (re)start
    recorder.py run                                  the recording loop (exits if one is already running)
    recorder.py query <seconds> <points>             print the last <seconds> as JSON

No root and no systemd unit: a user crontab line starts `run` every minute,
which exits at once while another copy holds the lock. That also brings it
back after a reboot or a crash.

Metric keys match `Metric` in History.swift.
"""
import fcntl
import json
import os
import signal
import sqlite3
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import collector  # noqa: E402  (the copy installed next to this file)

DB_PATH = os.path.join(HERE, "history.db")
CONFIG_PATH = os.path.join(HERE, "config.json")
VERSION_PATH = os.path.join(HERE, "version")
LOCK_PATH = os.path.join(HERE, "recorder.lock")
LOG_PATH = os.path.join(HERE, "recorder.log")
CRON_TAG = "# lab-monitor recorder"

SAMPLE_EVERY = 10       # seconds between readings
BUCKET = 60             # seconds per stored row
KEEP_DAYS = 30
CONTAINER_LIST_EVERY = 60   # docker inspect is the slow part, so the container list is cached
ROUTER_ENV_EVERY = 300


# ------------------------------------------------------------------ maths --
def cpu_percent(prev_jiffies, jiffies):
    """[total, idle] counters (first row = all cores) -> CPU % since the last reading."""
    if not prev_jiffies or not jiffies:
        return None
    (t0, i0), (t1, i1) = prev_jiffies[0], jiffies[0]
    total = t1 - t0
    if total <= 0:
        return None
    return max(0.0, min(100.0, 100 * (1 - (i1 - i0) / total)))


def counter_rate(prev, cur, dt):
    """Per-second rate of a counter, or None when it's missing or went backwards (a restart)."""
    if prev is None or cur is None or dt <= 0 or cur < prev:
        return None
    return (cur - prev) / dt


def sample_values(prev, cur):
    """Two readings -> {metric key: value}. Mirrors RateTracker.ingest in the app."""
    out = {}
    h = cur["host"]
    out["host.temp"] = h.get("temp_c")
    total, avail = h.get("mem_total"), h.get("mem_available")
    if total and avail is not None:
        out["host.mem"] = (total - avail) / total * 100
    out["router.wan.ping"] = cur.get("ping_ms")
    if prev is None:
        return {k: v for k, v in out.items() if v is not None}

    dt = cur["t"] - prev["t"]
    out["host.cpu"] = cpu_percent(prev["host"].get("cpu_jiffies"), h.get("cpu_jiffies"))

    ifs, pifs = cur["interfaces"], prev["interfaces"]
    def if_rate(name, field):
        return counter_rate((pifs.get(name) or {}).get(field), (ifs.get(name) or {}).get(field), dt)
    lan, wan = cur.get("lan_if"), cur.get("wan_if")
    if lan and wan:
        # From the LAN devices' side: the Pi transmitting on the LAN port = devices downloading.
        out["router.lan.down"] = if_rate(lan, "tx_bytes")
        out["router.lan.up"] = if_rate(lan, "rx_bytes")
        out["router.wan.down"] = if_rate(wan, "rx_bytes")
        out["router.wan.up"] = if_rate(wan, "tx_bytes")

    cores = max(h.get("cpu_count") or 1, 1)
    for name, u in cur["containers"].items():
        p = prev["containers"].get(name)
        if not u:
            continue
        out[f"ctr.mem.{name}"] = u.get("mem_bytes")
        if not p:
            continue
        cpu = counter_rate(p.get("cpu_usec"), u.get("cpu_usec"), dt)
        out[f"ctr.cpu.{name}"] = cpu / 1e6 / cores * 100 if cpu is not None else None
        r = counter_rate(p.get("io_read"), u.get("io_read"), dt)
        w = counter_rate(p.get("io_write"), u.get("io_write"), dt)
        out[f"ctr.disk.{name}"] = (r or 0) + (w or 0) if r is not None or w is not None else None
        rx = counter_rate(p.get("net_rx"), u.get("net_rx"), dt)
        tx = counter_rate(p.get("net_tx"), u.get("net_tx"), dt)
        out[f"ctr.net.{name}"] = rx + (tx or 0) if rx is not None else None

    for name, m in cur["tunnels"].items():
        pm = prev["tunnels"].get(name)
        if not pm:
            continue
        req = counter_rate(pm.get("total_requests"), m.get("total_requests"), dt)
        if req is None:
            continue
        out[f"tunnel.req.{name}"] = req * 60
        out[f"tunnel.5xx.{name}"] = max(0.0, counter_rate(pm.get("count5xx", 0), m.get("count5xx", 0), dt) or 0) * 60
    return {k: v for k, v in out.items() if v is not None}


class Minute:
    """Collects readings and hands back one average per key when a minute ends."""

    def __init__(self):
        self.start = None
        self.sums = {}

    def add(self, t, values):
        """Adds one reading; returns (minute start, {key: mean}) for a minute that just finished, else None."""
        start = int(t // BUCKET * BUCKET)
        done = None
        if self.start is not None and start != self.start and self.sums:
            done = (self.start, {k: s / n for k, (s, n) in self.sums.items()})
            self.sums = {}
        self.start = start
        for k, v in values.items():
            s, n = self.sums.get(k, (0.0, 0))
            self.sums[k] = (s + v, n + 1)
        return done


# --------------------------------------------------------------- database --
# Two tables with the same shape: `samples` has one row per key per minute, and
# `hourly` the averages of whole hours. Long windows read `hourly`, so a 30-day
# chart reads ~720 rows a key instead of ~43,000.
HOUR = 3600
HOURLY_FROM = 15  # minutes per chart point at which a query switches to the hourly table


def open_db(path=DB_PATH):
    db = sqlite3.connect(path)
    for table in ("samples", "hourly"):
        db.execute(f"CREATE TABLE IF NOT EXISTS {table} (key TEXT NOT NULL, t INTEGER NOT NULL, v REAL NOT NULL, "
                   "PRIMARY KEY (key, t)) WITHOUT ROWID")
        db.execute(f"CREATE INDEX IF NOT EXISTS {table}_t ON {table} (t)")
    return db


def write_minute(db, start, values):
    with db:
        db.executemany("INSERT OR REPLACE INTO samples (key, t, v) VALUES (?, ?, ?)",
                       [(k, start, v) for k, v in values.items()])


def roll_up(db, now):
    """Averages every finished hour not yet in `hourly` (redoing the newest one, in case
    minutes arrived after it was rolled up). Cheap to call often."""
    newest = db.execute("SELECT MAX(t) FROM hourly").fetchone()[0]
    since = newest if newest is not None else 0
    with db:
        db.execute("INSERT OR REPLACE INTO hourly (key, t, v) "
                   "SELECT key, (t / ?) * ? AS h, AVG(v) FROM samples WHERE t >= ? AND t < ? GROUP BY key, h",
                   (HOUR, HOUR, since, int(now) // HOUR * HOUR))


def prune(db, now, keep_days=KEEP_DAYS):
    with db:
        for table in ("samples", "hourly"):
            db.execute(f"DELETE FROM {table} WHERE t < ?", (int(now - keep_days * 86400),))


def query(db, seconds, points, now):
    """The last `seconds`, averaged into at most ~`points` buckets per key.

    Each point is stamped with its bucket's start time. Buckets are whole minutes,
    or whole hours (read from `hourly`) once a point would cover HOURLY_FROM minutes.
    The hour in progress isn't in `hourly` yet; the app's live readings cover it.
    """
    seconds = max(int(seconds), BUCKET)
    per = max(1, -(-seconds // max(int(points), 1) // BUCKET))  # minutes per bucket, rounded up
    table, size = ("samples", per * BUCKET) if per < HOURLY_FROM else ("hourly", -(-per // 60) * HOUR)
    since = int(now - seconds)
    rows = db.execute(f"SELECT key, (t / ?) * ? AS b, AVG(v) FROM {table} WHERE t >= ? "
                      "GROUP BY key, b ORDER BY key, b", (size, size, since))
    series = {}
    for key, b, v in rows:
        series.setdefault(key, []).append([b, round(v, 3)])
    return {"bucket": size, "series": series}


# ---------------------------------------------------------------- reading --
class Reader:
    """Takes cheap readings, caching the slow lookups (container list, router env)."""

    def __init__(self, config):
        collector.CONFIG.update({k: v for k, v in config.items() if k in collector.DEFAULTS})
        self.ctrs, self.ctrs_at = [], 0
        self.env, self.env_at = None, 0

    def containers(self, now):
        stale = now - self.ctrs_at > CONTAINER_LIST_EVERY
        # a running container whose cgroup is gone was restarted with a new id
        if not stale and any(c["state"] == "running" and collector.container_usage(c) is None for c in self.ctrs):
            stale = True
        if stale:
            self.ctrs, self.ctrs_at = collector.containers(), now
        return self.ctrs

    def router_ifs(self, now):
        if self.env is None or now - self.env_at > ROUTER_ENV_EVERY:
            self.env, self.env_at = collector.router_env(), now
        return self.env.get("LAN_IF"), self.env.get("WAN_IF")

    def read(self):
        collector.ERRORS.clear()  # the collector appends to this forever otherwise
        now = time.time()
        ctrs = self.containers(now)
        lan, wan = self.router_ifs(now)
        tunnels = {}
        for t in collector.tunnel_sources(ctrs):
            m = t.get("metrics")
            if m and m.get("total_requests") is not None:
                codes = m.get("codes") or {}
                tunnels[t["name"]] = {"total_requests": m["total_requests"],
                                      "count5xx": sum(v for k, v in codes.items() if k.startswith("5"))}
        return {
            "t": time.time(),
            "host": collector.host_counters(),
            "interfaces": {i["name"]: i for i in collector.interface_counters()},
            "lan_if": lan, "wan_if": wan,
            "ping_ms": collector.ping(collector.CONFIG["ping_target"])["avg_ms"],
            "containers": {c["name"]: collector.container_usage(c) for c in ctrs},
            "tunnels": tunnels,
        }


def record_forever():
    lock = open(LOCK_PATH, "a+")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return  # another recorder is running
    lock.seek(0)
    lock.truncate()
    lock.write(str(os.getpid()))
    lock.flush()

    config = {}
    try:
        with open(CONFIG_PATH) as f:
            config = json.load(f)
    except (OSError, ValueError):
        pass
    reader, minute, db = Reader(config), Minute(), open_db()
    prev, last_hourly = None, 0
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    while True:
        started = time.time()
        try:
            cur = reader.read()
            done = minute.add(cur["t"], sample_values(prev, cur))
            if done:
                write_minute(db, *done)
            prev = cur
            if started // HOUR != last_hourly // HOUR:  # once an hour, and once at start-up
                roll_up(db, started)
                prune(db, started)
                last_hourly = started
        except Exception as e:  # keep recording; one bad reading shouldn't stop history
            log(f"reading failed: {e!r}")
        time.sleep(max(1.0, SAMPLE_EVERY - (time.time() - started)))


def log(msg):
    try:
        if os.path.exists(LOG_PATH) and os.path.getsize(LOG_PATH) > 256_000:
            os.replace(LOG_PATH, LOG_PATH + ".old")
        with open(LOG_PATH, "a") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")
    except OSError:
        pass


# ---------------------------------------------------------------- install --
def cron_line():
    return f"* * * * * {sys.executable} {os.path.join(HERE, 'recorder.py')} run >/dev/null 2>&1 {CRON_TAG}"


def with_cron_line(crontab, line):
    """Returns the crontab text with our line in it exactly once (replacing an older one)."""
    kept = [ln for ln in crontab.splitlines() if CRON_TAG not in ln]
    return "\n".join(kept + [line]) + "\n"


def stop_running():
    try:
        pid = int(open(LOCK_PATH).read().strip() or 0)
    except (OSError, ValueError):
        return
    if pid:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            return
        for _ in range(50):  # wait until it lets go of the lock
            try:
                os.kill(pid, 0)
            except OSError:
                return
            time.sleep(0.1)


def install(config_json, version):
    with open(CONFIG_PATH, "w") as f:
        f.write(config_json)
    current = subprocess.run(["crontab", "-l"], capture_output=True, text=True).stdout
    subprocess.run(["crontab", "-"], input=with_cron_line(current, cron_line()), text=True, check=True)
    stop_running()  # so the new code and settings take effect now, not on the next cron tick
    subprocess.Popen([sys.executable, os.path.join(HERE, "recorder.py"), "run"],
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)
    with open(VERSION_PATH, "w") as f:
        f.write(version)


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "run":
        record_forever()
    elif cmd == "install":
        install(sys.argv[2], sys.argv[3])
    elif cmd == "query":
        version = open(VERSION_PATH).read().strip() if os.path.exists(VERSION_PATH) else ""
        out = query(open_db(), float(sys.argv[2]), int(sys.argv[3]), time.time()) if os.path.exists(DB_PATH) \
            else {"bucket": BUCKET, "series": {}}
        out["version"] = version
        json.dump(out, sys.stdout, separators=(",", ":"))
    else:
        sys.exit(f"usage: {sys.argv[0]} run | install <config> <version> | query <seconds> <points>")


if __name__ == "__main__":
    main()
