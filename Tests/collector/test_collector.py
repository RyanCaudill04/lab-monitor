"""Tests for collector.py's pure parsing and planning functions.

    python3 -m unittest discover -s Tests/collector -v

Inputs are real formats captured from the Pi (addresses changed).
"""
import importlib.util
import os
import tempfile
import unittest

HERE = os.path.dirname(__file__)
spec = importlib.util.spec_from_file_location(
    "collector", os.path.join(HERE, "..", "..", "Sources", "LabMonitor", "Resources", "collector.py"))
collector = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collector)


class RouterParsers(unittest.TestCase):
    def test_leases(self):
        leases = collector.parse_leases(
            "1796530376 bc:33:29:00:00:01 192.168.50.131 * 01:bc:33:29:00:00:01\n"
            "1796530400 aa:bb:cc:00:00:02 192.168.50.140 laptop 01:aa\n")
        self.assertEqual([l["ip"] for l in leases], ["192.168.50.131", "192.168.50.140"])
        self.assertIsNone(leases[0]["hostname"])
        self.assertEqual(leases[1]["hostname"], "laptop")

    def test_conntrack_keeps_lan_devices_and_skips_the_pi(self):
        text = (
            "tcp      6 299 ESTABLISHED src=192.168.50.131 dst=44.0.0.1 sport=64815 dport=443 "
            "src=44.0.0.1 dst=192.168.1.37 sport=443 dport=64815 [ASSURED] mark=0 use=1\n"
            "udp      17 26 src=192.168.50.1 dst=224.0.0.251 sport=5353 dport=5353 [UNREPLIED] "
            "src=224.0.0.251 dst=192.168.50.1 sport=5353 dport=5353 mark=0 use=1\n")
        flows = collector.parse_conntrack(text, lan_ip="192.168.50.1")
        self.assertEqual(len(flows), 1)
        f = flows[0]
        self.assertEqual((f["src"], f["dst"], f["dport"], f["state"], f["nat_ip"], f["assured"]),
                         ("192.168.50.131", "44.0.0.1", 443, "ESTABLISHED", "192.168.1.37", True))

    def test_dnsmasq_log(self):
        queries, dhcp = collector.parse_dnsmasq_log(
            "2026-12-05T11:41:14.100Z dnsmasq[24]: query[A] ps5.np.playstation.net from 192.168.50.131\n"
            "2026-12-05T11:41:14.200Z dnsmasq[24]: cached ps5.np.playstation.net is <CNAME>\n"
            "2026-12-05T11:40:00.000Z dnsmasq-dhcp[24]: 157834235 DHCPACK(eth0) 192.168.50.131 bc:33:29:00:00:01\n")
        self.assertEqual([(q["type"], q["name"], q["client"]) for q in queries],
                         [("A", "ps5.np.playstation.net", "192.168.50.131")])
        self.assertEqual([(d["event"], d["ip"]) for d in dhcp], [("DHCPACK", "192.168.50.131")])
        self.assertIsNotNone(queries[0]["t"])


class ContainerUsage(unittest.TestCase):
    def test_cpu_stat(self):
        self.assertEqual(collector.parse_cpu_stat("usage_usec 5610852946\nuser_usec 4840538729\n"), 5610852946)
        self.assertIsNone(collector.parse_cpu_stat(""))

    def test_io_stat_sums_devices(self):
        text = ("259:0 rbytes=50438144 wbytes=100 rios=1994 wios=294 dbytes=0 dios=0\n"
                "179:0 rbytes=1000 wbytes=24 rios=1 wios=1 dbytes=0 dios=0\n")
        self.assertEqual(collector.parse_io_stat(text), (50439144, 124))

    def test_net_dev_skips_loopback(self):
        text = ("Inter-|   Receive |  Transmit\n face |bytes packets|bytes packets\n"
                "    lo:  297024    4808    0    0    0     0          0         0   297024    4808    0    0    0     0       0          0\n"
                "  eth0: 1087665328 1382828    0    0    0     0          0         0 1094803998 1382236    0    0    0     0       0          0\n")
        self.assertEqual(collector.parse_net_dev(text), (1087665328, 1094803998))

    def test_vmrss(self):
        self.assertEqual(collector.parse_vmrss("Name:\tjava\nVmRSS:\t 1971552 kB\n"), 1971552 * 1024)
        self.assertEqual(collector.parse_vmrss("Name:\tkthread\n"), 0, "kernel threads have no VmRSS")


