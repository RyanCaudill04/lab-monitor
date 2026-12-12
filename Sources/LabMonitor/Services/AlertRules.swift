import Foundation

struct Alert: Identifiable, Equatable {
    enum Severity: Int, Comparable {
        case info, warning, critical
        static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
        var label: String { ["Info", "Warning", "Critical"][rawValue] }
    }
    enum Category: String, CaseIterable {
        case connection = "Connection", system = "System", containers = "Containers"
        case router = "Router", cloudflare = "Cloudflare", services = "Services", security = "Security"
    }

    /// Stable key: the same problem keeps the same id across polls,
    /// so it's raised once and cleared once (no repeat notifications).
    let id: String
    let severity: Severity
    /// The check that raised it, which Settings can turn off.
    let rule: AlertRule
    let title: String
    let detail: String
    /// A command you could run to fix it (shown with a Copy button), never run automatically.
    var fix: String? = nil

    var category: Category { rule.category }
}

/// Every check Lab Monitor runs. Each can be turned off in Settings, and those with a
/// threshold let you change it.
enum AlertRule: String, CaseIterable, Identifiable {
    case unreachable
    case temperature, throttling, disk, driveMissing, memory, memoryCgroup
    case containerDown, containerUnhealthy, containerRestarting, tokenInArgs
    case routerContainer, dhcp, forwarding, natRules, cable, natTable, packetLoss, latency, wifi
    case tunnelAuth, tunnelDown, tunnelDegraded, tunnelOutdated, trafficSpike, serverErrors, publicSite
    case servicesConfig, webCheck, minecraft, updaterQuiet

    var id: String { rawValue }

    /// A number you can change in Settings, shown as "<before><value><after>".
    struct Threshold {
        let before: String
        let after: String
        let defaultValue: Double
        let range: ClosedRange<Double>
        var step: Double = 1
        func text(_ value: Double) -> String { "\(before)\(Int(value))\(after)" }
    }

    var category: Alert.Category {
        switch self {
        case .unreachable: return .connection
        case .temperature, .throttling, .disk, .driveMissing, .memory, .memoryCgroup: return .system
        case .containerDown, .containerUnhealthy, .containerRestarting: return .containers
        case .tokenInArgs: return .security
        case .routerContainer, .dhcp, .forwarding, .natRules, .cable, .natTable, .packetLoss, .latency, .wifi: return .router
        case .tunnelAuth, .tunnelDown, .tunnelDegraded, .tunnelOutdated, .trafficSpike, .serverErrors, .publicSite: return .cloudflare
        case .servicesConfig, .webCheck, .minecraft, .updaterQuiet: return .services
        }
    }

    /// Its name in Settings.
    var title: String {
        switch self {
        case .unreachable: return "Can't reach the Pi"
        case .temperature: return "CPU temperature"
        case .throttling: return "Pi is throttling"
        case .disk: return "Disk almost full"
        case .driveMissing: return "Drive not mounted"
        case .memory: return "Memory almost full"
        case .memoryCgroup: return "Per-container memory is off"
        case .containerDown: return "Container stopped"
        case .containerUnhealthy: return "Container unhealthy"
        case .containerRestarting: return "Container keeps restarting"
        case .tokenInArgs: return "Token in a container's command line"
        case .routerContainer: return "Router container stopped"
        case .dhcp: return "DHCP/DNS server stopped"
        case .forwarding: return "IP forwarding off"
        case .natRules: return "NAT rules missing"
        case .cable: return "Ethernet cable unplugged"
        case .natTable: return "NAT table nearly full"
        case .packetLoss: return "Internet unreachable"
        case .latency: return "High internet latency"
        case .wifi: return "Weak Wi-Fi uplink"
        case .tunnelAuth: return "Tunnel can't authenticate"
        case .tunnelDown: return "Tunnel down"
        case .tunnelDegraded: return "Tunnel degraded"
        case .tunnelOutdated: return "Tunnel out of date"
        case .trafficSpike: return "Traffic spike"
        case .serverErrors: return "Server errors through a tunnel"
        case .publicSite: return "Public site down"
        case .servicesConfig: return "services.toml unreadable"
        case .webCheck: return "App not responding"
        case .minecraft: return "Minecraft server not answering"
        case .updaterQuiet: return "Auto-updater quiet"
        }
    }

