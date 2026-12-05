#!/usr/bin/env python3
"""Pi Monitor collector.

Prints ONE JSON snapshot of the Pi to stdout and exits. The Mac app streams this
file over SSH every poll (`ssh raspberrypi python3 - < collector.py`), so nothing has
to be installed on the Pi. Standard library only.

Privacy rule: this never outputs container environment variables or command
lines (your API keys and tunnel tokens live there). Log lines are scrubbed of
anything token-shaped before they leave the Pi.
"""
import json
import os
import re
import socket
import struct
import subprocess
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

# ---------------------------------------------------------------- settings --
ROUTER_CONTAINER = "ps5-router"
HTTP_CHECKS = [  # local service health endpoints (from the Pi itself)
    {"name": "Web app", "url": "http://127.0.0.1:8080/health", "container": "webapp-api-1"},
    {"name": "Minecraft admin", "url": "http://127.0.0.1:8081/healthz", "container": "admin"},
    {"name": "Minecraft play site", "url": "http://127.0.0.1:8082/", "container": "play"},
]
MINECRAFT_CONTAINER = "mc-server"
MINECRAFT_STATUS_PORT = 25565  # lazymc's public port: answers status pings without waking Paper
MINECRAFT_DIR = os.path.expanduser("~/minecraft_server")
MINECRAFT_BACKUPS = os.path.expanduser("~/backups/minecraft")
UPDATER_CONTAINER = "webapp-updater-1"
CLOUDFLARED_PORTS = range(20241, 20246)  # cloudflared's default metrics ports
PING_TARGET = "1.1.1.1"

ERRORS = []


# ----------------------------------------------------------------- helpers --
def run(cmd, timeout=10):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.stdout
    except Exception as e:  # missing binary, timeout...
        ERRORS.append(f"{cmd[0]}: {e}")
        return ""


