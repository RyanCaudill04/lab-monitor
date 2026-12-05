import SwiftUI

struct OverviewView: View {
    @Environment(Monitor.self) private var monitor
    var go: (NavSection) -> Void

    var body: some View {
        if let s = monitor.snapshot {
            Page(title: "Overview", subtitle: "\(s.host.hostname) · updated \(Fmt.ago(monitor.lastUpdated))") {
                metricRow(s)
                if !monitor.alerts.isEmpty { alertsCard }
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        containersCard(s)
                        servicesCard(s)
                    }
                    VStack(spacing: 14) {
                        routerCard(s)
                        cloudflareCard(s)
                    }
                }
            }
        }
    }

    private func metricRow(_ s: Snapshot) -> some View {
        let h = s.host
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], spacing: 14) {
            MetricCard(label: "CPU", value: Fmt.pct(monitor.cpuPercent, digits: 1), unit: "of \(h.cpuCount) cores",
                       caption: String(format: "load %.2f · %d MHz", h.load.first ?? 0, h.cpuMhz),
                       samples: monitor.history[Metric.cpu])
            MetricCard(label: "Temperature", value: String(format: "%.1f", h.tempC), unit: "°C",
                       caption: throttleCaption(h), tint: h.tempC > 70 ? .orange : .green,
                       samples: monitor.history[Metric.temp])
            MetricCard(label: "Memory", value: Fmt.bytes(h.memUsed), unit: "of \(Fmt.bytes(h.memTotal))",
                       fraction: h.memUsedFraction, caption: "\(Fmt.bytes(h.memAvailable)) available",
                       samples: monitor.history[Metric.mem])
            MetricCard(label: "NVMe disk", value: Fmt.bytes(h.diskUsed), unit: "of \(Fmt.bytes(h.diskTotal))",
                       fraction: h.diskUsedFraction, caption: "\(Fmt.bytes(h.diskFree)) free",
                       tint: h.diskUsedFraction > 0.9 ? .red : .accentColor)
        }
    }

    private func throttleCaption(_ h: PiHost) -> String {
        guard let t = h.throttled else { return "throttle state unknown" }
        if t == 0 { return "Not throttled" + (h.fanRpm.map { $0 > 0 ? " · fan \($0) rpm" : " · fan idle" } ?? "") }
        return ThrottleFlags.isActive(t) ? "Throttling now (\(Fmt.hex(t)))" : "Throttled earlier (\(Fmt.hex(t)))"
    }

    private var alertsCard: some View {
        Card("Needs attention", subtitle: "\(monitor.alerts.count) active",
             trailing: AnyView(Button("All alerts") { go(.alerts) }.buttonStyle(.link))) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(monitor.alerts.prefix(4)) { AlertRow(alert: $0) }
            }
        }
    }

    private func containersCard(_ s: Snapshot) -> some View {
        let groups = Dictionary(grouping: s.containers) { $0.projectName ?? "Standalone" }
        let running = s.containers.filter(\.isRunning).count
        return Card("Containers", subtitle: "\(running) running · \(s.containers.count - running) stopped",
                    trailing: AnyView(Button("Open") { go(.containers) }.buttonStyle(.link))) {
            VStack(spacing: 0) {
                ForEach(groups.keys.sorted(), id: \.self) { key in
                    let list = groups[key]!
                    let worst = list.map(\.level).max() ?? .off
                    HStack(spacing: 10) {
                        StatusDot(level: worst)
                        Text(key).font(.body.weight(.medium))
                        Text(list.map(\.name).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text("\(list.filter(\.isRunning).count)/\(list.count)").font(.callout.monospaced())
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    private func routerCard(_ s: Snapshot) -> some View {
        Card("Router", subtitle: s.router.map { "\($0.wanIf) → \($0.lanIf) · NAT" },
             trailing: AnyView(Button("Open") { go(.router) }.buttonStyle(.link))) {
            if let r = s.router {
                VStack(alignment: .leading, spacing: 12) {
                    PathStrip(snapshot: s, compact: true)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Stat(label: "Internet ping", value: Fmt.ms(s.wan.internet.avgMs), detail: "\(Int(s.wan.internet.lossPct))% loss")
                            Stat(label: "PS5 now", value: "↓ \(Fmt.rate(monitor.history.last(Metric.lanDown)))", detail: "↑ \(Fmt.rate(monitor.history.last(Metric.lanUp)))")
                        }
                        GridRow {
                            Stat(label: "NAT connections", value: Fmt.int(r.conntrackCount), detail: "\(r.flows.count) from LAN")
                            Stat(label: "DHCP leases", value: "\(r.leases.count)", detail: r.leases.map(\.displayName).joined(separator: ", "))
                        }
                    }
                }
            } else {
                Text("Router container not found").foregroundStyle(.secondary)
            }
        }
    }

    private func cloudflareCard(_ s: Snapshot) -> some View {
        Card("Cloudflare", subtitle: "\(s.tunnels.filter(\.isConnected).count) tunnels connected",
             trailing: AnyView(Button("Open") { go(.cloudflare) }.buttonStyle(.link))) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(s.tunnels) { t in
                    HStack(spacing: 10) {
                        StatusDot(level: t.level)
                        Text(t.name).font(.body.weight(.medium))
                        if let p = t.project { Badge(text: p) }
                        Spacer()
                        if t.isRunning {
                            Text("\(t.metrics?.readyConnections ?? 0)/4 links").font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(String(format: "%.0f req/min", monitor.history.last(Metric.tunnelReq(t.name)) ?? 0))
                                .font(.caption.monospaced())
                        } else {
                            Text(t.state).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !monitor.publicChecks.isEmpty {
                    Divider()
                    HStack(spacing: 8) {
                        ForEach(monitor.publicChecks) { p in
                            Pill(text: URL(string: p.url)?.host ?? p.url, level: p.isUp ? .ok : .bad)
                        }
                    }
                }
            }
        }
    }

    private func servicesCard(_ s: Snapshot) -> some View {
        Card("Services", trailing: AnyView(Button("Open") { go(.services) }.buttonStyle(.link))) {
            VStack(alignment: .leading, spacing: 8) {
                if let mc = s.minecraft {
                    HStack(spacing: 10) {
                        StatusDot(level: mc.online ? .ok : .bad)
                        Text("Minecraft").font(.body.weight(.medium))
                        Badge(text: mc.serverState ?? "?", color: mc.serverState == "awake" ? .green : .secondary)
                        Spacer()
                        Text("\(mc.playersOnline ?? 0)/\(mc.playersMax ?? 0) players").font(.caption.monospaced())
                    }
                }
                ForEach(s.httpChecks) { c in
                    HStack(spacing: 10) {
                        StatusDot(level: c.ok ? .ok : .bad)
                        Text(c.name)
                        Spacer()
                        Text("\(c.status.map(String.init) ?? "—") · \(Fmt.ms(c.latencyMs))").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
