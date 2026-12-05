import SwiftUI

/// Direction B: the compact panel under the menu bar icon.
struct MenuBarView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let s = monitor.snapshot {
                gauges(s.host)
                router(s)
                tunnels(s)
                containers(s)
                if !monitor.alerts.isEmpty { alerts }
            } else {
                Text(connectionText).foregroundStyle(.secondary).padding(.vertical, 20)
            }
            Divider()
            HStack {
                Button("Open Dashboard") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                Button { monitor.refreshNow() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh now")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private var connectionText: String {
        if case .failed(let msg) = monitor.connection { return "Can't reach \(settings.sshHost): \(msg)" }
        return "Connecting to \(settings.sshHost)…"
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(settings.sshHost).font(.headline)
                HStack(spacing: 6) {
                    StatusDot(level: monitor.worstLevel)
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.borderless)
        }
    }

    private var summary: String {
        let warn = monitor.alerts.filter { $0.severity >= .warning }.count
        let up = monitor.snapshot.map { "up \(Fmt.duration($0.host.uptimeS))" } ?? ""
        return warn == 0 ? "All systems normal · \(up)" : "\(warn) issue\(warn == 1 ? "" : "s") · \(up)"
    }

    private func gauges(_ h: PiHost) -> some View {
        HStack(spacing: 8) {
            Gauge(value: (monitor.cpuPercent ?? 0) / 100) { Text("CPU") } currentValueLabel: { Text(Fmt.pct(monitor.cpuPercent)) }
            Gauge(value: min(h.tempC / 85, 1)) { Text("Temp") } currentValueLabel: { Text(String(format: "%.0f°", h.tempC)) }
                .tint(h.tempC > 70 ? .orange : .green)
            Gauge(value: h.memUsedFraction) { Text("Mem") } currentValueLabel: { Text(Fmt.pct(h.memUsedFraction * 100)) }
            Gauge(value: h.diskUsedFraction) { Text("Disk") } currentValueLabel: { Text(Fmt.pct(h.diskUsedFraction * 100)) }
        }
        .gaugeStyle(.accessoryCircular)
        .frame(maxWidth: .infinity)
    }

    private func router(_ s: Snapshot) -> some View {
        let lease = s.router?.leases.first
        return VStack(alignment: .leading, spacing: 6) {
            Text("Router").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Image(systemName: "gamecontroller.fill").foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(lease.map { "\($0.displayName) · \($0.isReachable ? "online" : "idle")" } ?? "No LAN devices")
                        .font(.callout.weight(.semibold))
                    Text(lease?.ip ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("↓ \(Fmt.rate(monitor.history.last(Metric.lanDown)))")
                    Text("↑ \(Fmt.rate(monitor.history.last(Metric.lanUp)))").foregroundStyle(.secondary)
                }
                .font(.caption.monospaced())
            }
            HStack {
                Text("ping \(Fmt.ms(s.wan.internet.avgMs))")
                Text("· \(Fmt.int(s.router?.conntrackCount)) NAT")
                Text("· Wi‑Fi \(s.wifi?.signal.map { "\($0)%" } ?? "—")")
            }
            .font(.caption).foregroundStyle(.secondary)
            Sparkline(samples: monitor.history[Metric.lanDown]).frame(height: 28)
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func tunnels(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cloudflare").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(s.tunnels.filter(\.isRunning)) { t in
                HStack {
                    StatusDot(level: t.level)
                    Text(t.name).lineLimit(1)
                    Spacer()
                    Text(t.isConnected ? String(format: "%.0f req/min", monitor.history.last(Metric.tunnelReq(t.name)) ?? 0) : "down")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
        }
    }

    private func containers(_ s: Snapshot) -> some View {
        let groups = Dictionary(grouping: s.containers) { $0.projectName ?? "Other" }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Containers").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(groups.keys.sorted(), id: \.self) { k in
                let list = groups[k]!
                HStack {
                    StatusDot(level: list.map(\.level).max() ?? .off)
                    Text(k)
                    Spacer()
                    Text("\(list.filter(\.isRunning).count)/\(list.count)").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
        }
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Alerts").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(monitor.alerts.filter { $0.severity >= .warning }.prefix(3)) { a in
                Label(a.title, systemImage: a.severity.symbol).foregroundStyle(a.severity.color).font(.callout).lineLimit(1)
            }
        }
    }
}