def read(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except Exception:
        return default


def to_int(s, default=None):
    try:
        return int(s)
    except Exception:
        return default


SECRET_RE = re.compile(r"(eyJ[A-Za-z0-9_\-=.]{20,}|(?i:(token|secret|password|key)[=: ]+)\S+)")


def scrub(line):
    return SECRET_RE.sub("<redacted>", line)


UNITS = {"b": 1, "kb": 1e3, "mb": 1e6, "gb": 1e9, "tb": 1e12,
         "kib": 1024, "mib": 1024 ** 2, "gib": 1024 ** 3, "tib": 1024 ** 4}


def parse_size(s):
    m = re.match(r"\s*([\d.]+)\s*([a-zA-Z]*)", s or "")
    if not m:
        return None
    return int(float(m.group(1)) * UNITS.get(m.group(2).lower(), 1))


def pair(s):
    """'609MB / 800MB' -> (609000000, 800000000)"""
    parts = (s or "").split("/")
    if len(parts) != 2:
        return None, None
    return parse_size(parts[0]), parse_size(parts[1])


def iso_to_epoch(s):
    if not s or s.startswith("0001"):
        return None
    s = re.sub(r"(\.\d{6})\d*", r"\1", s).replace("Z", "+00:00")
    try:
        return datetime.fromisoformat(s).timestamp()
    except Exception:
        return None


def http_get(url, timeout=3):
    t0 = time.time()
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return r.status, r.read(), (time.time() - t0) * 1000
    except urllib.error.HTTPError as e:
        return e.code, b"", (time.time() - t0) * 1000
    except Exception:
        return None, b"", None


# -------------------------------------------------------------------- host --
def cpu_times():
    lines = read("/proc/stat").splitlines()
    out = []
    for ln in lines:
        if ln.startswith("cpu"):
            v = [int(x) for x in ln.split()[1:]]
            idle = v[3] + v[4]
            out.append((sum(v), idle))
    return out


def host():
    # Raw CPU counters: the app diffs two polls to get CPU %, so the
    # collector's own work (docker stats etc.) doesn't skew the number.
    jiffies = cpu_times()

    mem = {}
    for ln in read("/proc/meminfo").splitlines():
        k, _, v = ln.partition(":")
        mem[k] = int(v.split()[0]) * 1024
    st = os.statvfs("/")
    throttled = run(["vcgencmd", "get_throttled"])
    m = re.search(r"0x[0-9a-fA-F]+", throttled)
    fan = None
    for root, _, files in os.walk("/sys/devices/platform/cooling_fan"):
        if "fan1_input" in files:
            fan = to_int(read(os.path.join(root, "fan1_input")))
            break
    os_name = ""
    for ln in read("/etc/os-release").splitlines():
        if ln.startswith("PRETTY_NAME="):
            os_name = ln.split("=", 1)[1].strip('"')
    return {
        "hostname": socket.gethostname(),
        "model": read("/proc/device-tree/model").rstrip("\x00"),
        "os": os_name,
        "kernel": os.uname().release,
        "uptime_s": float(read("/proc/uptime", "0").split()[0]),
        "load": list(os.getloadavg()),
        "cpu_jiffies": [list(j) for j in jiffies],  # [total, idle]; first = all cores
        "cpu_count": max(len(jiffies) - 1, 1),
        "cpu_mhz": (to_int(read("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq"), 0) or 0) // 1000,
        "cpu_max_mhz": (to_int(read("/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq"), 0) or 0) // 1000,
        "temp_c": (to_int(read("/sys/class/thermal/thermal_zone0/temp"), 0) or 0) / 1000,
        "throttled": int(m.group(0), 16) if m else None,
        "fan_rpm": fan,
        "mem_total": mem.get("MemTotal"),
        "mem_available": mem.get("MemAvailable"),
        "swap_total": mem.get("SwapTotal"),
        "swap_free": mem.get("SwapFree"),
        "disk_total": st.f_blocks * st.f_frsize,
        "disk_free": st.f_bavail * st.f_frsize,
        "memory_cgroup": "memory" in read("/sys/fs/cgroup/cgroup.controllers").split(),
    }


def interfaces():
    out = []
    addrs = {}
    try:
        for i in json.loads(run(["ip", "-j", "-4", "addr"]) or "[]"):
            addrs[i["ifname"]] = [f'{a["local"]}/{a["prefixlen"]}' for a in i.get("addr_info", [])]
    except Exception:
        pass
    for name in sorted(os.listdir("/sys/class/net")):
        if name == "lo" or name.startswith(("veth", "br-", "docker")):
            continue
        base = f"/sys/class/net/{name}"
        out.append({
            "name": name,
            "state": read(f"{base}/operstate"),
            "carrier": read(f"{base}/carrier") == "1",
            "speed_mbps": to_int(read(f"{base}/speed")),
            "mac": read(f"{base}/address"),
            "rx_bytes": to_int(read(f"{base}/statistics/rx_bytes"), 0),
            "tx_bytes": to_int(read(f"{base}/statistics/tx_bytes"), 0),
            "addrs": addrs.get(name, []),
        })
    return out


def wifi():
    # nmcli -t escapes ':' inside values as '\:'
    for ln in run(["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,RATE,CHAN", "dev", "wifi", "list", "--rescan", "no"]).splitlines():
        f = [x.replace("\\:", ":") for x in re.split(r"(?<!\\):", ln)]
        if len(f) >= 5 and f[0] == "*":
            return {"ssid": f[1], "signal": to_int(f[2]), "rate": f[3], "channel": to_int(f[4])}
    return None


def ping(target, count=3):
    out = run(["ping", "-c", str(count), "-i", "0.2", "-W", "1", "-q", target], timeout=6)
    loss = re.search(r"([\d.]+)% packet loss", out)
    rtt = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)", out)
    return {
        "target": target,
        "loss_pct": float(loss.group(1)) if loss else 100.0,
        "min_ms": float(rtt.group(1)) if rtt else None,
        "avg_ms": float(rtt.group(2)) if rtt else None,
        "max_ms": float(rtt.group(3)) if rtt else None,
    }


def default_gateway():
    try:
        for r in json.loads(run(["ip", "-j", "route", "show", "default"]) or "[]"):
            return r.get("gateway"), r.get("dev")
    except Exception:
        pass
    return None, None


# ------------------------------------------------------------------ docker --
INSPECT_FMT = (
    '{"id":{{json .Id}},"name":{{json .Name}},"image":{{json .Config.Image}},'
    '"state":{{json .State.Status}},'
    # Docker 29 errors on missing map keys, so optional fields go through `index`
    '"health":{{with index .State "Health"}}{{json .Status}}{{else}}null{{end}},'
    '"started":{{json .State.StartedAt}},"finished":{{json .State.FinishedAt}},'
    '"exit_code":{{.State.ExitCode}},"restarts":{{.RestartCount}},'
    '"policy":{{json .HostConfig.RestartPolicy.Name}},"network":{{json .HostConfig.NetworkMode}},'
    '"project":{{json (index .Config.Labels "com.docker.compose.project")}},'
    '"service":{{json (index .Config.Labels "com.docker.compose.service")}},'
    '"ports":{{json .NetworkSettings.Ports}},'
    '"ips":[{{range $k, $v := .NetworkSettings.Networks}}{{json $v.IPAddress}},{{end}}""],'
    # only a yes/no about tokens on the command line -- never the value itself
    '"token_in_args":{{range index .Config "Cmd"}}{{if eq . "--token"}}true,{{end}}{{end}}false}'
)


