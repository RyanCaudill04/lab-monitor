import SwiftUI

/// The app's one bold element: your Pi's place on the network, live.
/// LAN device → Pi (router container) → home router → Internet.
/// Links animate only while traffic is actually flowing; Reduce Motion turns that off.
struct NetworkMap: View {
    @Environment(Monitor.self) private var monitor
    var snapshot: Snapshot

    var body: some View {
        let r = snapshot.router
        let lease = r?.leases.first
        let lan = r.flatMap { snapshot.interface($0.lanIf) }
        let wanAddr = r.flatMap { snapshot.interface($0.wanIf)?.addrs.first?.split(separator: "/").first.map(String.init) } ?? ""
        let lanRate = (monitor.history.last(Metric.lanDown) ?? 0) + (monitor.history.last(Metric.lanUp) ?? 0)
        let wanRate = (monitor.history.last(Metric.wanDown) ?? 0) + (monitor.history.last(Metric.wanUp) ?? 0)
        let internetUp = snapshot.wan.internet.lossPct < 50
        let tunnelsUp = snapshot.tunnels.filter(\.isConnected).count

        HStack(alignment: .top, spacing: 0) {
            MapNode(symbol: "gamecontroller.fill", title: lease?.displayName ?? "No device",
                    identifier: lease?.ip ?? "waiting for DHCP",
                    level: lease == nil ? .warn : (lease!.isReachable ? .ok : .warn))
            MapLink(top: lanRate > 0 ? Fmt.rate(lanRate) : "idle",
                    bottom: lan?.carrier == true ? "Ethernet, \(speed(lan?.speedMbps))" : "No cable",
                    state: lan?.carrier == true ? .flowing(lanRate) : .broken)
            MapNode(symbol: "cpu", title: "Pi", identifier: r?.lanIP ?? snapshot.host.hostname,
                    secondIdentifier: wanAddr, level: r?.dnsmasqRunning == false ? .bad : .ok, highlighted: true)
            MapLink(top: wanRate > 0 ? Fmt.rate(wanRate) : "idle",
                    bottom: snapshot.wifi.map { "Wi‑Fi, \($0.signal ?? 0)% signal" } ?? "Wi‑Fi",
                    state: .flowing(wanRate))
            MapNode(symbol: "wifi.router", title: "Home router", identifier: snapshot.wan.gatewayIp ?? "—", level: .ok)
            MapLink(top: Fmt.ms(snapshot.wan.internet.avgMs),
                    bottom: internetUp ? "\(Int(snapshot.wan.internet.lossPct))% loss" : "unreachable",
                    state: internetUp ? .flowing(wanRate) : .broken)
            MapNode(symbol: "globe", title: "Internet",
                    identifier: "\(tunnelsUp) tunnel\(tunnelsUp == 1 ? "" : "s") up",
                    level: internetUp ? .ok : .bad, identifierIsPlain: true)
        }
        .padding(.vertical, 4)
    }

    private func speed(_ mbps: Int?) -> String {
        guard let mbps else { return "up" }
        return mbps >= 1000 ? "\(mbps / 1000) Gb/s" : "\(mbps) Mb/s"
    }
}

private struct MapNode: View {
    var symbol: String
    var title: String
    var identifier: String
    var secondIdentifier: String = ""
    var level: Level
    var highlighted = false
    var identifierIsPlain = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(highlighted ? Color.white : Theme.accent)
                .frame(width: 52, height: 52)
                .background(highlighted ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.accentSoft),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if level > .ok {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 14)).foregroundStyle(.white, level.color)
                            .offset(x: 5, y: -5)
                            .accessibilityLabel(level.word)
                    }
                }
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            VStack(spacing: 1) {
                Text(identifier)
                    .font(identifierIsPlain ? .caption : Theme.mono)
                if !secondIdentifier.isEmpty { Text(secondIdentifier).font(Theme.mono) }
            }
            .foregroundStyle(.secondary)
            .fixedSize()
            .textSelection(.enabled)
        }
        .frame(minWidth: 96)
    }
}

private struct MapLink: View {
    enum LinkState { case flowing(Double), broken }
    var top: String
    var bottom: String
    var state: LinkState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            Text(top).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1)
            line.frame(height: 3)
            Text(bottom).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 6)
        .padding(.top, 8)       // centres the line on the node tiles
    }

    @ViewBuilder private var line: some View {
        switch state {
        case .broken:
            Capsule().fill(Theme.critical.opacity(0.7))
        case .flowing(let bytesPerSec):
            if bytesPerSec < 1 || reduceMotion {
                Capsule().fill(bytesPerSec < 1 ? Theme.axis : Theme.accent)
            } else {
                // Dash speed grows with traffic, on a log scale so 10 kb/s and 100 Mb/s both read.
                let speed = 8 + 6 * log10(max(bytesPerSec, 10))
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    let phase = -ctx.date.timeIntervalSinceReferenceDate * speed
                    Canvas { gc, size in
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: size.height / 2))
                        path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                        gc.stroke(path, with: .color(Theme.accent.opacity(0.25)), lineWidth: 3)
                        gc.stroke(path, with: .color(Theme.accent),
                                  style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 10], dashPhase: phase))
                    }
                }
            }
        }
    }
}