class CloudflareMetrics(unittest.TestCase):
    def test_version_is_not_go_version(self):
        m = collector.parse_metrics(
            'build_info{goversion="go1.27.4",revision="x",type="",version="2026.11.0"} 1\n'
            "cloudflared_tunnel_ha_connections 4\n"
            'cloudflared_tunnel_response_by_code{status_code="200"} 1058\n'
            'cloudflared_tunnel_server_locations{connection_id="0",edge_location="atl06"} 1\n'
            'cloudflared_tunnel_server_locations{connection_id="0",edge_location="atl01"} 0\n')
        self.assertEqual(m["version"], "2026.11.0")
        self.assertEqual(m["ha_connections"], 4)
        self.assertEqual(m["codes"], {"200": 1058})
        self.assertEqual(m["locations"], ["atl06"], "only locations currently in use")


class Services(unittest.TestCase):
    CTRS = [
        {"name": "webapp-api-1", "project": "webapp"},
        {"name": "webapp-updater-1", "project": "webapp"},
        {"name": "mc-server", "project": "minecraft"},
        {"name": "pi-router", "project": "pi-router"},
        {"name": "cloudflared", "project": None},
    ]

    def test_discovers_unlisted_projects_but_not_the_router(self):
        plans = collector.plan_services([], self.CTRS, router_container="pi-router")
        self.assertEqual([(p["name"], p["source"]) for p in plans],
                         [("minecraft", "discovered"), ("webapp", "discovered")], "alphabetical")

    def test_configured_service_replaces_discovered_one(self):
        configured = [{"name": "Web app", "project": "webapp", "updater": "webapp-updater-1",
                       "checks": [{"name": "Health", "url": "http://127.0.0.1:8080/health"}, {"name": "no url"}]}]
        plans = collector.plan_services(configured, self.CTRS, router_container="pi-router")
        self.assertEqual([p["name"] for p in plans], ["Web app", "minecraft"])
        self.assertEqual(plans[0]["containers"], ["webapp-api-1", "webapp-updater-1"])
        self.assertEqual(len(plans[0]["checks"]), 1, "checks without a url are ignored")

    def test_installed_app_claims_the_containers_in_its_folder(self):
        with tempfile.TemporaryDirectory() as apps:
            lab = os.path.join(apps, "vaultwarden", ".lab")
            os.makedirs(lab)
            with open(os.path.join(lab, "app.json"), "w") as f:
                f.write('{"name": "Vaultwarden", "web_port": 8222, "symbol": "lock.shield.fill"}')
            for cmd, text in [("update", "set -e\ndocker compose pull\n"), ("uninstall", ""), ("start", "")]:
                with open(os.path.join(lab, cmd + ".sh"), "w") as f:
                    f.write(text)
            installed = collector.load_lab_apps(apps)
            self.assertEqual([(a["id"], a["commands"]) for a in installed], [("vaultwarden", ["update"])])

            ctrs = self.CTRS + [{"name": "vaultwarden", "project": "vaultwarden",
                                 "workdir": os.path.join(apps, "vaultwarden")}]
            plans = collector.plan_services([], ctrs, "pi-router", installed)
            vw = [p for p in plans if p["containers"] == ["vaultwarden"]]
            self.assertEqual(len(vw), 1, "the project isn't listed again as discovered")
            self.assertEqual((vw[0]["name"], vw[0]["source"], vw[0]["web_port"]), ("Vaultwarden", "installed", 8222))
            self.assertEqual(vw[0]["checks"][0]["url"], "http://127.0.0.1:8222/")

    def test_folder_without_a_manifest_is_not_an_app(self):
        with tempfile.TemporaryDirectory() as apps:
            os.makedirs(os.path.join(apps, "leftover-data"))
            self.assertEqual(collector.load_lab_apps(apps), [])
            self.assertEqual(collector.load_lab_apps(os.path.join(apps, "missing")), [])

    def test_web_port_from_services_file(self):
        configured = [{"name": "Web app", "project": "webapp", "web": 8080}]
        plans = collector.plan_services(configured, self.CTRS, router_container="pi-router")
        self.assertEqual(plans[0]["web_port"], 8080)

    @unittest.skipUnless(importlib.util.find_spec("tomllib"), "tomllib needs Python 3.11+")
    def test_services_file(self):
        with tempfile.TemporaryDirectory() as d:
            good = os.path.join(d, "services.toml")
            with open(good, "w") as f:
                f.write('[[service]]\nname = "Minecraft"\nproject = "minecraft"\n'
                        '[service.minecraft]\ncontainer = "mc-server"\n')
            services, info = collector.load_services_file(good)
            self.assertEqual(services[0]["minecraft"]["container"], "mc-server")
            self.assertTrue(info["found"])

            bad = os.path.join(d, "bad.toml")
            with open(bad, "w") as f:
                f.write("[[service]\n")
            services, info = collector.load_services_file(bad)
            self.assertEqual(services, [])
            self.assertIsNotNone(info["error"])

        services, info = collector.load_services_file("/does/not/exist.toml")
        self.assertEqual((services, info["found"], info["error"]), ([], False, None))


