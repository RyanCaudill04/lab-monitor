import SwiftUI
import Charts

struct CloudflareView: View {
    @Environment(Monitor.self) private var monitor
    @State private var checking = false

    var body: some View {
        if let s = monitor.snapshot {
            let running = s.tunnels.filter(\.isRunning)
            Page(title: "Cloudflare", subtitle: "\(running.filter(\.isConnected).count) of \(running.count) tunnels connected") {
                HStack(alignment: .top, spacing: 14) {
                    publicEndpoints.frame(maxWidth: .infinity)
                    trafficChart(s).frame(maxWidth: .infinity)
                }
                let problems = monitor.problems.filter { [.cloudflare, .security].contains($0.category) }
                if !problems.isEmpty {
                    Card("Needs attention") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(problems) { AlertRow(alert: $0) }
                        }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 420), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                    // Running tunnels first; stopped leftovers last.
                    ForEach(s.tunnels.sorted { ($0.isConnected ? 0 : $0.isRunning ? 1 : 2) < ($1.isConnected ? 0 : $1.isRunning ? 1 : 2) }) {
                        TunnelCard(tunnel: $0)
                    }
                }
            }
        }
    }

    private func trafficChart(_ s: Snapshot) -> some View {
        let live = s.tunnels.filter { $0.isConnected }
        let series = live.map { ($0.name, monitor.history[Metric.tunnelReq($0.name)]) }
        let anyTraffic = series.contains { $0.1.contains { $0.value > 0 } }
        let colors = Dictionary(uniqueKeysWithValues: live.enumerated().map { ($0.element.name, Theme.series[$0.offset % Theme.series.count]) })
        return Card("Requests", subtitle: "per minute, counted by cloudflared") {
            if series.allSatisfy({ $0.1.count < 2 }) {
                Text("Collecting. Rates need two readings.").foregroundStyle(.secondary).frame(height: 150)
            } else if !anyTraffic {
                EmptyState("No requests in this window", symbol: "moon.zzz",
                           message: "Traffic through your tunnels will chart here as it arrives.")
                .frame(height: 150)
            } else {
                Chart {
                    ForEach(series, id: \.0) { name, samples in
                        ForEach(samples) {
                            LineMark(x: .value("Time", $0.date), y: .value("Requests", $0.value), series: .value("Tunnel", name))
                                .foregroundStyle(by: .value("Tunnel", name))
                                .benchLine()
                        }
                    }
                }
                .chartForegroundStyleScale(domain: Array(colors.keys).sorted(), range: Array(colors.keys).sorted().map { colors[$0]! })
                .chartLegend(position: .top, alignment: .leading)
                .benchTimeAxes { String(format: "%.0f", $0) }
                .frame(height: 150)
            }
        }
    }

    private var publicEndpoints: some View {
        Card("Your sites", subtitle: "checked from this Mac every minute",
             trailing: AnyView(HStack(spacing: 8) {
                 if checking { Spinner(size: 12) }
                 Button {
                     checking = true
                     Task { await monitor.runPublicChecks(force: true); checking = false }
                 } label: { Label("Check now", systemImage: "arrow.clockwise") }
                 .buttonStyle(.smallQuietAction).disabled(checking)
             })) {
            if monitor.publicChecks.isEmpty {
                Text("Add your public URLs in Settings to check them through Cloudflare.").foregroundStyle(.secondary)
            }
            VStack(spacing: 10) {
                ForEach(monitor.publicChecks) { p in
                    let stoppedApp = p.isUp ? nil : monitor.stoppedApp(servingSite: p.url)
                    HStack(spacing: 10) {
                        Image(systemName: p.isUp ? "checkmark.circle.fill" : stoppedApp != nil ? "pause.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(p.isUp ? Theme.good : stoppedApp != nil ? Color.secondary : Theme.critical)
                            .accessibilityLabel(p.isUp ? "Up" : stoppedApp != nil ? "Inactive" : "Down")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(string: p.url)?.host ?? p.url).font(.body.weight(.medium)).textSelection(.enabled)
                            Text(stoppedApp.map { "\($0) is inactive, so this is expected" } ?? siteDetail(p))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(Fmt.ms(p.latencyMs)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func siteDetail(_ p: PublicCheck) -> String {
        if let error = p.error { return error }
        var parts = ["HTTP \(p.status ?? 0)"]
        if let ray = p.cfRay, let colo = ray.split(separator: "-").last { parts.append("served from \(colo)") }
        return parts.joined(separator: ", ")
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
                            Stat(label: "Reconnects today", value: "\(tunnel.registeredLastDay)",
                                 detail: tunnel.terminatedLastDay > 0 ? "\(tunnel.terminatedLastDay) drops" : nil)
                            Stat(label: "Up since", value: tunnel.startedAt.map { Fmt.ago(Date(timeIntervalSince1970: $0)) } ?? "—")
                        }
                    }
                    codes(m)
                } else if !tunnel.isRunning {
                    Text("Stopped. It isn't connected to Cloudflare.").foregroundStyle(.secondary)
                }
                if tunnel.tokenInArgs {
                    Label("Tunnel token is visible in this container's command line.", systemImage: "key.fill")
                        .font(.callout).foregroundStyle(Theme.critical)
                    FixCommand(command: "docker rm \(tunnel.name)")
                }
                if tunnel.kind == "systemd" && tunnel.authFailing {
                    Label("Cloudflare rejects this service's token. It's a leftover install outside Docker that retries forever.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(Theme.warning)
                    FixCommand(command: "sudo systemctl disable --now cloudflared")
                }
                if !tunnel.recentIssues.isEmpty {
                    Disclosure("Recent warnings (\(tunnel.recentIssues.count))", isExpanded: $showIssues) {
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
            Text(tunnel.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).layoutPriority(1)
            Badge(text: tunnel.kind == "systemd" ? "Installed on the Pi" : "Container")
            if let p = tunnel.project { Badge(text: p, color: Theme.accent) }
            Spacer()
            if let v = tunnel.metrics?.version {
                Text(v).font(Theme.mono).foregroundStyle(.secondary).fixedSize()
                if tunnel.isOutdated, let latest = tunnel.latestVersion {
                    Badge(text: "Update to \(latest)", color: Theme.warning).help("A newer cloudflared is available")
                }
            }
        }
    }

    private func connections(_ m: TunnelMetrics) -> some View {
        let ready = m.readyConnections ?? 0
        return HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(i < ready ? Theme.good : Theme.grid)
                    .frame(width: 22, height: 8)
            }
            Text("\(ready) of 4 connected").font(.caption).foregroundStyle(.secondary).fixedSize()
            Spacer()
            ForEach(Array(Set(m.locations)).sorted(), id: \.self) { Badge(text: $0.uppercased()) }
        }
    }

    private func codes(_ m: TunnelMetrics) -> some View {
        let classes = m.codeClasses
        let total = max(classes.map(\.count).reduce(0, +), 1)
        let colors: [String: Color] = ["2xx": Theme.good, "3xx": Theme.axis, "4xx": Theme.warning, "5xx": Theme.critical]
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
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
                        Text("\(c.label) \(c.count.formatted())").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
