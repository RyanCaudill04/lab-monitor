import SwiftUI
import Charts

/// Direction C's router-first screen, in direction A's window.
struct RouterView: View {
    @Environment(Monitor.self) private var monitor
    @State private var flowFilter = ""

    var body: some View {
        if let s = monitor.snapshot, let r = s.router {
            Page(title: "Router", subtitle: "\(r.container) · \(r.wanIf) → \(r.lanIf) · \(r.lanNet)") {
                chips(s, r)
                Card("Path", subtitle: "LAN device → Pi (NAT) → home Wi‑Fi → Internet") {
                    PathStrip(snapshot: s, compact: false)
                }
                HStack(alignment: .top, spacing: 14) {
                    throughput(r).frame(maxWidth: .infinity)
                    wanHealth(s, r).frame(width: 360)
                }
                HStack(alignment: .top, spacing: 14) {
                    leases(r).frame(width: 360)
                    flows(r)
                }
                HStack(alignment: .top, spacing: 14) {
                    dns(r)
                    VStack(spacing: 14) {
                        firewall(r)
                        dhcpEvents(r)
                    }
                    .frame(width: 420)
                }
            }
        } else {
            ContentUnavailableView("No router container", systemImage: "wifi.router",
                                   description: Text("Pi Monitor looks for a container named ps5-router."))
        }
    }

    // MARK: chips
    private func chips(_ s: Snapshot, _ r: Router) -> some View {
        let lan = s.interface(r.lanIf)
        let ctr = s.container(r.container)
        return HStack(spacing: 8) {
            Pill(text: "WAN \(r.wanIf) \(s.wan.internet.lossPct < 50 ? "up" : "down")", level: s.wan.internet.lossPct < 50 ? .ok : .bad)
            Pill(text: "LAN \(r.lanIf) \(lan?.carrier == true ? speedText(lan?.speedMbps) : "no cable")", level: lan?.carrier == true ? .ok : .warn)
            Pill(text: "NAT \(r.rules.count >= 3 && r.ipForward ? "on" : "broken")", level: r.rules.count >= 3 && r.ipForward ? .ok : .bad)
            Pill(text: "DHCP \(r.dnsmasqRunning ? "\(r.leases.count) lease\(r.leases.count == 1 ? "" : "s")" : "stopped")", level: r.dnsmasqRunning ? .ok : .bad)
            Pill(text: "container \(ctr?.health ?? ctr?.state ?? "?")", level: ctr?.level ?? .off)
        }
    }

    private func speedText(_ mbps: Int?) -> String {
        guard let mbps else { return "up" }
        return mbps >= 1000 ? "\(mbps / 1000) Gb/s" : "\(mbps) Mb/s"
    }

    // MARK: throughput
    private func throughput(_ r: Router) -> some View {
        let down = monitor.history[Metric.lanDown], up = monitor.history[Metric.lanUp]
        let lan = monitor.snapshot?.interface(r.lanIf)
        return Card("LAN throughput", subtitle: r.lanIf,
                    trailing: AnyView(Text("total ↓ \(Fmt.bytes(lan?.txBytes)) · ↑ \(Fmt.bytes(lan?.rxBytes))").font(.caption.monospaced()).foregroundStyle(.secondary))) {
            if down.count < 2 {
                Text("Collecting… rates need two polls.").foregroundStyle(.secondary).frame(height: 200)
            } else {
                Chart {
                    ForEach(down) { LineMark(x: .value("Time", $0.date), y: .value("Rate", $0.value * 8 / 1e6), series: .value("Dir", "Download")).foregroundStyle(by: .value("Dir", "Download")) }
                    ForEach(up) { LineMark(x: .value("Time", $0.date), y: .value("Rate", $0.value * 8 / 1e6), series: .value("Dir", "Upload")).foregroundStyle(by: .value("Dir", "Upload")) }
                }
                .chartForegroundStyleScale(["Download": Color.accentColor, "Upload": Color.orange])
                .chartYAxisLabel("Mb/s")
                .frame(height: 200)
                HStack(spacing: 20) {
                    Stat(label: "Download now", value: Fmt.rate(down.last?.value))
                    Stat(label: "Upload now", value: Fmt.rate(up.last?.value))
                    Stat(label: "Peak (1 h)", value: Fmt.rate(down.map(\.value).max()))
                }
            }
        }
    }