class Storage(unittest.TestCase):
    def test_docker_sizes_count_in_thousands(self):
        self.assertEqual(collector.parse_docker_size("3.994GB"), 3_994_000_000)
        self.assertEqual(collector.parse_docker_size("45.41kB"), 45_410)
        self.assertEqual(collector.parse_docker_size("618.4MB (15%)"), 618_400_000)
        self.assertEqual(collector.parse_docker_size("0B (0%)"), 0)
        self.assertEqual(collector.parse_docker_size(""), 0)

    def test_movable_folder_on_every_data_drive(self):
        home = os.path.expanduser("~")
        drives = [{"partitions": [
            {"mountpoint": "/boot/firmware", "fs_size": 500_000_000},
            {"mountpoint": "/mnt/data", "fs_size": 250_000_000_000},
            {"mountpoint": None, "fs_size": None}]}]
        self.assertEqual(collector.data_mounts(drives), ["/", "/mnt/data"])
        old = dict(collector.CONFIG)
        collector.CONFIG["movable_folders"] = ["~/media/Movies", "/srv/files"]
        try:
            folders = collector.movable_folders(drives)
        finally:
            collector.CONFIG.clear()
            collector.CONFIG.update(old)
        movies, files = folders
        self.assertEqual([l["path"] for l in movies["locations"]],
                         [os.path.join(home, "media", "Movies"), "/mnt/data/media/Movies"],
                         "a folder in home keeps its path below home")
        self.assertEqual([l["path"] for l in files["locations"]], ["/srv/files", "/mnt/data/srv/files"],
                         "any other folder keeps its path below its drive")

    def test_items_inside_movable_folders(self):
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(os.path.join(root, "Film (2001)"))
            with open(os.path.join(root, "Film (2001)", "film.mkv"), "wb") as f:
                f.write(b"x" * 5000)
            os.makedirs(os.path.join(root, ".hidden"))
            old = dict(collector.CONFIG)
            collector.CONFIG["movable_folders"] = [root]
            try:
                usage = collector.measure_usage()
            finally:
                collector.CONFIG.clear()
                collector.CONFIG.update(old)
        [film] = usage["items"]
        self.assertEqual((film["folder"], film["name"]), (root, "Film (2001)"))
        self.assertGreaterEqual(film["bytes"], 5000)
        self.assertEqual(usage["movable"], [root])

    def test_unmounted_fstab_entries(self):
        fstab = ("proc /proc proc defaults 0 0\n"
                 "PARTUUID=1-02 / ext4 defaults,noatime 0 1\n"
                 "# UUID=old /mnt/old ext4 defaults 0 2\n"
                 "UUID=abc /mnt/sd ext4 defaults,noatime,nofail 0 2\n"
                 "UUID=def /mnt/usb ext4 noauto 0 2\n")
        self.assertEqual(collector.unmounted_fstab(fstab, {"/", "/proc"}), ["/mnt/sd"])
        self.assertEqual(collector.unmounted_fstab(fstab, {"/", "/mnt/sd"}), [])

    def test_stale_cache_is_returned_while_it_refreshes(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "usage.json")
            with open(path, "w") as f:
                f.write('{"t": 1, "movable": [], "places": [], "items": [], "docker": []}')
            os.utime(path, (0, 0))
            refreshed = []
            old_cache, old_refresh = collector.USAGE_CACHE, collector.refresh_usage_in_background
            collector.USAGE_CACHE, collector.refresh_usage_in_background = path, refreshed.append
            try:
                self.assertEqual(collector.space_usage()["t"], 1)
            finally:
                collector.USAGE_CACHE, collector.refresh_usage_in_background = old_cache, old_refresh
            self.assertEqual(refreshed, [path])


