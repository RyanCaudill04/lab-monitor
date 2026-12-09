"""Tests for recorder.py's maths and database code.

    python3 -m unittest discover -s Tests/collector -v
"""
import importlib.util
import os
import sqlite3
import unittest

HERE = os.path.dirname(__file__)
spec = importlib.util.spec_from_file_location(
    "recorder", os.path.join(HERE, "..", "..", "Sources", "LabMonitor", "Resources", "recorder.py"))
recorder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recorder)


def reading(t, *, jiffies, lan_tx, cpu_usec, requests, errors=0):
    return {
        "t": t,
        "host": {"cpu_jiffies": jiffies, "cpu_count": 4, "temp_c": 50.0,
                 "mem_total": 1000, "mem_available": 250},
        "interfaces": {"eth0": {"rx_bytes": 0, "tx_bytes": lan_tx}, "wlan0": {"rx_bytes": 0, "tx_bytes": 0}},
        "lan_if": "eth0", "wan_if": "wlan0",
        "ping_ms": 12.5,
        "containers": {"web": {"cpu_usec": cpu_usec, "mem_bytes": 2048, "io_read": 0, "io_write": 0,
                               "net_rx": None, "net_tx": None}},
        "tunnels": {"cloudflared": {"total_requests": requests, "count5xx": errors}},
    }


class Values(unittest.TestCase):
    def test_first_reading_has_only_gauges(self):
        v = recorder.sample_values(None, reading(0, jiffies=[[100, 50]], lan_tx=0, cpu_usec=0, requests=0))
        self.assertEqual(v, {"host.temp": 50.0, "host.mem": 75.0, "router.wan.ping": 12.5})

    def test_rates_between_two_readings(self):
        a = reading(0, jiffies=[[1000, 500]], lan_tx=0, cpu_usec=0, requests=100)
        b = reading(10, jiffies=[[2000, 1250]], lan_tx=10_000, cpu_usec=4_000_000, requests=130, errors=1)
        v = recorder.sample_values(a, b)
        self.assertAlmostEqual(v["host.cpu"], 25.0)
        self.assertEqual(v["router.lan.down"], 1000.0)
        self.assertEqual(v["router.lan.up"], 0.0)
        self.assertAlmostEqual(v["ctr.cpu.web"], 10.0)   # 0.4 cores of 4 = 10 % of the Pi
        self.assertEqual(v["ctr.mem.web"], 2048)
        self.assertNotIn("ctr.net.web", v)               # host network: can't be told apart
        self.assertEqual(v["tunnel.req.cloudflared"], 180.0)
        self.assertEqual(v["tunnel.5xx.cloudflared"], 6.0)

    def test_counter_that_went_backwards_is_skipped(self):
        a = reading(0, jiffies=[[1000, 500]], lan_tx=0, cpu_usec=9_000_000, requests=500)
        b = reading(10, jiffies=[[2000, 1000]], lan_tx=0, cpu_usec=1_000, requests=3)
        v = recorder.sample_values(a, b)
        self.assertNotIn("ctr.cpu.web", v)
        self.assertNotIn("tunnel.req.cloudflared", v)


class MinuteAverages(unittest.TestCase):
    def test_hands_back_the_mean_when_the_minute_ends(self):
        m = recorder.Minute()
        self.assertIsNone(m.add(120, {"host.cpu": 10}))
        self.assertIsNone(m.add(150, {"host.cpu": 30}))
        self.assertEqual(m.add(181, {"host.cpu": 99}), (120, {"host.cpu": 20.0}))


class Database(unittest.TestCase):
    def setUp(self):
        self.db = recorder.open_db(":memory:")

    def test_query_downsamples_into_buckets(self):
        now = 10 * 3600
        for i in range(60):  # the last hour, one row a minute, values 0..59
            recorder.write_minute(self.db, now - 3600 + i * 60, {"host.cpu": float(i)})
        out = recorder.query(self.db, 3600, 12, now)
        self.assertEqual(out["bucket"], 300)
        pts = out["series"]["host.cpu"]
        self.assertEqual(len(pts), 12)
        self.assertEqual(pts[0], [now - 3600, 2.0])   # mean of 0..4

    def test_short_window_keeps_every_minute(self):
        recorder.write_minute(self.db, 600, {"a": 1.0})
        recorder.write_minute(self.db, 660, {"a": 3.0})
        self.assertEqual(recorder.query(self.db, 3600, 300, 700)["series"], {"a": [[600, 1.0], [660, 3.0]]})

    def test_roll_up_averages_finished_hours_only(self):
        for m in range(90):  # 10:00 to 11:29
            recorder.write_minute(self.db, 36000 + m * 60, {"a": float(m)})
        recorder.roll_up(self.db, 36000 + 90 * 60)
        self.assertEqual(self.db.execute("SELECT t, v FROM hourly").fetchall(), [(36000, 29.5)])
        for m in range(90, 120):
            recorder.write_minute(self.db, 36000 + m * 60, {"a": float(m)})
        recorder.roll_up(self.db, 36000 + 125 * 60)
        self.assertEqual(self.db.execute("SELECT t, v FROM hourly").fetchall(), [(36000, 29.5), (39600, 89.5)])

    def test_long_windows_read_the_hourly_table(self):
        now = 40 * 86400
        recorder.write_minute(self.db, now - 7200, {"a": 1.0})   # minute rows alone don't count...
        with self.db:
            self.db.execute("INSERT INTO hourly VALUES ('a', ?, 5.0)", (now - 3 * 86400,))
        out = recorder.query(self.db, 30 * 86400, 240, now)
        self.assertEqual(out["bucket"], 3 * 3600)
        self.assertEqual([v for _, v in out["series"]["a"]], [5.0])   # ...only rolled-up hours

    def test_prune_drops_rows_older_than_30_days(self):
        now = 60 * 86400
        recorder.write_minute(self.db, now - 31 * 86400, {"a": 1.0})
        recorder.write_minute(self.db, now - 86400, {"a": 2.0})
        recorder.prune(self.db, now)
        self.assertEqual(self.db.execute("SELECT v FROM samples").fetchall(), [(2.0,)])


class Cron(unittest.TestCase):
    def test_line_is_added_once_and_others_kept(self):
        line = "* * * * * python3 /x/recorder.py run " + recorder.CRON_TAG
        tab = recorder.with_cron_line("0 3 * * * backup\n", line)
        self.assertEqual(recorder.with_cron_line(tab, line), f"0 3 * * * backup\n{line}\n")

    def test_empty_crontab(self):
        self.assertEqual(recorder.with_cron_line("", "L " + recorder.CRON_TAG), "L " + recorder.CRON_TAG + "\n")


if __name__ == "__main__":
    unittest.main()