    var threshold: Threshold? {
        switch self {
        case .unreachable: return Threshold(before: "after ", after: " failed polls", defaultValue: 2, range: 1...10)
        case .temperature: return Threshold(before: "at ", after: " °C", defaultValue: 75, range: 55...85, step: 5)
        case .disk: return Threshold(before: "below ", after: "% free", defaultValue: 10, range: 1...50)
        case .memory: return Threshold(before: "below ", after: "% available", defaultValue: 8, range: 1...50)
        case .natTable: return Threshold(before: "above ", after: "% full", defaultValue: 80, range: 50...95, step: 5)
        case .packetLoss: return Threshold(before: "at ", after: "% packet loss", defaultValue: 50, range: 5...100, step: 5)
        case .latency: return Threshold(before: "above ", after: " ms", defaultValue: 100, range: 20...1000, step: 10)
        case .wifi: return Threshold(before: "below ", after: "% signal", defaultValue: 40, range: 10...90, step: 5)
        case .trafficSpike: return Threshold(before: "at ", after: "× the 30-minute baseline", defaultValue: 5, range: 2...20)
        case .serverErrors: return Threshold(before: "above ", after: "% of requests", defaultValue: 10, range: 1...100)
        case .updaterQuiet: return Threshold(before: "after ", after: " minutes", defaultValue: 15, range: 5...240, step: 5)
        default: return nil
        }
    }
}

/// Which checks are off, and any thresholds you changed. Saved in Settings.
struct AlertConfig: Equatable {
    var disabled: Set<String> = []
    var thresholds: [String: Double] = [:]

    func isOn(_ rule: AlertRule) -> Bool { !disabled.contains(rule.rawValue) }
    func value(_ rule: AlertRule) -> Double { thresholds[rule.rawValue] ?? rule.threshold?.defaultValue ?? 0 }
}

struct AlertEvent: Identifiable {
    let id = UUID()
    let date: Date
    let alert: Alert
    let raised: Bool   // false = cleared
}

/// Everything the rules need, gathered in one place so they are easy to test.
struct AlertInput {
    var snapshot: Snapshot?
    var history: History
    var publicChecks: [PublicCheck]
    var consecutiveFailures: Int
    var lastError: String?
    var config = AlertConfig()
    /// Apps stopped from Lab Monitor (service names): their down/failing alerts are expected.
    var stoppedApps: Set<String> = []
    var now = Date()
}

/// All alert rules. Pure function: data in, alerts out.
enum AlertRules {
    static func evaluate(_ input: AlertInput) -> [Alert] {
        var out: [Alert] = []
        let c = input.config

        if input.consecutiveFailures >= Int(c.value(.unreachable)) {
            out.append(Alert(id: "conn.down", severity: .critical, rule: .unreachable,
                             title: "Can't reach the Pi",
                             detail: input.lastError ?? "SSH failed \(input.consecutiveFailures) times in a row"))
        }
        if let s = input.snapshot {
            out += system(s, c)
            out += containers(s)
            out += router(s, c)
            out += cloudflare(s, input)
            out += services(s, input)
        }
        let expected = input.snapshot.map { stoppedAppAlertIDs($0, stopped: input.stoppedApps, publicChecks: input.publicChecks) } ?? []
        return out.filter { c.isOn($0.rule) && !expected.contains($0.id) }
            .sorted { ($0.severity, $1.title) > ($1.severity, $0.title) }
    }

    // MARK: Apps stopped on purpose

    /// The alerts an app you stopped from Lab Monitor raises just by being stopped: its containers
    /// down, its checks failing, and public sites named after one of its containers
    /// (play.example.com is served by the "play" container).
    static func stoppedAppAlertIDs(_ s: Snapshot, stopped: Set<String>, publicChecks: [PublicCheck]) -> Set<String> {
        var ids = Set<String>()
        for svc in s.services where stopped.contains(svc.name) {
            for name in svc.containers {
                ids.formUnion(["ctr.down.\(name)", "ctr.unhealthy.\(name)", "ctr.restarting.\(name)"])
            }
            ids.formUnion(svc.checks.map { "svc.http.\($0.url)" })
            ids.formUnion(["svc.mc.\(svc.name)", "svc.updater.\(svc.name)"])
            let names = Set(svc.containers.map { $0.lowercased() })
            for p in publicChecks {
                if let label = URL(string: p.url)?.host?.split(separator: ".").first?.lowercased(), names.contains(label) {
                    ids.insert("pub.\(p.url)")
                }
            }
        }
        return ids
    }

