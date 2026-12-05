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
    let category: Category
    let title: String
    let detail: String
    /// A command you could run to fix it (shown with a Copy button), never run automatically.
    var fix: String? = nil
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
    var tempWarnC: Double = 75
    var spikeMultiplier: Double = 5
    var now = Date()
}

/// All alert rules. Pure function: data in, alerts out.
enum AlertRules {
    static func evaluate(_ input: AlertInput) -> [Alert] {
        var out: [Alert] = []

        if input.consecutiveFailures >= 2 {
            out.append(Alert(id: "conn.down", severity: .critical, category: .connection,
                             title: "Can't reach the Pi",
                             detail: input.lastError ?? "SSH failed \(input.consecutiveFailures) times in a row"))
        }
        guard let s = input.snapshot else { return out }

        out += system(s, input)
        out += containers(s)
        out += router(s, input)
        out += cloudflare(s, input)
        out += services(s, input)
        return out.sorted { ($0.severity, $1.title) > ($1.severity, $0.title) }
    }

    // MARK: System
    static func system(_ s: Snapshot, _ input: AlertInput) -> [Alert] {
        var out: [Alert] = []
        let h = s.host
        if h.tempC >= input.tempWarnC + 5 {
            out.append(Alert(id: "sys.temp", severity: .critical, category: .system,
                             title: "CPU is hot: \(Fmt.temp(h.tempC))", detail: "The Pi 5 starts throttling at 85 °C. Check the fan and airflow."))
        } else if h.tempC >= input.tempWarnC {
            out.append(Alert(id: "sys.temp", severity: .warning, category: .system,
                             title: "CPU is warm: \(Fmt.temp(h.tempC))", detail: "Above your \(Int(input.tempWarnC)) °C threshold."))
        }
        if let t = h.throttled, ThrottleFlags.isActive(t) {
            out.append(Alert(id: "sys.throttle", severity: .critical, category: .system,
                             title: "Pi is throttling right now", detail: "vcgencmd reports \(Fmt.hex(t)). Usually a weak power supply (under-voltage) or heat."))
        }
        if 1 - h.diskUsedFraction < 0.10 {
            out.append(Alert(id: "sys.disk", severity: .warning, category: .system,
                             title: "Disk almost full", detail: "\(Fmt.bytes(h.diskFree)) free of \(Fmt.bytes(h.diskTotal))."))
        }
        if 1 - h.memUsedFraction < 0.08 {
            out.append(Alert(id: "sys.mem", severity: .warning, category: .system,
                             title: "Memory almost full", detail: "\(Fmt.bytes(h.memAvailable ?? 0)) available."))
        }
        if !h.memoryCgroup {
            out.append(Alert(id: "sys.cgroup", severity: .info, category: .system,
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
                out.append(Alert(id: "ctr.down.\(c.name)", severity: .critical, category: .containers,
                                 title: "\(c.name) is \(c.state)", detail: "Exit code \(c.exitCode). Restart policy is \(c.policy)."))
            } else if c.health == "unhealthy" {
                out.append(Alert(id: "ctr.unhealthy.\(c.name)", severity: .critical, category: .containers,
                                 title: "\(c.name) is unhealthy", detail: "Its healthcheck is failing."))
            } else if c.state == "restarting" {
                out.append(Alert(id: "ctr.restarting.\(c.name)", severity: .warning, category: .containers,
                                 title: "\(c.name) keeps restarting", detail: "Restarted \(c.restarts) times."))
            }
            if c.tokenInArgs {
                out.append(Alert(id: "sec.token.\(c.name)", severity: .warning, category: .security,
                                 title: "\(c.name) has a token in its command line",
                                 detail: "Anyone who can run `docker inspect` can read it. Remove the container, and rotate the token if it is still valid.",
                                 fix: "docker rm \(c.name)"))
            }
        }
        return out
    }

    // MARK: Router
    static func router(_ s: Snapshot, _ input: AlertInput) -> [Alert] {
        guard let r = s.router else { return [] }
        var out: [Alert] = []
        if let c = s.container(r.container), c.state != "running" {
            out.append(Alert(id: "rt.container", severity: .critical, category: .router,
                             title: "Router container is \(c.state)", detail: "Devices on the Pi's network have no internet until \(r.container) is running."))
            return out
        }
        if !r.dnsmasqRunning {
            out.append(Alert(id: "rt.dnsmasq", severity: .critical, category: .router,
                             title: "DHCP/DNS server stopped", detail: "dnsmasq isn't running inside \(r.container)."))
        }
        if !r.ipForward {
            out.append(Alert(id: "rt.forward", severity: .critical, category: .router,
                             title: "IP forwarding is off", detail: "The Pi won't route packets between \(r.lanIf) and \(r.wanIf)."))
        }
        if r.rules.count < 3 {
            out.append(Alert(id: "rt.rules", severity: .critical, category: .router,
                             title: "NAT rules missing", detail: "Expected 3 firewall rules, found \(r.rules.count). Restart the router container."))
        }
        if let lan = s.interface(r.lanIf), !lan.carrier {
            out.append(Alert(id: "rt.carrier", severity: .warning, category: .router,
                             title: "Ethernet cable unplugged", detail: "\(r.lanIf) has no link."))
        }
        if let n = r.conntrackCount, let max = r.conntrackMax, max > 0, Double(n) / Double(max) > 0.8 {
            out.append(Alert(id: "rt.conntrack", severity: .warning, category: .router,
                             title: "NAT table nearly full", detail: "\(n) of \(max) connections tracked."))
        }
        let ping = s.wan.internet
        if ping.lossPct >= 50 {
            out.append(Alert(id: "rt.wan.loss", severity: .critical, category: .router,
                             title: "Internet unreachable from the Pi", detail: "\(Int(ping.lossPct))% packet loss to \(ping.target)."))
        } else if let avg = ping.avgMs, avg > 100 {
            out.append(Alert(id: "rt.wan.latency", severity: .warning, category: .router,
                             title: "High internet latency", detail: "\(Fmt.ms(avg)) average to \(ping.target)."))
        }
        if let sig = s.wifi?.signal, sig < 40 {
            out.append(Alert(id: "rt.wifi", severity: .warning, category: .router,
                             title: "Weak Wi-Fi uplink", detail: "Signal \(sig)% on \(s.wifi?.ssid ?? "Wi-Fi"). Everything on the Pi's network goes over this link."))
        }
        return out
    }

    // MARK: Cloudflare
    static func cloudflare(_ s: Snapshot, _ input: AlertInput) -> [Alert] {
        var out: [Alert] = []
        for t in s.tunnels {
            if t.kind == "systemd" && t.authFailing {
                out.append(Alert(id: "cf.auth.\(t.name)", severity: .warning, category: .cloudflare,
                                 title: "\(t.name) can't authenticate",
                                 detail: "Cloudflare rejects its token (\"Invalid tunnel secret\"), so it reconnects forever (\(t.terminatedLastDay) failures in 24 h). It looks like a leftover from before the Docker tunnels.",
                                 fix: "sudo systemctl disable --now cloudflared"))
                continue
            }
            guard t.isRunning else { continue }
            if !t.isConnected {
                out.append(Alert(id: "cf.down.\(t.name)", severity: .critical, category: .cloudflare,
                                 title: "Tunnel \(t.name) is down", detail: "0 connections to Cloudflare. Sites behind it are offline."))
            } else if let n = t.metrics?.readyConnections, n < 4 {
                out.append(Alert(id: "cf.degraded.\(t.name)", severity: .warning, category: .cloudflare,
                                 title: "Tunnel \(t.name) degraded", detail: "\(n) of 4 edge connections up."))
            }
            if t.isOutdated, let latest = t.latestVersion {
                out.append(Alert(id: "cf.outdated.\(t.name)", severity: .info, category: .cloudflare,
                                 title: "\(t.name) is out of date",
                                 detail: "Running \(t.metrics?.version ?? "?"), latest is \(latest)."))
            }

            // Traffic spike: requests/min now vs. the previous 30 minutes (pi-watchdog rule).
            let series = input.history.series(Metric.tunnelReq(t.name))
            if let now = series.mean(from: 120, to: 0, now: input.now),
               let base = series.mean(from: 1800, to: 120, now: input.now),
               now > 30, now > base * input.spikeMultiplier {
                out.append(Alert(id: "cf.spike.\(t.name)", severity: .warning, category: .cloudflare,
                                 title: "Traffic spike on \(t.name)",
                                 detail: "\(Int(now)) req/min vs. a \(Int(base)) req/min baseline (\(String(format: "%.0f", now / max(base, 1)))×)."))
            }
            // 5xx error rate over the last few minutes
            let errs = input.history.series(Metric.tunnel5xx(t.name)).mean(from: 300, to: 0, now: input.now) ?? 0
            let reqs = series.mean(from: 300, to: 0, now: input.now) ?? 0
            if reqs >= 5, errs / reqs > 0.1 {
                out.append(Alert(id: "cf.5xx.\(t.name)", severity: .warning, category: .cloudflare,
                                 title: "Server errors through \(t.name)",
                                 detail: "\(Int(errs / reqs * 100))% of requests return 5xx."))
            }
        }
        for p in input.publicChecks where !p.isUp {
            out.append(Alert(id: "pub.\(p.url)", severity: .critical, category: .cloudflare,
                             title: "\(URL(string: p.url)?.host ?? p.url) is down",
                             detail: p.tunnelProblem ? "Cloudflare answered \(p.status ?? 0): the tunnel isn't connected." : (p.error ?? "HTTP \(p.status ?? 0)")))
        }
        return out
    }

    // MARK: Services (from services.toml, plus discovered ones)
    static func services(_ s: Snapshot, _ input: AlertInput) -> [Alert] {
        var out: [Alert] = []
        if let error = s.servicesConfig.error {
            out.append(Alert(id: "svc.config", severity: .warning, category: .services,
                             title: "services.toml couldn't be read",
                             detail: "\(s.servicesConfig.path): \(error). Services fall back to auto-discovery until it's fixed."))
        }
        for svc in s.services {
            for c in svc.checks where !c.ok {
                out.append(Alert(id: "svc.http.\(c.url)", severity: .critical, category: .services,
                                 title: "\(svc.name): \(c.name) not responding",
                                 detail: "\(c.url) → \(c.status.map { "HTTP \($0)" } ?? "no response")"))
            }
            if let mc = svc.minecraft {
                if !mc.online {
                    out.append(Alert(id: "svc.mc.\(svc.name)", severity: .critical, category: .services,
                                     title: "\(svc.name) isn't answering",
                                     detail: "lazymc didn't respond on port \(mc.statusPort ?? mc.port). \(mc.error ?? "")"))
                }
                if let b = mc.latestBackup, input.now.timeIntervalSince(b.date) > 26 * 3600 {
                    out.append(Alert(id: "svc.mc.backup.\(svc.name)", severity: .warning, category: .services,
                                     title: "\(svc.name) backup is stale",
                                     detail: "Last backup was \(Fmt.ago(b.date)). They normally run daily."))
                }
            }
            if let u = svc.updater, let d = u.date, input.now.timeIntervalSince(d) > 15 * 60 {
                out.append(Alert(id: "svc.updater.\(svc.name)", severity: .warning, category: .services,
                                 title: "\(svc.name) auto-updater is quiet",
                                 detail: "\(u.container) hasn't logged anything since \(Fmt.ago(d))."))
            }
        }
        return out
    }
}
