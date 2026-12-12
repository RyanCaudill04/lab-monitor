import SwiftUI
import Charts

/// Status hero on the left (how the Pi is doing), a rail on the right (how you reach it,
/// what needs you, shortcuts).
struct OverviewView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    var go: (NavSection) -> Void

    var body: some View {
        if let s = monitor.snapshot {
            Page(title: "Overview") {
                HStack(alignment: .top, spacing: Theme.gap) {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        hero(s)
                        vitals(s.host)
                        recent
                        running(s)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    VStack(alignment: .leading, spacing: 14) {
                        ConnectionCard(snapshot: s, sshHost: settings.sshHost)
                        attention
                        shortcuts
                    }
                    .frame(width: 300)
                }
            }
        }
    }

    // MARK: Hero: one sentence on how the Pi is doing

    private func hero(_ s: Snapshot) -> some View {
        let n = monitor.problems.count
        let level = monitor.worstLevel
        let (kicker, headline): (String, String) = switch level {
        case .bad: ("Problem", "\(Fmt.count(n, "thing")) on \(s.host.hostname) need\(n == 1 ? "s" : "") you")
        case .warn: ("Needs attention", "\(Fmt.count(n, "thing")) on \(s.host.hostname) need\(n == 1 ? "s" : "") a look")
        default: ("Healthy", "\(s.host.hostname) is running well")
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(kicker.uppercased())
                .font(.system(size: 12, weight: .semibold)).tracking(0.4)
                .foregroundStyle(level == .off ? Color.secondary : level.color)
            Text(headline).font(.system(size: 34, weight: .regular, design: .serif))
            Text("\(s.host.shortModel) · up \(Fmt.duration(s.host.uptimeS))")
                .font(Theme.body).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Vitals: four meters on fixed scales

    private func vitals(_ h: PiHost) -> some View {
        let tempLimit = monitor.settings.alerts.value(.temperature)
        return HStack(alignment: .top, spacing: 14) {
            Vital(label: "CPU", value: Fmt.pct(monitor.cpuPercent, digits: 1),
                  fraction: (monitor.cpuPercent ?? 0) / 100,
                  caption: String(format: "Load %.2f", h.load.first ?? 0))
            Vital(label: "Temperature", value: String(format: "%.1f °C", h.tempC),
                  fraction: (h.tempC - 30) / 60, caption: thermalCaption(h),
                  tint: h.tempC >= tempLimit ? Theme.warning : Theme.series2,
                  level: h.tempC >= tempLimit ? .warn : nil)
            Vital(label: "Memory", value: Fmt.pct(h.memUsedFraction * 100), fraction: h.memUsedFraction,
                  caption: "\(Fmt.bytes(h.memAvailable)) free")
            Vital(label: "Disk", value: Fmt.pct(h.diskUsedFraction * 100), fraction: h.diskUsedFraction,
                  caption: "\(Fmt.bytes(h.diskFree)) free",
                  tint: h.diskUsedFraction > 0.9 ? Theme.critical : Theme.series1)
        }
    }

    private func thermalCaption(_ h: PiHost) -> String {
        guard let t = h.throttled else { return "Throttle state unknown" }
        if ThrottleFlags.isActive(t) { return "Throttling now" }
        if let fan = h.fanRpm, fan > 0 { return "Fan \(fan) rpm" }
        return t == 0 ? "Not throttled" : "Throttled earlier"
    }

    // MARK: Recent: CPU and temperature, each on its own scale

    private var recent: some View {
        Card(settings.chartWindowLabel) {
            HStack(alignment: .top, spacing: 24) {
                miniChart("CPU", key: Metric.cpu, unit: "%", domain: 0...100, tint: Theme.series1)
                miniChart("Temperature", key: Metric.temp, unit: "°C", domain: 30...90, tint: Theme.series2)
            }
        }
    }

    private func miniChart(_ title: String, key: String, unit: String, domain: ClosedRange<Double>, tint: Color) -> some View {
        let data = monitor.history[key]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Capsule().fill(tint).frame(width: 10, height: 3)
                Text(title).font(Theme.label).foregroundStyle(.secondary)
            }
            Chart(data) {
                AreaMark(x: .value("Time", $0.date), yStart: .value("base", domain.lowerBound), yEnd: .value(unit, $0.value))
                    .foregroundStyle(tint.opacity(0.10)).interpolationMethod(.monotone)
                LineMark(x: .value("Time", $0.date), y: .value(unit, $0.value)).foregroundStyle(tint).benchLine()
            }
            .chartYScale(domain: domain)
            .benchTimeAxes { String(format: "%.0f%@", $0, unit) }
            .frame(height: 130)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Running: tunnels, apps, containers at a glance

    private func running(_ s: Snapshot) -> some View {
        let tunnels = s.tunnels.filter(\.isRunning)
        let connected = tunnels.filter(\.isConnected).count
        let reqs = tunnels.reduce(0.0) { $0 + (monitor.history.last(Metric.tunnelReq($1.name)) ?? 0) }
        let appLevels = s.services.map { $0.level(in: s, stopped: settings.stoppedApps) }.filter { $0 != .off }
        let appsUp = appLevels.filter { $0 == .ok }.count
        let expected = s.containers.filter(\.expectedRunning)
        let ctrRunning = s.containers.filter(\.isRunning).count
        let stoppedOnPurpose = Set(s.services.filter { settings.stoppedApps[$0.name] != nil }.flatMap(\.containers))
        let ctrDown = expected.filter { !$0.isRunning && !stoppedOnPurpose.contains($0.name) }.count

        return HStack(alignment: .top, spacing: 14) {
            Tile(label: "Tunnels", value: "\(connected) connected",
                 caption: connected < tunnels.count ? "\(tunnels.count - connected) not connected" : String(format: "%.0f req/min", reqs),
                 level: connected < tunnels.count ? .warn : .ok) { go(.cloudflare) }
            Tile(label: "Apps", value: "\(appsUp) up",
                 caption: appsUp < appLevels.count ? "\(appLevels.count - appsUp) need\(appLevels.count - appsUp == 1 ? "s" : "") a look" : "All responding",
                 level: appLevels.max() ?? .ok) { go(.apps) }
            Tile(label: "Containers", value: "\(ctrRunning) running",
                 caption: ctrDown > 0 ? "\(ctrDown) stopped" : "of \(s.containers.count)",
                 level: ctrDown > 0 ? .bad : .ok) { go(.containers) }
        }
    }

    // MARK: Rail

    private var attention: some View {
        let problems = monitor.problems
        let notes = monitor.alerts.count - problems.count
        return Card("Attention", trailing: AnyView(Button("All alerts") { go(.alerts) }.buttonStyle(.textLink))) {
            if problems.isEmpty {
                Label("Nothing needs you right now", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.good)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(problems) { AlertRow(alert: $0, compact: true) }
            }
            if notes > 0 {
                Button("\(Fmt.count(notes, "note")), such as available updates") { go(.alerts) }
                    .buttonStyle(.textLink)
            }
        }
    }

    private var shortcuts: some View {
        VStack(spacing: 8) {
            shortcut("Open Terminal", symbol: "terminal") { go(.terminal) }
            shortcut("Open an app", symbol: "square.grid.3x3") { go(.apps) }
        }
    }

    private func shortcut(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.horizontal, 14)
        }
        .buttonStyle(WellButtonStyle())
    }
}