    /// Which stopped apps stay muted. One that's gone, or seen fully running again after a
    /// grace period (started some other way), is unmuted so its alerts work again.
    /// The grace period covers polls already in flight when it was stopped.
    static func stillStopped(_ stopped: [String: Date], in s: Snapshot, now: Date = Date(), grace: TimeInterval = 120) -> [String: Date] {
        stopped.filter { name, since in
            guard let svc = s.services.first(where: { $0.name == name }) else { return false }
            let ctrs = svc.containerList(in: s)
            let running = !ctrs.isEmpty && ctrs.allSatisfy(\.isRunning)
            return !running || now.timeIntervalSince(since) < grace
        }
    }

    // MARK: System
    static func system(_ s: Snapshot, _ c: AlertConfig) -> [Alert] {
        var out: [Alert] = []
        let h = s.host
        let warm = c.value(.temperature)
        if h.tempC >= warm + 5 {
            out.append(Alert(id: "sys.temp", severity: .critical, rule: .temperature,
                             title: "CPU is hot: \(Fmt.temp(h.tempC))", detail: "The Pi 5 starts throttling at 85 °C. Check the fan and airflow."))
        } else if h.tempC >= warm {
            out.append(Alert(id: "sys.temp", severity: .warning, rule: .temperature,
                             title: "CPU is warm: \(Fmt.temp(h.tempC))", detail: "Above your \(Int(warm)) °C threshold."))
        }
        if let t = h.throttled, ThrottleFlags.isActive(t) {
            out.append(Alert(id: "sys.throttle", severity: .critical, rule: .throttling,
                             title: "Pi is throttling right now", detail: "vcgencmd reports \(Fmt.hex(t)). Usually a weak power supply (under-voltage) or heat."))
        }
        // Every mounted partition big enough to matter (not the small boot partitions).
        for d in s.storage.drives {
            for p in d.partitions {
                guard let mount = p.mountpoint, let size = p.fsSize, let free = p.fsAvail, let fraction = p.usedFraction,
                      size >= 2_000_000_000, (1 - fraction) * 100 < c.value(.disk) else { continue }
                out.append(Alert(id: "sys.disk.\(mount)", severity: .warning, rule: .disk,
                                 title: "\(d.kind) almost full", detail: "\(Fmt.bytes(free)) free of \(Fmt.bytes(size)) on \(mount)."))
            }
        }
        for mount in s.storage.unmounted {
            out.append(Alert(id: "sys.unmounted.\(mount)", severity: .warning, rule: .driveMissing,
                             title: "\(mount) isn't mounted",
                             detail: "/etc/fstab lists a drive for \(mount), but it isn't mounted. Check the drive is connected, then mount it again.",
                             fix: "sudo mount -a"))
        }
        if (1 - h.memUsedFraction) * 100 < c.value(.memory) {
            out.append(Alert(id: "sys.mem", severity: .warning, rule: .memory,
                             title: "Memory almost full", detail: "\(Fmt.bytes(h.memAvailable ?? 0)) available."))
        }
        if !h.memoryCgroup {
            out.append(Alert(id: "sys.cgroup", severity: .info, rule: .memoryCgroup,
                             title: "Per-container memory is off",
                             detail: "The kernel's memory cgroup is disabled, so Docker reports 0 B for every container. Add cgroup_enable=memory to the boot command line, then reboot.",
                             fix: "sudo sed -i '1 s/$/ cgroup_enable=memory/' /boot/firmware/cmdline.txt && sudo reboot"))
        }
        return out
    }