    // MARK: WAN health
    private func wanHealth(_ s: Snapshot, _ r: Router) -> some View {
        Card("WAN health", subtitle: "\(r.wanIf) · \(s.wifi?.ssid ?? "")") {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Internet (\(s.wan.internet.target))", value: Fmt.ms(s.wan.internet.avgMs),
                         detail: "\(Fmt.ms(s.wan.internet.minMs))–\(Fmt.ms(s.wan.internet.maxMs))")
                    Stat(label: "Home router", value: Fmt.ms(s.wan.gateway?.avgMs), detail: s.wan.gatewayIp)
                }
                GridRow {
                    Stat(label: "Packet loss", value: "\(Int(s.wan.internet.lossPct))%")
                    Stat(label: "Wi‑Fi signal", value: s.wifi?.signal.map { "\($0)%" } ?? "—",
                         detail: s.wifi.map { "ch \($0.channel ?? 0) · \($0.rate)" })
                }
                GridRow {
                    Stat(label: "NAT table", value: Fmt.int(r.conntrackCount), detail: "of \(Fmt.int(r.conntrackMax))")
                    Stat(label: "Uplink now", value: "↓ \(Fmt.rate(monitor.history.last(Metric.wanDown)))",
                         detail: "↑ \(Fmt.rate(monitor.history.last(Metric.wanUp)))")
                }
            }
            Sparkline(samples: monitor.history[Metric.wanPing], tint: .accentColor).frame(height: 36)
            Text("Ping to \(s.wan.internet.target), last hour").font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: leases
    private func leases(_ r: Router) -> some View {
        Card("DHCP leases", subtitle: "\(r.leases.count) of 101") {
            if r.leases.isEmpty {
                Text("No devices yet. Plug something into \(r.lanIf).").foregroundStyle(.secondary)
            }
            ForEach(r.leases) { l in
                HStack(spacing: 10) {
                    Image(systemName: l.displayName.contains("PS5") ? "gamecontroller.fill" : "desktopcomputer")
                        .foregroundStyle(Color.accentColor).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(l.displayName).font(.body.weight(.semibold))
                            Badge(text: l.isReachable ? "online" : (l.reachability ?? "unknown").lowercased(),
                                  color: l.isReachable ? .green : .secondary)
                        }
                        Text("\(l.ip) · \(l.mac)").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    Text(Fmt.until(l.expiry)).font(.caption).foregroundStyle(.secondary)
                }
                .padding(8)
                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: flows
    private func flows(_ r: Router) -> some View {
        let list = r.flows.filter {
            flowFilter.isEmpty || $0.destination.contains(flowFilter) || $0.service.localizedCaseInsensitiveContains(flowFilter)
        }
        return Card("NAT flows", subtitle: "\(r.flows.count) from LAN · \(Fmt.int(r.conntrackCount)) tracked total",
                    trailing: AnyView(TextField("Filter", text: $flowFilter).textFieldStyle(.roundedBorder).frame(width: 140))) {
            Table(list) {
                TableColumn("Proto") { Text($0.proto).font(.caption.monospaced()) }.width(50)
                TableColumn("Device") { Text($0.src ?? "—").font(.caption.monospaced()) }.width(110)
                TableColumn("Destination") { Text($0.destination).font(.caption.monospaced()).textSelection(.enabled) }
                TableColumn("Service") { Text($0.service).font(.caption) }.width(100)
                TableColumn("State") { f in
                    Text(f.state ?? (f.assured ? "assured" : "—"))
                        .font(.caption.monospaced())
                        .foregroundStyle(f.state == "ESTABLISHED" ? .green : .secondary)
                }.width(100)
                TableColumn("Via") { Text($0.natIp ?? "—").font(.caption.monospaced()).foregroundStyle(.secondary) }.width(110)
            }
            .frame(minHeight: 220)
        }
    }

    // MARK: DNS
    private func dns(_ r: Router) -> some View {
        let top = Dictionary(grouping: r.dnsQueries, by: \.name)
            .map { DomainCount(name: $0.key, count: $0.value.count) }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
            .prefix(10)
        return Card("DNS", subtitle: "dnsmasq · last 30 min · \(r.dnsQueries.count) lookups") {
            if r.dnsQueries.isEmpty {
                Text("No lookups yet. They appear here once a LAN device uses the internet.").foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Top domains").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Chart(Array(top)) {
                            BarMark(x: .value("Lookups", $0.count), y: .value("Domain", $0.name))
                                .foregroundStyle(Color.accentColor.gradient)
                        }
                        .chartYAxis { AxisMarks { AxisValueLabel().font(.caption2.monospaced()) } }
                        .frame(height: CGFloat(max(top.count, 1)) * 22 + 20)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Recent").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(r.dnsQueries.suffix(12).reversed()) { q in
                            HStack(spacing: 6) {
                                Text(q.date.map { Fmt.time.string(from: $0) } ?? "").foregroundStyle(.secondary)
                                Text(q.type).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                                Text(q.name).lineLimit(1).truncationMode(.middle)
                            }
                            .font(.caption.monospaced())
                        }
                    }
                    .frame(width: 330)
                }
            }
        }
    }

    // MARK: firewall + DHCP log
    private func firewall(_ r: Router) -> some View {
        Card("Firewall rules", subtitle: r.ipForward ? "forwarding on" : "forwarding OFF") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(r.rules, id: \.self) {
                    Text($0).font(.caption2.monospaced()).textSelection(.enabled).lineLimit(2)
                }
            }
        }
    }

    private func dhcpEvents(_ r: Router) -> some View {
        Card("DHCP log", subtitle: "last 30 min") {
            if r.dhcpEvents.isEmpty {
                Text("No DHCP activity.").foregroundStyle(.secondary)
            }
            ForEach(r.dhcpEvents.suffix(8).reversed()) { e in
                HStack {
                    Text(e.date.map { Fmt.time.string(from: $0) } ?? "").foregroundStyle(.secondary)
                    Text(e.event)
                    Text(e.ip)
                    Spacer()
                    Text(e.mac.flatMap { Vendor.guess(mac: $0) } ?? e.mac ?? "").foregroundStyle(.secondary)
                }
                .font(.caption.monospaced())
            }
        }
    }
}

