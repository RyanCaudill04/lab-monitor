# Lab Monitor

A native macOS app (SwiftUI) for watching a Raspberry Pi home lab over SSH: every
Docker container, host health, the Pi router and the devices on it, the Cloudflare tunnels and the
apps behind them. It can also install apps (from a preset like Vaultwarden, or any download URL plus your own
setup commands) and open any app's web interface through an SSH tunnel. There's a full "lab console" window plus a menu bar
companion.

## Run it

```sh
sudo xcodebuild -license accept        # once per Xcode install
./scripts/build-app.sh --open          # builds, installs to /Applications and launches it
swift test                                      # Swift unit tests
python3 -m unittest discover -s Tests/collector # collector (Python) tests
LABMON_LIVE=1 swift test --filter Live           # real collector on the Pi, plus the poll-overlap check
build/LabMonitor.app/Contents/MacOS/LabMonitor --snapshot ~/Desktop/labmon-shots   # PNG of every screen, light + dark
```

The snapshot mode renders each screen inside the app with live data, so you can compare design changes before and after without needing Screen Recording permission.

## Design

The visual system lives in `Views/Theme.swift`:
- **Look:** a quiet "bench instrument" style, with a tomato-red accent on cool grey surfaces.
- **Status colours** always come with an icon and a word, never colour alone.
- **Chart series** use a colour-blind-checked order: blue, orange, aqua.
- **Monospace** is only for machine identifiers (IPs, MACs, image tags, commands).
- **Fixed chart scales,** so small values look small.
- **The network map** (`Views/NetworkMap.swift`) is the one animated element: its links move only while traffic is flowing, and stop when Reduce Motion is on.

During development, `swift run` also works, but macOS notifications only fire from the `.app`.

You don't need anything on the Pi beyond SSH: the app uses a `Host raspberrypi` entry in your `~/.ssh/config`. Use a different alias by changing **SSH host** in Settings.

## How it works

```
┌──────────── Mac ────────────┐            ┌──────────────── Pi ───────────────────┐
│ Monitor (poll every 5 s)    │  ssh raspberrypi │ python3 - < collector.py              │
│  ├ SSHClient ───────────────┼───────────▶│  ├ /proc, /sys, vcgencmd, nmcli, ping │
│  │   (ControlMaster: one    │            │  ├ docker inspect / stats / top / logs│
│  │    connection reused)    │◀───────────┼──┤ docker exec pi-router (leases,     │
│  │        JSON snapshot     │            │  │   conntrack, iptables, dnsmasq log)│
│  ├ History (1 h ring bufs)  │            │  ├ cloudflared :2024x/metrics + /ready│
│  ├ AlertRules (pure)        │            │  ├ Minecraft status ping (lazymc)     │
│  └ PublicChecker ── HTTPS ──┼─▶ Cloudflare edge ─▶ your tunnels               │
└─────────────────────────────┘            └───────────────────────────────────────┘
```

