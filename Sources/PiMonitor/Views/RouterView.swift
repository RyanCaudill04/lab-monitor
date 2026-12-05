import SwiftUI
import Charts

/// Direction C's router-first screen, in direction A's window.
struct RouterView: View {
    @Environment(Monitor.self) private var monitor
    @State private var flowFilter = ""

    var body: some View {
        if let s = monitor.snapshot, let r = s.router {
            Page(title: "Router", subtitle: "\(r.wanIf) to \(r.lanIf), network \(r.lanNet)") {
                chips(s, r)
                Card("Network") { NetworkMap(snapshot: s) }
                HStack(alignment: .top, spacing: 14) {
                    throughput(r).frame(maxWidth: .infinity)
                    wanHealth(s, r).frame(width: 340)
                }
                HStack(alignment: .top, spacing: 14) {
                    leases(r).frame(width: 340)
                    flows(r)
                }
                HStack(alignment: .top, spacing: 14) {
                    dns(r)
                    VStack(spacing: 14) {
                        firewall(r)
                        dhcpEvents(r)
                    }
                    .frame(width: 400)
                }
            }
        } else {
            ContentUnavailableView("No router container", systemImage: "wifi.router",
                                   description: Text("Pi Monitor looks for a container named ps5-router."))
        }
    }

    // MARK: status chips
    private func chips(_ s: Snapshot, _ r: Router) -> some View {
        let lan = s.interface(r.lanIf)
        let ctr = s.container(r.container)
        let natOK = r.rules.count >= 3 && r.ipForward
        return HStack(spacing: 8) {
            Pill(text: s.wan.internet.lossPct < 50 ? "Internet reachable" : "Internet down", level: s.wan.internet.lossPct < 50 ? .ok : .bad)
            Pill(text: lan?.carrier == true ? "Cable connected" : "No cable", level: lan?.carrier == true ? .ok : .warn)
            Pill(text: natOK ? "NAT on" : "NAT broken", level: natOK ? .ok : .bad)
            Pill(text: r.dnsmasqRunning ? "DHCP and DNS running" : "DHCP stopped", level: r.dnsmasqRunning ? .ok : .bad)
            Pill(text: "Container \(ctr?.health ?? ctr?.state ?? "missing")", level: ctr?.level ?? .bad)
        }
    }

    // MARK: throughput
    private func throughput(_ r: Router) -> some View {
        let down = monitor.history[Metric.lanDown], up = monitor.history[Metric.lanUp]
        let scale = RateScale(peakBytesPerSec: (down + up).map(\.value).max() ?? 0)
        let lan = monitor.snapshot?.interface(r.lanIf)
        return Card("LAN throughput", subtitle: scale.unit) {
            if down.count < 2 {
                Text("Collecting. Rates need two readings.").foregroundStyle(.secondary).frame(height: 190)
            } else {
                Chart {
                    ForEach(down) {
                        LineMark(x: .value("Time", $0.date), y: .value("Rate", scale.value($0.value)), series: .value("Direction", "Download"))
                            .foregroundStyle(by: .value("Direction", "Download"))
                            .benchLine()
                    }
                    ForEach(up) {
                        LineMark(x: .value("Time", $0.date), y: .value("Rate", scale.value($0.value)), series: .value("Direction", "Upload"))
                            .foregroundStyle(by: .value("Direction", "Upload"))
                            .benchLine()
                    }
                }
                .chartForegroundStyleScale(["Download": Theme.series1, "Upload": Theme.series2])
                .chartLegend(position: .top, alignment: .leading)
                .benchTimeAxes { String(format: $0 < 10 ? "%.1f" : "%.0f", $0) }
                .frame(height: 190)
            }
            HStack(spacing: 20) {
                Stat(label: "Download now", value: Fmt.rate(down.last?.value))
                Stat(label: "Upload now", value: Fmt.rate(up.last?.value))
                Stat(label: "Downloaded in total", value: Fmt.bytes(lan?.txBytes))
            }
        }
    }