def containers():
    ids = run(["docker", "ps", "-aq", "--no-trunc"]).split()
    if not ids:
        return []
    out = []
    for ln in run(["docker", "inspect", "--format", INSPECT_FMT] + ids).splitlines():
        try:
            c = json.loads(ln.replace("true,false}", "true}"))
        except Exception:
            continue
        c["name"] = c["name"].lstrip("/")
        c["ips"] = [i for i in c.get("ips", []) if i]
        c["started_at"] = iso_to_epoch(c.pop("started"))
        c["finished_at"] = iso_to_epoch(c.pop("finished"))
        c["ports"] = sorted({
            f'{b["HostPort"]}->{k}' for k, v in (c.get("ports") or {}).items() for b in (v or []) if b.get("HostPort")
        })
        out.append(c)
    return out


def docker_stats():
    stats = {}
    for ln in run(["docker", "stats", "--no-stream", "--no-trunc", "--format", "{{json .}}"], timeout=15).splitlines():
        try:
            s = json.loads(ln)
        except Exception:
            continue
        mem_used, mem_limit = pair(s.get("MemUsage"))
        rx, tx = pair(s.get("NetIO"))
        br, bw = pair(s.get("BlockIO"))
        stats[s["ID"]] = {
            "cpu_pct": float(s.get("CPUPerc", "0").rstrip("%") or 0),
            "mem_used": mem_used, "mem_limit": mem_limit,
            "net_rx": rx, "net_tx": tx, "block_read": br, "block_write": bw,
            "pids": to_int(s.get("PIDs")),
        }
    return stats


# ------------------------------------------------------------------ router --
def router_env():
    env = {"LAN_IF": "eth0", "WAN_IF": "wlan0", "LAN_ADDR": "192.168.50.1/24", "LAN_NET": "192.168.50.0/24"}
    raw = run(["docker", "inspect", "-f", "{{range .Config.Env}}{{println .}}{{end}}", ROUTER_CONTAINER])
    for ln in raw.splitlines():  # keep ONLY the four router keys
        k, _, v = ln.partition("=")
        if k in env:
            env[k] = v
    return env