    // MARK: Containers
    static func containers(_ s: Snapshot) -> [Alert] {
        var out: [Alert] = []
        for c in s.containers {
            if c.state != "running" && c.expectedRunning {
                out.append(Alert(id: "ctr.down.\(c.name)", severity: .critical, rule: .containerDown,
                                 title: "\(c.name) is \(c.state)", detail: "Exit code \(c.exitCode). Restart policy is \(c.policy)."))
            } else if c.health == "unhealthy" {
                out.append(Alert(id: "ctr.unhealthy.\(c.name)", severity: .critical, rule: .containerUnhealthy,
                                 title: "\(c.name) is unhealthy", detail: "Its healthcheck is failing."))
            } else if c.state == "restarting" {
                out.append(Alert(id: "ctr.restarting.\(c.name)", severity: .warning, rule: .containerRestarting,
                                 title: "\(c.name) keeps restarting", detail: "Restarted \(c.restarts) times."))
            }
            if c.tokenInArgs {
                out.append(Alert(id: "sec.token.\(c.name)", severity: .warning, rule: .tokenInArgs,
                                 title: "\(c.name) has a token in its command line",
                                 detail: "Anyone who can run `docker inspect` can read it. Remove the container, and rotate the token if it is still valid.",
                                 fix: "docker rm \(c.name)"))
            }
        }
        return out
    }

    // MARK: Router
    static func router(_ s: Snapshot, _ c: AlertConfig) -> [Alert] {
        guard let r = s.router else { return [] }
        var out: [Alert] = []
        if let ctr = s.container(r.container), ctr.state != "running" {
            out.append(Alert(id: "rt.container", severity: .critical, rule: .routerContainer,
                             title: "Router container is \(ctr.state)", detail: "Devices on the Pi's network have no internet until \(r.container) is running."))
            return out
        }
        if !r.dnsmasqRunning {
            out.append(Alert(id: "rt.dnsmasq", severity: .critical, rule: .dhcp,
                             title: "DHCP/DNS server stopped", detail: "dnsmasq isn't running inside \(r.container)."))
        }
        if !r.ipForward {
            out.append(Alert(id: "rt.forward", severity: .critical, rule: .forwarding,
                             title: "IP forwarding is off", detail: "The Pi won't route packets between \(r.lanIf) and \(r.wanIf)."))
        }
        if r.rules.count < 3 {
            out.append(Alert(id: "rt.rules", severity: .critical, rule: .natRules,
                             title: "NAT rules missing", detail: "Expected 3 firewall rules, found \(r.rules.count). Restart the router container."))
        }
        if let lan = s.interface(r.lanIf), !lan.carrier {
            out.append(Alert(id: "rt.carrier", severity: .warning, rule: .cable,
                             title: "Ethernet cable unplugged", detail: "\(r.lanIf) has no link."))
        }
        if let n = r.conntrackCount, let max = r.conntrackMax, max > 0, Double(n) / Double(max) * 100 > c.value(.natTable) {
            out.append(Alert(id: "rt.conntrack", severity: .warning, rule: .natTable,
                             title: "NAT table nearly full", detail: "\(n) of \(max) connections tracked."))
        }
        let ping = s.wan.internet
        if ping.lossPct >= c.value(.packetLoss) {
            out.append(Alert(id: "rt.wan.loss", severity: .critical, rule: .packetLoss,
                             title: "Internet unreachable from the Pi", detail: "\(Int(ping.lossPct))% packet loss to \(ping.target)."))
        } else if let avg = ping.avgMs, avg > c.value(.latency) {
            out.append(Alert(id: "rt.wan.latency", severity: .warning, rule: .latency,
                             title: "High internet latency", detail: "\(Fmt.ms(avg)) average to \(ping.target)."))
        }
        if let sig = s.wifi?.signal, Double(sig) < c.value(.wifi) {
            out.append(Alert(id: "rt.wifi", severity: .warning, rule: .wifi,
                             title: "Weak Wi-Fi uplink", detail: "Signal \(sig)% on \(s.wifi?.ssid ?? "Wi-Fi"). Everything on the Pi's network goes over this link."))
        }
        return out
    }

