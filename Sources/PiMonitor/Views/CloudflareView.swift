import SwiftUI
import Charts

struct CloudflareView: View {
    @Environment(Monitor.self) private var monitor
    @State private var checking = false

    var body: some View {
        if let s = monitor.snapshot {
            Page(title: "Cloudflare", subtitle: "\(s.tunnels.filter(\.isConnected).count) of \(s.tunnels.filter(\.isRunning).count) running tunnels connected") {
                let problems = monitor.alerts(in: .cloudflare) + monitor.alerts(in: .security)
                if !problems.isEmpty {
                    Card("Issues") {
                        ForEach(problems) { AlertRow(alert: $0) }
                    }
                }
                trafficChart(s)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 420), spacing: 14)], spacing: 14) {
                    ForEach(s.tunnels) { TunnelCard(tunnel: $0) }
                }
                publicEndpoints
            }
        }
    }

    private func trafficChart(_ s: Snapshot) -> some View {
        let live = s.tunnels.filter { $0.isConnected }
        return Card("Requests through tunnels", subtitle: "per minute, from cloudflared's own counters") {
            if live.allSatisfy({ monitor.history[Metric.tunnelReq($0.name)].count < 2 }) {
                Text("Collecting… rates need two polls.").foregroundStyle(.secondary).frame(height: 160)
            } else {
                Chart {
                    ForEach(live) { t in
                        ForEach(monitor.history[Metric.tunnelReq(t.name)]) {
                            LineMark(x: .value("Time", $0.date), y: .value("req/min", $0.value), series: .value("Tunnel", t.name))
                                .foregroundStyle(by: .value("Tunnel", t.name))
                        }
                    }
                }
                .chartYAxisLabel("req/min")
                .frame(height: 180)
            }
        }
    }

    private var publicEndpoints: some View {
        Card("Public endpoints", subtitle: "checked from this Mac through Cloudflare, every minute",
             trailing: AnyView(Button {
                 checking = true
                 Task { await monitor.runPublicChecks(force: true); checking = false }
             } label: { Label("Check now", systemImage: "arrow.clockwise") }.controlSize(.small).disabled(checking))) {
            if monitor.publicChecks.isEmpty {
                Text("Not checked yet. Add URLs in Settings.").foregroundStyle(.secondary)
            }
            ForEach(monitor.publicChecks) { p in
                HStack(spacing: 10) {
                    StatusDot(level: p.isUp ? .ok : .bad)
                    Text(p.url).font(.body.monospaced()).textSelection(.enabled)
                    Spacer()
                    if let ray = p.cfRay {
                        Text("edge \(ray.split(separator: "-").last.map(String.init) ?? "")")
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Text(p.status.map { "HTTP \($0)" } ?? (p.error ?? "error")).font(.caption.monospaced())
                    Text(Fmt.ms(p.latencyMs)).font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                }
            }
        }
    }
}

struct TunnelCard: View {
    @Environment(Monitor.self) private var monitor
    var tunnel: Tunnel
    @State private var showIssues = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let m = tunnel.metrics, tunnel.isRunning {
                    connections(m)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Stat(label: "Requests now", value: String(format: "%.0f/min", monitor.history.last(Metric.tunnelReq(tunnel.name)) ?? 0))
                            Stat(label: "Total since start", value: Fmt.int(m.totalRequests))
                            Stat(label: "Errors", value: Fmt.int(m.requestErrors))
                        }
                        GridRow {
                            Stat(label: "In flight", value: Fmt.int(m.concurrentRequests))
                            Stat(label: "Reconnects (24 h)", value: "\(tunnel.registeredLastDay)",
                                 detail: tunnel.terminatedLastDay > 0 ? "\(tunnel.terminatedLastDay) drops" : nil)
                            Stat(label: "Up since", value: tunnel.startedAt.map { Fmt.ago(Date(timeIntervalSince1970: $0)) } ?? "—")
                        }
                    }
                    codes(m)
                } else if !tunnel.isRunning {
                    Text("Not running (\(tunnel.state)).").foregroundStyle(.secondary)
                }
                if tunnel.tokenInArgs {
                    Label("Tunnel token is visible in this container's command line.", systemImage: "key.fill")
                        .font(.callout).foregroundStyle(.red)
                    FixCommand(command: "docker rm \(tunnel.name)")
                }
                if tunnel.kind == "systemd" && tunnel.authFailing {
                    Label("Cloudflare rejects this service's token. It's a leftover install outside Docker that retries forever.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                    FixCommand(command: "sudo systemctl disable --now cloudflared")
                }
                if !tunnel.recentIssues.isEmpty {
                    DisclosureGroup("Recent warnings (\(tunnel.recentIssues.count))", isExpanded: $showIssues) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(tunnel.recentIssues.reversed().enumerated()), id: \.offset) {
                                Text($0.element).font(.caption2.monospaced()).textSelection(.enabled)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(.callout)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            StatusDot(level: tunnel.level, size: 10)
            Text(tunnel.name).font(.headline)
            Badge(text: tunnel.kind == "systemd" ? "systemd service" : tunnel.kind)
            if let p = tunnel.project { Badge(text: p, color: .accentColor) }
            Spacer()
            if let v = tunnel.metrics?.version {
                Text(v).font(.caption.monospaced())
                if tunnel.isOutdated, let latest = tunnel.latestVersion {
                    Badge(text: "→ \(latest)", color: .orange).help("A newer cloudflared is available")
                }
            }
        }
    }

    private func connections(_ m: TunnelMetrics) -> some View {
        let ready = m.readyConnections ?? 0
        return HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(i < ready ? Color.green : Color.secondary.opacity(0.25))
                    .frame(width: 22, height: 8)
            }
            Text("\(ready)/4 edge connections").font(.caption).foregroundStyle(.secondary)
            Spacer()
            ForEach(Array(Set(m.locations)).sorted(), id: \.self) { Badge(text: $0.uppercased()) }
        }
    }

    private func codes(_ m: TunnelMetrics) -> some View {
        let classes = m.codeClasses
        let total = max(classes.map(\.count).reduce(0, +), 1)
        let colors: [String: Color] = ["2xx": .green, "3xx": .blue, "4xx": .orange, "5xx": .red]
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(classes) { c in
                        if c.count > 0 {
                            Rectangle().fill(colors[c.label] ?? .gray)
                                .frame(width: max(2, geo.size.width * CGFloat(c.count) / CGFloat(total)))
                        }
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            HStack(spacing: 12) {
                ForEach(classes) { c in
                    HStack(spacing: 4) {
                        Circle().fill(colors[c.label] ?? .gray).frame(width: 6, height: 6)
                        Text("\(c.label) \(c.count.formatted())").font(.caption2.monospaced())
                    }
                }
            }
        }
    }
}