def router():
    env = router_env()
    script = (
        "cat /var/lib/misc/dnsmasq.leases 2>/dev/null; echo @@; "
        f"conntrack -L -s {env['LAN_NET']} 2>/dev/null; echo @@; "
        "cat /proc/sys/net/netfilter/nf_conntrack_count /proc/sys/net/netfilter/nf_conntrack_max; echo @@; "
        f"iptables -t nat -S POSTROUTING | grep -F -- '{env['LAN_NET']}'; iptables -S DOCKER-USER | grep -F -- '-A'; echo @@; "
        "pidof dnsmasq"
    )
    raw = run(["docker", "exec", ROUTER_CONTAINER, "sh", "-c", script])
    parts = (raw.split("@@\n") + ["", "", "", "", ""])[:5]

    leases = []
    for ln in parts[0].splitlines():
        f = ln.split()
        if len(f) >= 4:
            leases.append({"expires": to_int(f[0]), "mac": f[1], "ip": f[2], "hostname": None if f[3] == "*" else f[3]})

    lan_ip = env["LAN_ADDR"].split("/")[0]
    flows = []
    for ln in parts[1].splitlines():
        f = ln.split()
        if not f:
            continue
        kv = re.findall(r"(\w+)=(\S+)", ln)
        first = {}
        reply = {}
        for k, v in kv:  # first src/dst = original direction, second = reply
            (reply if k in first else first)[k] = v
        if first.get("src") == lan_ip:
            continue  # the Pi's own LAN chatter (mDNS etc.)
        state = next((x for x in f[3:5] if x.isupper() and "=" not in x), None)
        flows.append({
            "proto": f[0], "src": first.get("src"), "dst": first.get("dst"),
            "sport": to_int(first.get("sport")), "dport": to_int(first.get("dport")),
            "state": state, "nat_ip": reply.get("dst"),
            "assured": "[ASSURED]" in ln, "ttl": to_int(f[2]),
        })

    counts = parts[2].split()
    rules = [r for r in parts[3].splitlines() if r.strip()]

    neigh = {}
    try:
        for n in json.loads(run(["ip", "-j", "neigh", "show", "dev", env["LAN_IF"]]) or "[]"):
            neigh[n.get("dst")] = (n.get("state") or ["?"])[0]
    except Exception:
        pass
    for l in leases:
        l["reachability"] = neigh.get(l["ip"])

    # DNS queries + DHCP events from the last 30 minutes of dnsmasq's log
    queries, dhcp = [], []
    log = run(["docker", "logs", "--timestamps", "--since", "30m", ROUTER_CONTAINER], timeout=8)
    log += run(["sh", "-c", f"docker logs --timestamps --since 30m {ROUTER_CONTAINER} 2>&1 >/dev/null"], timeout=8)
    for ln in log.splitlines():
        ts = iso_to_epoch(ln.split(" ", 1)[0])
        q = re.search(r"query\[(\w+)\] (\S+) from (\S+)", ln)
        if q:
            queries.append({"t": ts, "type": q.group(1), "name": q.group(2), "client": q.group(3)})
            continue
        d = re.search(r"(DHCP\w+)\((\w+)\) (\S+)(?: (\S+))?", ln)
        if d and d.group(1) in ("DHCPACK", "DHCPDISCOVER", "DHCPRELEASE", "DHCPNAK"):
            dhcp.append({"t": ts, "event": d.group(1), "ip": d.group(3), "mac": d.group(4)})
    queries.sort(key=lambda q: q["t"] or 0)
    dhcp.sort(key=lambda d: d["t"] or 0)

    return {
        "container": ROUTER_CONTAINER,
        "lan_if": env["LAN_IF"], "wan_if": env["WAN_IF"],
        "lan_addr": env["LAN_ADDR"], "lan_net": env["LAN_NET"],
        "dnsmasq_running": bool(parts[4].strip()),
        "ip_forward": read("/proc/sys/net/ipv4/ip_forward") == "1",
        "leases": leases,
        "flows": flows,
        "conntrack_count": to_int(counts[0]) if counts else None,
        "conntrack_max": to_int(counts[1]) if len(counts) > 1 else None,
        "rules": rules,
        "dns_queries": queries[-300:],
        "dhcp_events": dhcp[-30:],
    }


# -------------------------------------------------------------- cloudflare --
def parse_metrics(text):
    m = {"codes": {}, "locations": []}
    for ln in text.splitlines():
        if ln.startswith("#") or not ln.strip():
            continue
        name, _, val = ln.rpartition(" ")
        try:
            v = float(val)
        except ValueError:
            continue
        if name.startswith("build_info"):
            ver = re.search(r'[{,]version="([^"]+)"', name)  # not goversion=
            m["version"] = ver.group(1) if ver else None
        elif name == "cloudflared_tunnel_ha_connections":
            m["ha_connections"] = int(v)
        elif name == "cloudflared_tunnel_total_requests":
            m["total_requests"] = int(v)
        elif name == "cloudflared_tunnel_request_errors":
            m["request_errors"] = int(v)
        elif name == "cloudflared_tunnel_concurrent_requests_per_tunnel":
            m["concurrent_requests"] = int(v)
        elif name.startswith("cloudflared_tunnel_response_by_code"):
            code = re.search(r'status_code="(\d+)"', name)
            if code:
                m["codes"][code.group(1)] = int(v)
        elif name.startswith("cloudflared_tunnel_server_locations") and v >= 1:
            loc = re.search(r'edge_location="([^"]+)"', name)
            if loc:
                m["locations"].append(loc.group(1))
        elif name == "process_start_time_seconds":
            m["process_start"] = v
    return m


def probe_metrics(host, port):
    status, body, _ = http_get(f"http://{host}:{port}/ready", timeout=1.5)
    if status is None:
        return None
    try:
        ready = json.loads(body or b"{}")
    except Exception:
        ready = {}
    _, mbody, _ = http_get(f"http://{host}:{port}/metrics", timeout=2)
    m = parse_metrics(mbody.decode(errors="replace"))
    m.update({
        "endpoint": f"{host}:{port}",
        "ready": status == 200,
        "ready_connections": ready.get("readyConnections"),
        "connector_id": ready.get("connectorId"),
    })
    return m


