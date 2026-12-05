import SwiftUI

/// Direction B: the compact panel under the menu bar icon.
struct MenuBarView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let s = monitor.snapshot {
                readouts(s.host)
                router(s)
                section("Tunnels") {
                    ForEach(s.tunnels.filter(\.isRunning)) { t in
                        row(t.level, t.name, t.isConnected
                            ? String(format: "%.0f req/min", monitor.history.last(Metric.tunnelReq(t.name)) ?? 0)
                            : "Not connected")
                    }
                }
                section("Containers") {
                    let groups = Dictionary(grouping: s.containers) { $0.projectName ?? "No project" }
                    ForEach(groups.keys.sorted(), id: \.self) { k in
                        let list = groups[k]!
                        row(list.filter(\.expectedRunning).map(\.level).max() ?? .off, k,
                            "\(list.filter(\.isRunning).count) of \(list.count)")
                    }
                }
                let problems = monitor.alerts.filter { $0.severity >= .warning }
                if !problems.isEmpty {
                    section("Needs attention") {
                        ForEach(problems.prefix(3)) { a in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: a.severity.symbol).foregroundStyle(a.severity.color)
                                    .accessibilityLabel(a.severity.label)
                                Text(a.title).lineLimit(1)
                            }
                            .font(.callout)
                        }
                    }
                }
            } else {
                Text(connectionText).foregroundStyle(.secondary).padding(.vertical, 20)
            }
            Divider()
            HStack {
                Button("Open Pi Monitor") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                Button { monitor.refreshNow() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh now")
                    .accessibilityLabel("Refresh now")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private var connectionText: String {
        if case .failed(let msg) = monitor.connection { return "Can't reach \(settings.sshHost). \(msg)" }
        return "Connecting to \(settings.sshHost)…"
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable().frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(monitor.snapshot?.host.hostname ?? settings.sshHost).font(.headline)
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            SettingsLink { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Settings")
        }
    }

    private var summary: String {
        let warn = monitor.alerts.filter { $0.severity >= .warning }.count
        let up = monitor.snapshot.map { "up \(Fmt.duration($0.host.uptimeS))" } ?? ""
        return warn == 0 ? "All good, \(up)" : "\(warn) issue\(warn == 1 ? "" : "s"), \(up)"
    }

    private func readouts(_ h: PiHost) -> some View {
        HStack(spacing: 14) {
            mini("CPU", Fmt.pct(monitor.cpuPercent), (monitor.cpuPercent ?? 0) / 100, Theme.series1)
            mini("Temp", String(format: "%.0f°", h.tempC), min(h.tempC / 85, 1), h.tempC >= settings.tempWarnC ? Theme.warning : Theme.series2)
            mini("Memory", Fmt.pct(h.memUsedFraction * 100), h.memUsedFraction, Theme.series1)
            mini("Disk", Fmt.pct(h.diskUsedFraction * 100), h.diskUsedFraction, Theme.series1)
        }
    }

    private func mini(_ label: String, _ value: String, _ fraction: Double, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
            Meter(fraction: fraction, tint: tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func router(_ s: Snapshot) -> some View {
        let lease = s.router?.leases.first
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "gamecontroller.fill").foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(lease?.displayName ?? "No LAN devices").font(.callout.weight(.semibold))
                    Text(lease.map { "\($0.isReachable ? "Online" : "Idle") at \($0.ip)" } ?? "Waiting for DHCP")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("↓ \(Fmt.rate(monitor.history.last(Metric.lanDown)))")
                    Text("↑ \(Fmt.rate(monitor.history.last(Metric.lanUp)))").foregroundStyle(.secondary)
                }
                .font(.caption).monospacedDigit()
            }
            Sparkline(samples: monitor.history[Metric.lanDown]).frame(height: 26)
            Text("Internet ping \(Fmt.ms(s.wan.internet.avgMs)), Wi‑Fi signal \(s.wifi?.signal.map { "\($0)%" } ?? "unknown")")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func row(_ level: Level, _ name: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            StatusDot(level: level, size: 7)
            Text(name).lineLimit(1)
            Spacer()
            Text(value).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
