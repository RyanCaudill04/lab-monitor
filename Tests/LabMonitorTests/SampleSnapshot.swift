import Foundation
@testable import LabMonitor

/// A hand-written snapshot in the exact shape collector.py prints.
/// (Made up values, so no real tokens/IPs end up in the repo.)
enum SampleSnapshot {
    static let json = #"""
    {
      "schema": 7, "t": 1796487000.0, "collector_ms": 2100, "errors": [],
      "host": {
        "hostname": "raspberrypi", "model": "Raspberry Pi 5 Model B Rev 1.1", "os": "Debian GNU/Linux 13 (trixie)",
        "kernel": "6.18.50+rpt-rpi-2712", "uptime_s": 400000.0, "load": [0.1, 0.05, 0.01],
        "cpu_jiffies": [[1000, 900], [250, 225], [250, 225], [250, 225], [250, 225]], "cpu_count": 4,
        "cpu_mhz": 1600, "cpu_max_mhz": 2400, "temp_c": 46.8, "throttled": 0, "fan_rpm": 0,
        "mem_total": 16000000000, "mem_available": 9600000000, "swap_total": 0, "swap_free": 0,
        "disk_total": 469000000000, "disk_free": 411000000000, "memory_cgroup": false
      },
      "interfaces": [
        {"name": "eth0", "state": "up", "carrier": true, "speed_mbps": 1000, "mac": "aa:bb:cc:00:00:01",
         "rx_bytes": 1000, "tx_bytes": 5000, "addrs": ["192.168.50.1/24"]},
        {"name": "wlan0", "state": "up", "carrier": true, "speed_mbps": null, "mac": "aa:bb:cc:00:00:02",
         "rx_bytes": 9000, "tx_bytes": 7000, "addrs": ["192.168.1.37/24"]}
      ],
      "wifi": {"ssid": "Home", "signal": 59, "rate": "270 Mbit/s", "channel": 149},
      "wan": {"internet": {"target": "1.1.1.1", "loss_pct": 0.0, "min_ms": 9.5, "avg_ms": 10.0, "max_ms": 12.0},
              "gateway": {"target": "192.168.1.1", "loss_pct": 0.0, "min_ms": 2.0, "avg_ms": 3.0, "max_ms": 4.0},
              "gateway_ip": "192.168.1.1", "dev": "wlan0"},
      "containers": [
        {"id": "a1", "name": "pi-router", "image": "pi-router:local", "state": "running", "health": "healthy",
         "started_at": 1796480000.0, "finished_at": null, "exit_code": 0, "restarts": 0, "policy": "unless-stopped",
         "network": "host", "project": "pi-router", "service": "pi-router", "ports": [], "ips": [], "token_in_args": false,
         "web_port": null, "pid": 1234, "usage": {"cpu_usec": 1000000, "mem_bytes": 2500000, "mem_exact": false, "io_read": 0, "io_write": 0, "pids": 2, "net_rx": null, "net_tx": null}},
        {"id": "b2", "name": "old_tunnel", "image": "cloudflare/cloudflared:latest", "state": "exited", "health": null,
         "started_at": null, "finished_at": 1795000000.0, "exit_code": 0, "restarts": 0, "policy": "no",
         "network": "bridge", "project": "", "service": "", "ports": [], "ips": [], "token_in_args": true, "web_port": null, "pid": 0, "usage": null}
      ],
      "router": {
        "container": "pi-router", "lan_if": "eth0", "wan_if": "wlan0", "lan_addr": "192.168.50.1/24", "lan_net": "192.168.50.0/24",
        "dnsmasq_running": true, "ip_forward": true,
        "leases": [{"expires": 1796530000, "mac": "bc:33:29:00:00:01", "ip": "192.168.50.131", "hostname": null, "reachability": "REACHABLE"}],
        "flows": [{"proto": "tcp", "src": "192.168.50.131", "dst": "1.2.3.4", "sport": 50000, "dport": 443, "state": "ESTABLISHED",
                   "nat_ip": "192.168.1.37", "assured": true, "ttl": 400000}],
        "conntrack_count": 44, "conntrack_max": 262144,
        "rules": ["-A POSTROUTING -s 192.168.50.0/24 -o wlan0 -j MASQUERADE", "-A DOCKER-USER -i wlan0 -o eth0 -j ACCEPT", "-A DOCKER-USER -i eth0 -o wlan0 -j ACCEPT"],
        "dns_queries": [{"t": 1796486990.0, "type": "A", "name": "example.playstation.net", "client": "192.168.50.131"}],
        "dhcp_events": [{"t": 1796486000.0, "event": "DHCPACK", "ip": "192.168.50.131", "mac": "bc:33:29:00:00:01"}]
      },
      "storage": {
        "drives": [
          {"name": "nvme0n1", "path": "/dev/nvme0n1", "size": 512110190592, "model": "M.2 PCIe SSD", "transport": "nvme", "removable": false,
           "partitions": [
             {"name": "nvme0n1p1", "path": "/dev/nvme0n1p1", "size": 536870912, "fstype": "vfat", "label": "bootfs", "mountpoint": "/boot/firmware", "fs_size": 529498112, "fs_used": 92241920, "fs_avail": 437256192},
             {"name": "nvme0n1p2", "path": "/dev/nvme0n1p2", "size": 511572262912, "fstype": "ext4", "label": "rootfs", "mountpoint": "/", "fs_size": 503569809408, "fs_used": 21000000000, "fs_avail": 460960759808}]},
          {"name": "mmcblk0", "path": "/dev/mmcblk0", "size": 256355860480, "model": null, "transport": "mmc", "removable": false,
           "partitions": [
             {"name": "mmcblk0p1", "path": "/dev/mmcblk0p1", "size": 256354795520, "fstype": "ext4", "label": "data", "mountpoint": "/mnt/data", "fs_size": 251279532032, "fs_used": 400000000, "fs_avail": 238420000000}]}],
        "movable": [
          {"name": "~/media/Movies", "locations": [
            {"mount": "/", "path": "/home/pi/media/Movies", "exists": true},
            {"mount": "/mnt/data", "path": "/mnt/data/media/Movies", "exists": true}]}],
        "usage": {"t": 1796486700.0, "movable": ["~/media/Movies"],
          "places": [
            {"name": "~/media", "path": "/home/pi/media", "mount": "/", "bytes": 12000000000},
            {"name": "~/backups", "path": "/home/pi/backups", "mount": "/", "bytes": 3015511913},
            {"name": "/mnt/data/media", "path": "/mnt/data/media", "mount": "/mnt/data", "bytes": 4000000000}],
          "items": [
            {"folder": "~/media/Movies", "name": "Big Film (2019)", "path": "/home/pi/media/Movies/Big Film (2019)", "mount": "/", "bytes": 12000000000},
            {"folder": "~/media/Movies", "name": "Old Film", "path": "/mnt/data/media/Movies/Old Film", "mount": "/mnt/data", "bytes": 4000000000}],
          "docker": [
            {"type": "Images", "bytes": 3994000000, "reclaimable": 618400000},
            {"type": "Build Cache", "bytes": 1110000000, "reclaimable": 1042000000}]},
        "unmounted": []
      },
      "tunnels": [
        {"name": "cloudflared", "kind": "container", "project": null, "state": "running", "started_at": 1794875901.0,
         "token_in_args": false, "registered_last_day": 3, "terminated_last_day": 3, "recent_issues": [], "latest_version": "2026.12.0",
         "metrics": {"codes": {"200": 1058, "304": 236, "502": 2}, "locations": ["atl11", "atl06"], "version": "2026.11.0",
                     "concurrent_requests": 0, "ha_connections": 4, "request_errors": 11, "total_requests": 1355,
                     "process_start": 1794875901.2, "endpoint": "127.0.0.1:20242", "ready": true, "ready_connections": 4, "connector_id": "x"}},
        {"name": "cloudflared.service", "kind": "systemd", "project": null, "state": "active (running)", "started_at": 1793000000.0,
         "token_in_args": false, "registered_last_day": 0, "terminated_last_day": 1515, "latest_version": null,
         "recent_issues": ["2026-12-05T16:24:12Z ERR Register tunnel error from server side error=\"Unauthorized: Invalid tunnel secret\""],
         "metrics": {"codes": {}, "locations": [], "version": "2026.10.4", "endpoint": "127.0.0.1:20241", "ready": false, "ready_connections": 0}}
      ],
      "services": [
        {"name": "Web app", "project": "webapp", "source": "config", "containers": ["webapp-api-1"],
         "tunnel": null, "minecraft": null, "web_port": 8080, "app_id": null, "about": null, "symbol": null, "commands": [],
         "checks": [{"name": "Router health", "url": "http://127.0.0.1:8080/health", "status": 200, "latency_ms": 46.6, "ok": true}],
         "updater": {"container": "webapp-updater-1", "last_activity": 1796486900.0, "last_line": "Image pulled"}},
        {"name": "Minecraft", "project": "minecraft", "source": "config", "containers": ["mc-server"], "tunnel": "cloudflared",
         "checks": [{"name": "Admin site", "url": "http://127.0.0.1:8081/healthz", "status": 502, "latency_ms": 2.0, "ok": false}],
         "updater": null, "web_port": null, "app_id": null, "about": null, "symbol": null, "commands": [],
         "minecraft": {"port": 25566, "status_port": 25565, "level": "world", "online": true, "latency_ms": 13.1,
                       "players_online": 0, "players_max": 20, "players": [], "version": "Paper 26.2", "motd": "A Minecraft Server",
                       "server_state": "sleeping", "backup_count": 12, "backup_total_bytes": 24835462288,
                       "latest_backup": {"name": "world-20261205-043500.tar.gz", "t": 1796467002.5, "bytes": 2181996471}}}
      ],
      "tailscale": {"name": "raspberrypi", "ip": "100.64.0.2", "tailnet": "tail0000.ts.net", "key_expiry": null,
                    "client_ip": "100.64.0.1", "peer": {"name": "macbook", "ip": "100.64.0.1", "endpoint": "192.168.1.46:41641", "relay": "mia"}},
      "services_config": {"path": "/home/pi/.config/lab-monitor/services.toml", "found": true, "error": null}
    }
    """#

    static func make() throws -> Snapshot {
        try Snapshot.decode(Data(json.utf8))
    }
}
