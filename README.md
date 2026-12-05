# Pi Monitor

A native macOS app (SwiftUI) for watching the Raspberry Pi 5 (`raspberrypi`): every
Docker container, host health, the PS5 router, the Cloudflare tunnels and the
services behind them. There's a full "lab console" window plus a menu bar
companion.

## Run it

```sh
sudo xcodebuild -license accept        # once per Xcode install
./scripts/build-app.sh --open          # builds build/PiMonitor.app and launches it
swift test                             # unit tests
PIMON_LIVE=1 swift test --filter Live  # run the real collector on the Pi and decode it
build/PiMonitor.app/Contents/MacOS/PiMonitor --snapshot ~/Desktop/pimon-shots   # PNG of every screen, light + dark
```

The snapshot mode renders each screen inside the app with live data, so you can compare design changes before and after without needing Screen Recording permission.

## Design

The visual system lives in `Views/Theme.swift`:
- **Look:** a quiet "bench instrument" style, with the indigo accent from the app icon on cool grey surfaces.
- **Status colours** always come with an icon and a word, never colour alone.
- **Chart series** use a colour-blind-checked order: blue, orange, aqua.
- **Monospace** is only for machine identifiers (IPs, MACs, image tags, commands).
- **Fixed chart scales,** so small values look small.
- **The network map** (`Views/NetworkMap.swift`) is the one animated element: its links move only while traffic is flowing, and stop when Reduce Motion is on.

During development, `swift run` also works, but macOS notifications only fire from the `.app`.

You don't need anything on the Pi beyond SSH: the app uses your `Host raspberrypi` entry in `~/.ssh/config`.

## How it works

```
┌──────────── Mac ────────────┐            ┌──────────────── Pi ───────────────────┐
│ Monitor (poll every 5 s)    │  ssh raspberrypi │ python3 - < collector.py              │
│  ├ SSHClient ───────────────┼───────────▶│  ├ /proc, /sys, vcgencmd, nmcli, ping │
│  │   (ControlMaster: one    │            │  ├ docker inspect / stats / top / logs│
│  │    connection reused)    │◀───────────┼──┤ docker exec ps5-router (leases,    │
│  │        JSON snapshot     │            │  │   conntrack, iptables, dnsmasq log)│
│  ├ History (1 h ring bufs)  │            │  ├ cloudflared :2024x/metrics + /ready│
│  ├ AlertRules (pure)        │            │  ├ Minecraft status ping (lazymc)     │
│  └ PublicChecker ── HTTPS ──┼─▶ Cloudflare edge ─▶ your tunnels               │
└─────────────────────────────┘            └───────────────────────────────────────┘
```

- **`Sources/PiMonitor/Resources/collector.py`**: the only code that runs on the Pi. It's streamed over SSH on every poll, so updating the app updates the collector, and it prints one JSON snapshot. It **never** outputs container environment variables or command lines (your API keys and tunnel tokens live there), and it scrubs token-shaped strings from log lines.
- **`Model/Snapshot.swift`**: `Decodable` structs that mirror that JSON.
- **`Services/Monitor.swift`**: polls, turns counters into rates (CPU %, bytes/s, requests/min) and keeps history for charts.
- **`Services/AlertRules.swift`**: every alert rule, as a pure function (easy to test).
- **`Views/`**: one file per sidebar section, plus `MenuBarView` and `SettingsView`.

## What it watches

| Section | Highlights |
|---|---|
| Overview | CPU / temperature / memory / disk with sparklines, active alerts, summaries of everything below |
| Containers | grouped by compose project; CPU history, net/disk IO, health, restarts; start / stop / restart (with confirmation); logs |
| Router | Path (PS5 → Pi → home router → Internet), LAN throughput chart, WAN latency/loss and Wi‑Fi signal, DHCP leases, live NAT flows, DNS lookups, firewall rules, DHCP log |
| Cloudflare | each tunnel's edge connections and locations, requests/min, response codes, reconnects, version vs. latest, recent warnings; public endpoint checks through Cloudflare; traffic-spike and 5xx alerts (from the `pi-watchdog` plan) |
| Services | Minecraft (lazymc awake/sleeping, players, backups), Web app health + auto-updater, local health endpoints |
| System | CPU/temp/memory charts, per-core load, clocks, fan, throttling, interfaces |
| Logs | any container, or the `cloudflared` systemd journal, with filter + follow |
| Alerts | active alerts by category, and a history of what was raised and cleared |

Alerts that point to a fix show the command with a **Copy** button. The app never runs fixes itself. The only things it changes on the Pi are the container start/stop/restart buttons, and each one asks first.


## Icon

- **App icon:** `Assets/AppIcon.svg` ("Stack & Tunnel"). `build-app.sh` renders it to every size with `scripts/render-icon.swift` and packs `AppIcon.icns` with `iconutil`, so editing the SVG and rebuilding is all it takes.
- **Menu bar:** `Views/MenuBarIcon.swift` draws the same shape as an 18 pt template image, so macOS tints it for light and dark menu bars. It has three states: normal, a dot when there's a warning or critical alert, and dimmed with a slash when the Pi can't be reached.

## The `pi/ps5-router` folder

The router container the app monitors (dnsmasq + NAT, `eth0` → `wlan0`). Deployed on the Pi at `~/ps5-router`:

```sh
scp pi/ps5-router/* raspberrypi:~/ps5-router/ && ssh raspberrypi 'cd ~/ps5-router && docker compose up -d --build'
```

## 🧩 Exercises

These are deliberately left for you:

1. **Decode the throttle flags.** Implement `ThrottleFlags.describe` in `Model/ThrottleFlags.swift`. The bit layout is in the comment. `swift test` runs `ThrottleFlagsTests`, which are skipped until you start. Your output appears on the System screen.
2. **Reserve the PS5's IP.** dnsmasq can pin a MAC to an address with `dhcp-host=bc:33:29:00:00:01,192.168.50.10,ps5`. Add it to `pi/ps5-router/dnsmasq.conf`, redeploy, and watch the lease change on the Router screen. Bonus: give the hostname to dnsmasq, so `Lease.displayName` uses it instead of the vendor guess.
3. **Add your own alert rule.** For example, "PS5 lease is about to expire" or "more than N NAT flows from one device". Add it to `AlertRules.router`, then write a test in `AlertRulesTests` using `SampleSnapshot`.