def tunnel_log_summary(lines):
    registered = terminated = 0
    recent = []
    outdated = None
    for ln in lines:
        if "Registered tunnel connection" in ln:
            registered += 1
        if "Connection terminated" in ln:
            terminated += 1
        if " ERR " in ln or " WRN " in ln:
            recent.append(scrub(ln.strip())[:300])
        o = re.search(r"Your version (\S+) is outdated\. We recommend upgrading it to (\S+)", ln)
        if o:
            outdated = o.group(2)
    return {"registered_last_day": registered, "terminated_last_day": terminated,
            "recent_issues": recent[-8:], "latest_version": outdated}


def cloudflare(ctrs):
    tunnels = []
    cf = [c for c in ctrs if "cloudflare/cloudflared" in (c.get("image") or "")]

    # probe every metrics port on the host and inside each bridged cloudflared
    targets = [("127.0.0.1", p) for p in CLOUDFLARED_PORTS]
    for c in cf:
        if c["network"] != "host" and c["state"] == "running":
            targets += [(ip, p) for ip in c["ips"] for p in CLOUDFLARED_PORTS]
    with ThreadPoolExecutor(16) as ex:
        endpoints = [m for m in ex.map(lambda t: probe_metrics(*t), targets) if m]

    def match(start):
        if not start:
            return None
        best = min(endpoints, key=lambda e: abs((e.get("process_start") or 0) - start), default=None)
        if best and abs((best.get("process_start") or 0) - start) < 30:
            endpoints.remove(best)
            return best
        return None

    for c in cf:
        logs = run(["sh", "-c", f"docker logs --since 24h {c['name']} 2>&1"], timeout=10).splitlines()
        tunnels.append({
            "name": c["name"], "kind": "container", "project": c.get("project") or None,
            "state": c["state"], "started_at": c.get("started_at"),
            "token_in_args": c.get("token_in_args", False),
            "metrics": match(c.get("started_at")) if c["state"] == "running" else None,
            **tunnel_log_summary(logs),
        })

    # cloudflared installed directly on the Pi as a systemd service
    show = run(["systemctl", "show", "cloudflared", "-p", "ActiveState,SubState,NRestarts,ExecMainStartTimestampMonotonic,LoadState"])
    props = dict(ln.split("=", 1) for ln in show.splitlines() if "=" in ln)
    if props.get("LoadState") == "loaded":
        boot = time.time() - float(read("/proc/uptime", "0").split()[0])
        start = boot + to_int(props.get("ExecMainStartTimestampMonotonic"), 0) / 1e6
        logs = run(["journalctl", "-u", "cloudflared", "--since", "-24h", "--no-pager", "-o", "cat"], timeout=10).splitlines()
        tunnels.append({
            "name": "cloudflared.service", "kind": "systemd", "project": None,
            "state": f'{props.get("ActiveState")} ({props.get("SubState")})', "started_at": start,
            "token_in_args": False,
            "metrics": match(start),
            **tunnel_log_summary(logs),
        })
    # anything left over we couldn't attribute
    for e in endpoints:
        tunnels.append({"name": f"cloudflared @ {e['endpoint']}", "kind": "unknown", "project": None,
                        "state": "running", "started_at": e.get("process_start"), "token_in_args": False,
                        "metrics": e, "registered_last_day": 0, "terminated_last_day": 0, "recent_issues": [], "latest_version": None})
    return tunnels


# --------------------------------------------------------------- services --
def http_checks():
    out = []
    for c in HTTP_CHECKS:
        status, _, ms = http_get(c["url"])
        out.append({**c, "status": status, "latency_ms": round(ms, 1) if ms else None,
                    "ok": status is not None and status < 500})
    return out


def _varint(n):
    out = b""
    while True:
        b = n & 0x7F
        n >>= 7
        out += struct.pack("B", b | (0x80 if n else 0))
        if not n:
            return out


def _read_varint(sock):
    n = shift = 0
    while True:
        b = sock.recv(1)
        if not b:
            raise IOError("eof")
        n |= (b[0] & 0x7F) << shift
        shift += 7
        if not b[0] & 0x80:
            return n