struct DomainCount: Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

/// LAN device → Pi → home router → Internet, with live link labels.
struct PathStrip: View {
    var snapshot: Snapshot
    var compact: Bool

    var body: some View {
        let r = snapshot.router
        let lease = r?.leases.first
        let lan = r.flatMap { snapshot.interface($0.lanIf) }
        let wanAddr = r.flatMap { snapshot.interface($0.wanIf)?.addrs.first } ?? ""
        HStack(spacing: 0) {
            node(lease?.displayName ?? "LAN", symbol: "gamecontroller", sub: lease?.ip ?? "no lease",
                 level: lease?.isReachable == true ? .ok : .warn)
            link(top: lan?.speedMbps.map { $0 >= 1000 ? "\($0 / 1000) Gb/s" : "\($0) Mb/s" } ?? "—", bottom: r?.lanIf ?? "", ok: lan?.carrier ?? false)
            node("Pi", symbol: "cpu", sub: compact ? "NAT" : "\(r?.lanIP ?? "")\n\(wanAddr)", level: .ok, highlight: true)
            link(top: snapshot.wifi.map { "\($0.signal ?? 0)%" } ?? "Wi‑Fi", bottom: r?.wanIf ?? "", ok: true)
            node("Home router", symbol: "wifi.router", sub: snapshot.wan.gatewayIp ?? "", level: .ok)
            link(top: Fmt.ms(snapshot.wan.internet.avgMs), bottom: "ping", ok: snapshot.wan.internet.lossPct < 50)
            node("Internet", symbol: "globe", sub: compact ? "" : snapshot.wan.internet.target,
                 level: snapshot.wan.internet.lossPct < 50 ? .ok : .bad)
        }
    }

    private func node(_ title: String, symbol: String, sub: String, level: Level, highlight: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(compact ? .body : .title2)
                .frame(width: compact ? 36 : 48, height: compact ? 36 : 48)
                .foregroundStyle(highlight ? .white : Color.accentColor)
                .background(highlight ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.accentColor.opacity(0.1)),
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topTrailing) { StatusDot(level: level, size: 8).offset(x: 3, y: -3) }
            Text(title).font(.caption.weight(.semibold)).lineLimit(1)
            if !sub.isEmpty {
                Text(sub).font(.caption2.monospaced()).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(minWidth: compact ? 60 : 110)
    }

    private func link(top: String, bottom: String, ok: Bool) -> some View {
        VStack(spacing: 3) {
            if !compact { Text(top).font(.caption2.monospaced()) }
            Rectangle()
                .fill(ok ? Color.green : Color.orange)
                .frame(height: 2)
                .overlay { if !ok { Rectangle().stroke(style: StrokeStyle(lineWidth: 2, dash: [4])) } }
            if !compact { Text(bottom).font(.caption2.monospaced()).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, compact ? 24 : 30)
    }
}