class Tailscale(unittest.TestCase):
    # Trimmed from `tailscale status --json` on the Pi (addresses changed).
    STATUS = {
        "BackendState": "Running", "MagicDNSSuffix": "tail0000.ts.net",
        "Self": {"HostName": "raspberrypi", "DNSName": "raspberrypi.tail0000.ts.net.",
                 "TailscaleIPs": ["100.64.0.2", "fd7a:115c:a1e0::2"]},
        "Peer": {"nodekey:abc": {"HostName": "Mac", "DNSName": "macbook.tail0000.ts.net.",
                                 "TailscaleIPs": ["100.64.0.1", "fd7a:115c:a1e0::1"],
                                 "CurAddr": "192.168.1.46:41641", "Relay": "mia"}},
    }

    def peer(self, **changes):
        status = {**self.STATUS, "Peer": {"nodekey:abc": {**self.STATUS["Peer"]["nodekey:abc"], **changes}}}
        return status

    def test_direct_over_the_tailnet(self):
        ts = collector.parse_tailscale(self.STATUS, "100.64.0.1 60612 100.64.0.2 22")
        self.assertEqual((ts["name"], ts["ip"], ts["tailnet"], ts["client_ip"]),
                         ("raspberrypi", "100.64.0.2", "tail0000.ts.net", "100.64.0.1"))
        self.assertIsNone(ts["key_expiry"])
        self.assertEqual(ts["peer"], {"name": "macbook", "ip": "100.64.0.1",
                                      "endpoint": "192.168.1.46:41641", "relay": "mia"})

    def test_relayed_has_no_endpoint(self):
        ts = collector.parse_tailscale(self.peer(CurAddr=""), "100.64.0.1 60612 100.64.0.2 22")
        self.assertIsNone(ts["peer"]["endpoint"])
        self.assertEqual(ts["peer"]["relay"], "mia")

    def test_lan_ssh_is_not_through_tailscale(self):
        ts = collector.parse_tailscale(self.STATUS, "192.168.1.46 60612 192.168.1.37 22")
        self.assertIsNone(ts["peer"])
        self.assertEqual(ts["client_ip"], "192.168.1.46")

    def test_key_expiry(self):
        status = {**self.STATUS, "Self": {**self.STATUS["Self"], "KeyExpiry": "2027-06-10T17:07:38Z"}}
        ts = collector.parse_tailscale(status, None)
        self.assertEqual(ts["key_expiry"], 1812647258.0)
        self.assertIsNone(ts["client_ip"])

    def test_not_running(self):
        self.assertIsNone(collector.parse_tailscale({"BackendState": "Stopped"}, None))
        self.assertIsNone(collector.parse_tailscale(None, None))


class Privacy(unittest.TestCase):
    def test_scrub_removes_tokens(self):
        line = "tunnel run --token eyJhIjoiZmFrZS1hY2NvdW50LWZvci10ZXN0cyJ9 password=hunter2"
        out = collector.scrub(line)
        self.assertNotIn("eyJ", out)
        self.assertNotIn("hunter2", out)


if __name__ == "__main__":
    unittest.main()