- **`Sources/LabMonitor/Resources/collector.py`**: the code that runs on the Pi each poll. It's streamed over SSH on every poll, so updating the app updates the collector, and it prints one JSON snapshot. It **never** outputs container environment variables or command lines (your API keys and tunnel tokens live there), and it scrubs token-shaped strings from log lines. Its parsers are plain functions with tests in `Tests/collector`. `installer.py` is streamed the same way, only when you install an app.
- **`Sources/LabMonitor/Resources/recorder.py`**: the one thing that stays on the Pi, so charts cover the last hour, day, week or month even while the app is closed (Settings › Charts picks the window). The app installs it into `~/.local/share/lab-monitor` with a copy of `collector.py`, and reinstalls it whenever either script or its settings change. A user crontab line starts it every minute (it exits if one is already running), so it needs no root and comes back after a reboot. It reads the charted numbers every 10 s and saves one average a minute to `history.db` (SQLite), keeping 30 days. `PiRecorder.swift` fetches the window from it, and `History.merged` adds this session's newest readings on the end.
- **`Model/`**: data and the maths on it, with no I/O.
  - `Snapshot.swift`: `Decodable` structs that mirror the JSON, plus shared queries such as `containersByProject`, `tunnel(for:)` and `Router.flows(from:)`. It checks the format version (`expectedSchema` must match the collector's `SCHEMA`).
  - `RateTracker.swift`: turns counters into CPU %, bytes/s and requests/min, and keeps chart history. Late snapshots are ignored.
  - `Service+Status.swift`: one definition of a service's health and summary line.
  - `LogLine.swift`: splits log lines into time, level and message.
- **`Services/`**: everything that talks to the outside world or decides things.
  - `Monitor.swift`: the coordinator views read from. A refresh cancels any poll in flight, including its ssh, so two polls never overlap.
  - `AlertRules.swift`: every rule, as a pure function. `AlertRule` lists the checks, with each one's name and threshold for Settings. `AlertCenter.swift` tracks raised and cleared alerts and posts notifications.
  - `SSHClient.swift`: runs ssh. Cancelling or timing out kills the process.
  - `AppSettings.swift`: Mac-side settings.
- **`Views/`**: one file per screen, built from shared pieces in `Components.swift` (`Card`/`.well()`, `PageHeader`, `StatusRow`, `IconTile`, `Pill`) and `Theme.swift`.

## Configuration

Configuration lives in two places, each describing the machine it's about:

| Where | What | How to change it |
|---|---|---|
| **Settings** in the app (this Mac) | SSH host, poll interval, router container (`pi-router`), ping target, public sites, which alerts are on and their thresholds, folders that can move between drives, device names | Settings window |
| **`~/.config/lab-monitor/services.toml`** on the Pi (optional) | Apps: names, web port, health checks, tunnel, auto-updater, and a `[service.minecraft]` section for Minecraft extras | Copy `pi/services.example.toml`, edit it, then deploy it (below) |

Every Docker Compose project shows up as a generic app even without the file. The file only adds detail. If it has a mistake, the app says so on the Apps screen and falls back to auto-discovery.

```sh
cp pi/services.example.toml pi/services.toml   # then edit it for your Pi (it's git-ignored)
ssh raspberrypi 'mkdir -p ~/.config/lab-monitor' && scp pi/services.toml raspberrypi:~/.config/lab-monitor/services.toml
```

## What it watches

| Section | Highlights |
|---|---|
| Overview | CPU / temperature / memory / disk with sparklines, active alerts, summaries of everything below |
| Containers | Grouped by compose project in folding groups, each showing its worst status. Pick one for Overview (live CPU and memory charts, net/disk IO), Logs and Config tabs; start / stop / restart (with confirmation) |
| Pi router | Path (devices → Pi → home router → Internet), LAN throughput chart, WAN latency/loss and Wi‑Fi signal, live NAT flows, DNS lookups, firewall rules, DHCP log |
| Devices | One card per device on the Pi's network (a game console, a laptop, anything plugged into the Pi's Ethernet port): status, address, lease, who it's talking to and what it looked up. Rename any device; new ones appear automatically |
| Cloudflare | each tunnel's edge connections and locations, requests/min, response codes, reconnects, version vs. latest, recent warnings; public endpoint checks through Cloudflare; traffic-spike and 5xx alerts (from the `pi-watchdog` plan) |
| Apps | Every app as a tile; click one to open its web interface. Install a preset (Vaultwarden, Jellyfin, Transmission) or any app from a download URL and setup commands, then update, start / stop or uninstall it. Minecraft (lazymc awake/sleeping, players, backups), health checks and auto-updaters |
| System | CPU/temp/memory charts, per-core load, clocks, fan, throttling, interfaces |
| Storage | every drive and how full each partition is; what's using the space (your folders, other drives' folders, Docker); the contents of folders you choose, which move between drives |
| Usage | Containers ranked by CPU (share of the whole Pi), memory, disk or network, plus the top five over the last hour. Containers can also be sorted by these on the Containers screen |
| Logs | any container, or the `cloudflared` systemd journal, with filter + follow |
| Terminal | SSH tabs to the Pi, built on [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). Tabs stay open while you use other screens, and reuse the app's SSH connection |
| Alerts | active alerts by category, and a history of what was raised and cleared |

Every check can be turned off, and those with a number (temperature, disk and memory, latency, Wi-Fi signal and more) let you change it, in **Settings › Alerts**. Alerts that point to a fix show the command with a **Copy** button. The app never runs fixes itself. The only things it changes on the Pi are the container start/stop/restart buttons and installing or managing apps, and each one asks first.

### Apps and the SSH tunnel

**Installing.** *Add apps* has presets and *Custom app*. A custom app starts with its type, and each type gets its own short form:

- **Container**: an image, its web port, folders to keep and environment variables. Lab Monitor writes the `compose.yaml` (web port on `127.0.0.1`), creates the folders as you, and fills in update and uninstall. Switch to **Compose file** to paste your own instead.
- **Git repo**: a repository with its own compose file. It's cloned, then built and run with `docker compose up -d --build`; update pulls and rebuilds. The commands can be changed.
- **Other**: a download URL plus your own setup, update, uninstall, start and stop commands.

Presets are container forms filled in (see `Model/AppRecipe.swift`), so you can change them before installing. Every type becomes the same recipe, and `installer.py`:

1. downloads the URL into `~/lab-apps/<folder>` on the Pi: a git repository is cloned, a `.tar` / `.zip` archive unpacked (a single top folder is lifted up), anything else saved as is. Files already there, such as data kept from an earlier install, are never overwritten;
2. writes the recipe's files (a generated `compose.yaml`), then saves the app's details to `.lab/app.json` and each command to `.lab/<command>.sh`;
3. runs `.lab/setup.sh` with `sh` in that folder, as your user. It stops at the first failing command, and the form shows the output.

Commands run on your Pi exactly as written, so only use URLs and commands you trust. To change one later, edit its file in `.lab/` on the Pi. An app's containers are the ones whose Compose file lives in its folder; apps that aren't containers use their start and stop commands, and their status comes from their web port. Uninstall runs the uninstall command, then removes `.lab` (keeping the data for a reinstall) or the whole folder.