// MARK: - Pieces

/// One vital: label, value, a meter on a fixed scale, caption.
private struct Vital: View {
    var label: String
    var value: String
    var fraction: Double
    var caption: String
    var tint: Color = Theme.series1
    var level: Level? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label).font(Theme.label).foregroundStyle(.secondary)
                if let level, level > .ok {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(level.color)
                        .accessibilityLabel(level.word)
                }
            }
            Text(value).font(.system(size: 24, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
            Meter(fraction: fraction, tint: tint)
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .well(padding: 16)
        .accessibilityElement(children: .combine)
    }
}

/// A summary tile that opens its screen.
private struct Tile: View {
    var label: String
    var value: String
    var caption: String
    var level: Level
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(label).font(Theme.label).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
                Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                HStack(spacing: 5) {
                    StatusDot(level: level, size: 6)
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .well(padding: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}

/// How this Mac reaches the Pi: the path, then the details that matter when it changes.
private struct ConnectionCard: View {
    var snapshot: Snapshot
    var sshHost: String

    var body: some View {
        let ts = snapshot.tailscale
        Card("Connection", trailing: AnyView(badge(ts))) {
            VStack(alignment: .leading, spacing: 0) {
                node("This Mac", ip: ts?.clientIp, filled: false)
                segment(ts)
                node(snapshot.host.hostname, ip: ts?.peer != nil ? ts?.ip : nil, filled: true)
            }
            VStack(spacing: 0) {
                if let ts {
                    row("Route", ts.route.detail)
                    if case .direct(let endpoint) = ts.route { row("Endpoint", endpoint, mono: true) }
                    row("SSH host", sshHost)
                    if let tailnet = ts.tailnet { row("Tailnet", tailnet) }
                    keyRow(ts)
                } else {
                    row("Route", "SSH, not Tailscale")
                    row("SSH host", sshHost)
                    row("Tailscale", "Not running on the Pi")
                }
            }
        }
    }

    private func badge(_ ts: Tailscale?) -> some View {
        Pill(text: ts?.peer != nil ? "Tailscale" : "SSH", level: ts?.peer != nil ? .ok : .off)
    }

    private func node(_ name: String, ip: String?, filled: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .strokeBorder(Color.primary, lineWidth: 2)
                .background(Circle().fill(filled ? Color.primary : .clear))
                .frame(width: 11, height: 11)
            Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if let ip { Text(ip).font(Theme.mono).foregroundStyle(.secondary).lineLimit(1) }
        }
    }

    private func segment(_ ts: Tailscale?) -> some View {
        let route = ts?.route ?? .local
        let color = route.level == .off ? Color.secondary : route.level.color
        return HStack(spacing: 14) {
            Rectangle().fill(color).frame(width: 2)
            Text(ts == nil ? "SSH" : route.word)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(color)
                .padding(.vertical, 9)
        }
        .padding(.leading, 4.5)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Connection: \(ts == nil ? "SSH" : route.word)")
    }

    private func row(_ label: String, _ value: String, mono: Bool = false, tint: Color? = nil) -> some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 12) {
                Text(label).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(value)
                    .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5, weight: tint == nil ? .regular : .semibold))
                    .foregroundStyle(tint ?? .primary)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            .font(.system(size: 12.5))
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder private func keyRow(_ ts: Tailscale) -> some View {
        if let d = ts.keyExpiryDate {
            row("Pi key", "Expires \(d.formatted(date: .abbreviated, time: .omitted))",
                tint: ts.keyExpiresSoon() ? Theme.critical : Theme.warning)
        } else {
            row("Pi key", "Never expires")
        }
    }
}