def minecraft_ping(host, port):
    """Minecraft 'server list ping': players, version, MOTD. No RCON password needed."""
    t0 = time.time()
    try:
        with socket.create_connection((host, port), timeout=3) as s:
            hs = _varint(0) + _varint(767) + _varint(len(host)) + host.encode() + struct.pack(">H", port) + _varint(1)
            s.sendall(_varint(len(hs)) + hs + b"\x01\x00")
            _read_varint(s)
            _read_varint(s)
            length = _read_varint(s)
            data = b""
            while len(data) < length:
                chunk = s.recv(length - len(data))
                if not chunk:
                    break
                data += chunk
        j = json.loads(data)
        desc = j.get("description")
        motd = desc if isinstance(desc, str) else (desc or {}).get("text", "")
        return {
            "online": True, "latency_ms": round((time.time() - t0) * 1000, 1),
            "players_online": j.get("players", {}).get("online"),
            "players_max": j.get("players", {}).get("max"),
            "players": [p.get("name") for p in j.get("players", {}).get("sample", []) or []],
            "version": j.get("version", {}).get("name"), "motd": motd,
        }
    except Exception as e:
        return {"online": False, "error": str(e)[:120]}


def minecraft():
    props = {}
    for ln in read(os.path.join(MINECRAFT_DIR, "server.properties")).splitlines():
        if "=" in ln and not ln.startswith("#"):
            k, v = ln.split("=", 1)
            props[k] = v
    port = to_int(props.get("server-port"), 25565)
    status = minecraft_ping("127.0.0.1", MINECRAFT_STATUS_PORT)
    # lazymc freezes Paper (SIGSTOP, ps state "T") while nobody is playing
    java_state = None
    for ln in run(["docker", "top", MINECRAFT_CONTAINER, "-o", "pid,stat,comm"]).splitlines()[1:]:
        f = ln.split()  # docker top insists on a pid column
        if len(f) >= 3 and f[2] == "java":
            java_state = f[1]
    if java_state is None:
        status["server_state"] = "stopped"
    elif java_state.startswith("T"):
        status["server_state"] = "sleeping"
    else:
        status["server_state"] = "awake"
    backups = []
    try:
        for e in os.scandir(MINECRAFT_BACKUPS):
            if e.is_file() and e.name.endswith((".tar.gz", ".zip", ".tgz")):
                st = e.stat()
                backups.append((st.st_mtime, e.name, st.st_size))
    except Exception:
        pass
    backups.sort()
    return {
        "port": port, "status_port": MINECRAFT_STATUS_PORT, "level": props.get("level-name"), **status,
        "backup_count": len(backups),
        "backup_total_bytes": sum(b[2] for b in backups),
        "latest_backup": {"name": backups[-1][1], "t": backups[-1][0], "bytes": backups[-1][2]} if backups else None,
    }


def updater():
    ln = run(["sh", "-c", f"docker logs --timestamps --tail 1 {UPDATER_CONTAINER} 2>&1"]).strip()
    if not ln:
        return None
    ts, _, msg = ln.partition(" ")
    return {"container": UPDATER_CONTAINER, "last_activity": iso_to_epoch(ts), "last_line": scrub(msg)[:200]}


# -------------------------------------------------------------------- main --
def main():
    t0 = time.time()
    gw, gw_dev = default_gateway()
    with ThreadPoolExecutor(10) as ex:
        f_host = ex.submit(host)
        f_ifs = ex.submit(interfaces)
        f_wifi = ex.submit(wifi)
        f_ping = ex.submit(ping, PING_TARGET)
        f_gw = ex.submit(ping, gw) if gw else None
        f_ctrs = ex.submit(containers)
        f_stats = ex.submit(docker_stats)
        f_router = ex.submit(router)
        f_http = ex.submit(http_checks)
        f_mc = ex.submit(minecraft)
        f_upd = ex.submit(updater)
        ctrs = f_ctrs.result()
        f_cf = ex.submit(cloudflare, ctrs)

        stats = f_stats.result()
        for c in ctrs:
            c["stats"] = stats.get(c["id"])

        snapshot = {
            "schema": 1,
            "t": time.time(),
            "host": f_host.result(),
            "interfaces": f_ifs.result(),
            "wifi": f_wifi.result(),
            "wan": {"internet": f_ping.result(), "gateway": f_gw.result() if f_gw else None, "gateway_ip": gw, "dev": gw_dev},
            "containers": ctrs,
            "router": f_router.result(),
            "tunnels": f_cf.result(),
            "http_checks": f_http.result(),
            "minecraft": f_mc.result(),
            "updater": f_upd.result(),
        }
    snapshot["collector_ms"] = round((time.time() - t0) * 1000)
    snapshot["errors"] = ERRORS
    json.dump(snapshot, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main()