**Adding media.** Jellyfin's tile (and Transmission's) has **Add Media…**, and takes files dropped onto it. Pick Movies, Shows or Music, then:

- **Files**: dropped files and folders stream over SSH as a `tar` archive, with a progress bar from the bytes sent. On the Pi they unpack into a hidden staging folder under `~/media` (Jellyfin skips hidden folders), then are hard-linked into `~/media/<library>` without replacing anything already there. Stopping an upload, or a dropped connection, leaves nothing behind.
- **Torrent**: paste a magnet link or drop a `.torrent` file. Lab Monitor calls the Transmission preset's API on the Pi (over SSH, on its loopback port), which downloads into `~/lab-apps/transmission/downloads/incomplete` and moves the finished files into the library. Transmission's peer port isn't published, so it only makes outgoing connections.

Add each library in Jellyfin once (Dashboard → Libraries), pointing at `/media/Movies`, `/media/Shows` or `/media/Music`.

**Opening.** Publish web ports on the Pi's `127.0.0.1` only (the presets do), so nothing on your network can reach them. Clicking an app runs `ssh -N -L 127.0.0.1:<port>:127.0.0.1:<port>` (its own connection, so the app can close it) and opens `http://localhost:<port>`. Browsers treat `localhost` as a secure origin, which Vaultwarden needs. Tunnels close when Lab Monitor quits.

Apps you run yourself get a tile too. Give one a web interface with `web = <port>` in `services.toml`, or the Docker label `dev.labmonitor.web: "<port>"` on its container. For a preset, editing its `compose.yaml` and choosing **Update** applies the change.


## Icon

- **App icon:** `Assets/AppIcon.svg` ("Stack & Tunnel"). `build-app.sh` renders it to every size with `scripts/render-icon.swift` and packs `AppIcon.icns` with `iconutil`, so editing the SVG and rebuilding is all it takes.
- **Menu bar:** `Views/MenuBarIcon.swift` draws the same shape as an 18 pt template image, so macOS tints it for light and dark menu bars. It has three states: normal, a dot when there's a warning or critical alert, and dimmed with a slash when the Pi can't be reached.

## Storage and extra drives

The Storage page needs no setup. It shows every drive and partition, and what's using each one: the folders in your home folder, the folders at the top of any other drive, and Docker's images, containers, volumes and build cache. Adding up folder sizes takes a while, so the collector does it in a background process at most every 10 minutes and saves the result in `~/.cache/lab-monitor/usage.json`; polls only read that file.

**Adding a drive.** `pi/setup-storage-drive.sh` **erases** a drive (a USB drive, or the microSD card once the Pi boots from an SSD), makes one ext4 partition and mounts it where you say on every boot, owned by you. The fstab entry uses `nofail`, so the Pi still boots without the drive. It refuses the drive the system runs from and asks you to type `erase` first.

```sh
scp pi/setup-storage-drive.sh raspberrypi: && ssh -t raspberrypi 'sudo sh setup-storage-drive.sh /dev/sda /mnt/data'
```

If `/etc/fstab` lists a drive that isn't mounted, a "Drive not mounted" alert says so.

**Moving things between drives.** List folders in **Settings › General › Storage**, e.g. `~/media/Movies`. The Storage page shows what's inside each, and **Move to** sends an item to the same folder on another drive. A folder in your home folder keeps its path below home there (`~/media/Movies` → `/mnt/data/media/Movies`); any other folder keeps its path below its drive. If an app reads the folder (a media server, say), give it the other drive's copy too, e.g. as a second library folder.

## The `pi/pi-router` folder

The router container the app monitors (dnsmasq + NAT, `eth0` → `wlan0`). Deployed on the Pi at `~/pi-router`:

```sh
scp pi/pi-router/* raspberrypi:~/pi-router/ && ssh raspberrypi 'cd ~/pi-router && docker compose up -d --build'
```

## 🧩 Exercises

These are deliberately left for you:

1. **Decode the throttle flags.** Implement `ThrottleFlags.describe` in `Model/ThrottleFlags.swift`. The bit layout is in the comment. `swift test` runs `ThrottleFlagsTests`, which are skipped until you start. Your output appears on the System screen.
2. **Reserve the PS5's IP.** dnsmasq can pin a MAC to an address with `dhcp-host=bc:33:29:00:00:01,192.168.50.10,ps5`. Add it to `pi/pi-router/dnsmasq.conf`, redeploy, and watch the lease change on the Router screen. Bonus: give the hostname to dnsmasq, so `Lease.displayName` uses it instead of the vendor guess.
3. **Add your own alert rule.** For example, "PS5 lease is about to expire" or "more than N NAT flows from one device". Add a case to `AlertRule` (its name and any threshold, so it shows in Settings), raise it in `AlertRules.router`, then write a test in `AlertRulesTests` using `SampleSnapshot`.

## License

MIT. See [LICENSE](LICENSE).