    // MARK: WAN health
    private func wanHealth(_ s: Snapshot, _ r: Router) -> some View {
        Card("Uplink", subtitle: s.wifi?.ssid) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Internet ping", value: Fmt.ms(s.wan.internet.avgMs),
                         detail: "\(Fmt.ms(s.wan.internet.minMs)) to \(Fmt.ms(s.wan.internet.maxMs))")
                    Stat(label: "Home router ping", value: Fmt.ms(s.wan.gateway?.avgMs))
                }
                GridRow {
                    Stat(label: "Packet loss", value: "\(Int(s.wan.internet.lossPct))%")
                    Stat(label: "Wi‑Fi signal", value: s.wifi?.signal.map { "\($0)%" } ?? "—",
                         detail: s.wifi.map { "Channel \($0.channel ?? 0)" })
                }
                GridRow {
                    Stat(label: "Tracked connections", value: Fmt.int(r.conntrackCount))
                    Stat(label: "Uplink now", value: Fmt.rate((monitor.history.last(Metric.wanDown) ?? 0) + (monitor.history.last(Metric.wanUp) ?? 0)))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Sparkline(samples: monitor.history[Metric.wanPing]).frame(height: 34)
                Text("Ping to \(s.wan.internet.target) over the last hour").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: leases
    private func leases(_ r: Router) -> some View {
        Card("Devices", subtitle: "\(r.leases.count) on the LAN") {
            if r.leases.isEmpty {
                Text("Plug a device into \(r.lanIf) and it will appear here.").foregroundStyle(.secondary)
            }
            ForEach(r.leases) { l in
                HStack(spacing: 12) {
                    Image(systemName: l.displayName.contains("PS5") ? "gamecontroller.fill" : "desktopcomputer")
                        .font(.title3).foregroundStyle(Theme.accent)
                        .frame(width: 36, height: 36)
                        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(l.displayName).font(.body.weight(.semibold))
                            StatusDot(level: l.isReachable ? .ok : .off, size: 7)
                            Text(l.isReachable ? "Online" : "Idle").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(l.ip).font(Theme.mono).foregroundStyle(.secondary).textSelection(.enabled)
                        Text(l.mac).font(Theme.mono).foregroundStyle(.tertiary).textSelection(.enabled)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Lease renews").font(.caption).foregroundStyle(.secondary)
                        Text(Fmt.until(l.expiry)).font(.caption.weight(.medium))
                    }
                }
            }
        }
    }

    // MARK: flows
    private func flows(_ r: Router) -> some View {
        let list = r.flows.filter {
            flowFilter.isEmpty || $0.destination.contains(flowFilter) || $0.service.localizedCaseInsensitiveContains(flowFilter)
        }
        return Card("Connections", subtitle: "\(r.flows.count) from the LAN",
                    trailing: AnyView(TextField("Filter", text: $flowFilter).textFieldStyle(.roundedBorder).frame(width: 150))) {
            Table(list) {
                TableColumn("Destination") { Text($0.destination).font(Theme.mono).textSelection(.enabled) }
                TableColumn("Service") { Text($0.service) }.width(110)
                TableColumn("State") { f in
                    HStack(spacing: 5) {
                        StatusDot(level: f.state == "ESTABLISHED" ? .ok : .off, size: 6)
                        Text(f.state.map { $0.replacingOccurrences(of: "_", with: " ").capitalized } ?? f.proto.uppercased())
                    }
                }.width(120)
                TableColumn("Device") { Text($0.src ?? "—").font(Theme.mono).foregroundStyle(.secondary) }.width(120)
            }
            .alternatingRowBackgrounds(.disabled)
            .frame(height: CGFloat(min(max(list.count, 1), 8)) * 26 + 34)
        }
    }

    // MARK: DNS
    private func dns(_ r: Router) -> some View {
        let top = Dictionary(grouping: r.dnsQueries, by: \.name)
            .map { DomainCount(name: $0.key, count: $0.value.count) }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
            .prefix(8)
        return Card("DNS lookups", subtitle: "last 30 minutes, \(r.dnsQueries.count) total") {
            if r.dnsQueries.isEmpty {
                Text("Lookups show up here as soon as a LAN device goes online.").foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Most looked up").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Chart(Array(top)) { d in
                            BarMark(x: .value("Lookups", d.count), y: .value("Domain", d.name), height: .fixed(12))
                                .foregroundStyle(Theme.series1)
                                .cornerRadius(3)
                                .annotation(position: .trailing, spacing: 4) {
                                    Text("\(d.count)").font(.caption2).foregroundStyle(.secondary)
                                }
                        }
                        .chartXAxis(.hidden)
                        .chartYAxis { AxisMarks { AxisValueLabel().font(.caption2.monospaced()) } }
                        .frame(height: CGFloat(max(top.count, 1)) * 24 + 8)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Recent").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(r.dnsQueries.suffix(10).reversed()) { q in
                            HStack(spacing: 8) {
                                Text(q.date.map { Fmt.clock.string(from: $0) } ?? "").foregroundStyle(.secondary).monospacedDigit()
                                Text(q.name).font(Theme.mono).lineLimit(1).truncationMode(.middle)
                            }
                            .font(.caption)
                        }
                    }
                    .frame(width: 300)
                }
            }
        }
    }

    // MARK: firewall + DHCP log
    private func firewall(_ r: Router) -> some View {
        Card("Firewall rules", subtitle: r.ipForward ? "Forwarding on" : "Forwarding off") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(r.rules, id: \.self) {
                    Text($0).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
                }
            }
        }
    }

    private func dhcpEvents(_ r: Router) -> some View {
        Card("DHCP activity", subtitle: "last 30 minutes") {
            if r.dhcpEvents.isEmpty {
                Text("No devices joined or renewed recently.").foregroundStyle(.secondary).font(.callout)
            }
            ForEach(r.dhcpEvents.suffix(6).reversed()) { e in
                HStack(spacing: 8) {
                    Text(e.date.map { Fmt.clock.string(from: $0) } ?? "").foregroundStyle(.secondary).monospacedDigit()
                    Text(e.event == "DHCPACK" ? "Address given" : e.event.replacingOccurrences(of: "DHCP", with: "").capitalized)
                    Spacer()
                    Text(e.mac.flatMap { Vendor.guess(mac: $0) } ?? e.ip).foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
    }
}

struct DomainCount: Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

extension ChartContent {
    /// 2 pt lines with round joins, the house style for every line chart.
    func benchLine() -> some ChartContent {
        self.lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)
    }
}