    // MARK: Cloudflare
    static func cloudflare(_ s: Snapshot, _ input: AlertInput) -> [Alert] {
        var out: [Alert] = []
        let c = input.config
        for t in s.tunnels {
            if t.kind == "systemd" && t.authFailing {
                out.append(Alert(id: "cf.auth.\(t.name)", severity: .warning, rule: .tunnelAuth,
                                 title: "\(t.name) can't authenticate",
                                 detail: "Cloudflare rejects its token (\"Invalid tunnel secret\"), so it reconnects forever (\(t.terminatedLastDay) failures in 24 h). It looks like a leftover from before the Docker tunnels.",
                                 fix: "sudo systemctl disable --now cloudflared"))
                continue
            }
            guard t.isRunning else { continue }
            if !t.isConnected {
                out.append(Alert(id: "cf.down.\(t.name)", severity: .critical, rule: .tunnelDown,
                                 title: "Tunnel \(t.name) is down", detail: "0 connections to Cloudflare. Sites behind it are offline."))
            } else if let n = t.metrics?.readyConnections, n < 4 {
                out.append(Alert(id: "cf.degraded.\(t.name)", severity: .warning, rule: .tunnelDegraded,
                                 title: "Tunnel \(t.name) degraded", detail: "\(n) of 4 edge connections up."))
            }
            if t.isOutdated, let latest = t.latestVersion {
                out.append(Alert(id: "cf.outdated.\(t.name)", severity: .info, rule: .tunnelOutdated,
                                 title: "\(t.name) is out of date",
                                 detail: "Running \(t.metrics?.version ?? "?"), latest is \(latest)."))
            }

            // Traffic spike: requests/min now vs. the previous 30 minutes (pi-watchdog rule).
            let series = input.history.series(Metric.tunnelReq(t.name))
            if let now = series.mean(from: 120, to: 0, now: input.now),
               let base = series.mean(from: 1800, to: 120, now: input.now),
               now > 30, now > base * c.value(.trafficSpike) {
                out.append(Alert(id: "cf.spike.\(t.name)", severity: .warning, rule: .trafficSpike,
                                 title: "Traffic spike on \(t.name)",
                                 detail: "\(Int(now)) req/min vs. a \(Int(base)) req/min baseline (\(String(format: "%.0f", now / max(base, 1)))×)."))
            }
            // 5xx error rate over the last few minutes
            let errs = input.history.series(Metric.tunnel5xx(t.name)).mean(from: 300, to: 0, now: input.now) ?? 0
            let reqs = series.mean(from: 300, to: 0, now: input.now) ?? 0
            if reqs >= 5, errs / reqs * 100 > c.value(.serverErrors) {
                out.append(Alert(id: "cf.5xx.\(t.name)", severity: .warning, rule: .serverErrors,
                                 title: "Server errors through \(t.name)",
                                 detail: "\(Int(errs / reqs * 100))% of requests return 5xx."))
            }
        }
        for p in input.publicChecks where !p.isUp {
            out.append(Alert(id: "pub.\(p.url)", severity: .critical, rule: .publicSite,
                             title: "\(URL(string: p.url)?.host ?? p.url) is down",
                             detail: p.tunnelProblem ? "Cloudflare answered \(p.status ?? 0): the tunnel isn't connected." : (p.error ?? "HTTP \(p.status ?? 0)")))
        }
        return out
    }

    // MARK: Services (from services.toml, plus discovered ones)
    static func services(_ s: Snapshot, _ input: AlertInput) -> [Alert] {
        var out: [Alert] = []
        if let error = s.servicesConfig.error {
            out.append(Alert(id: "svc.config", severity: .warning, rule: .servicesConfig,
                             title: "services.toml couldn't be read",
                             detail: "\(s.servicesConfig.path): \(error). Services fall back to auto-discovery until it's fixed."))
        }
        for svc in s.services {
            for c in svc.checks where !c.ok {
                out.append(Alert(id: "svc.http.\(c.url)", severity: .critical, rule: .webCheck,
                                 title: "\(svc.name): \(c.name) not responding",
                                 detail: "\(c.url) → \(c.status.map { "HTTP \($0)" } ?? "no response")"))
            }
            if let mc = svc.minecraft, !mc.online {
                out.append(Alert(id: "svc.mc.\(svc.name)", severity: .critical, rule: .minecraft,
                                 title: "\(svc.name) isn't answering",
                                 detail: "lazymc didn't respond on port \(mc.statusPort ?? mc.port). \(mc.error ?? "")"))
            }
            if let u = svc.updater, let d = u.date, input.now.timeIntervalSince(d) > input.config.value(.updaterQuiet) * 60 {
                out.append(Alert(id: "svc.updater.\(svc.name)", severity: .warning, rule: .updaterQuiet,
                                 title: "\(svc.name) auto-updater is quiet",
                                 detail: "\(u.container) hasn't logged anything since \(Fmt.ago(d))."))
            }
        }
        return out
    }
}
