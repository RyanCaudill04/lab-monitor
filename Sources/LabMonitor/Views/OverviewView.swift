import SwiftUI

struct OverviewView: View {
    @Environment(Monitor.self) private var monitor
    var go: (NavSection) -> Void

    var body: some View {
        if let s = monitor.snapshot {
            Page(title: "Overview", subtitle: subtitle(s)) {
                readouts(s)
                Card("Network", trailing: AnyView(Button("Router details") { go(.router) }.buttonStyle(.textLink))) {
                    NetworkMap(snapshot: s)
                }
                HStack(alignment: .top, spacing: 14) {
                    attention.frame(maxWidth: .infinity)
                    stack(s).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func subtitle(_ s: Snapshot) -> String {
        let n = monitor.problems.count
        return n == 0 ? "Everything on \(s.host.hostname) looks good"
                      : "\(Fmt.count(n, "thing")) on \(s.host.hostname) need\(n == 1 ? "s" : "") your attention"
    }

    // MARK: Readouts: one instrument panel, not a row of identical cards
    private func readouts(_ s: Snapshot) -> some View {
        let h = s.host
        let down = Fmt.rateParts(monitor.history.last(Metric.lanDown))
        return Card(padding: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .topLeading), count: 3), alignment: .leading, spacing: 22) {
                Readout(label: "CPU", value: Fmt.pct(monitor.cpuPercent, digits: 1), caption: String(format: "Load %.2f", h.load.first ?? 0),
                        samples: monitor.history[Metric.cpu], domain: 0...100)
                Readout(label: "Temperature", value: String(format: "%.1f", h.tempC), unit: "°C",
                        caption: thermalCaption(h), samples: monitor.history[Metric.temp], domain: 30...90,
                        tint: Theme.series2, level: h.tempC >= monitor.settings.alerts.value(.temperature) ? .warn : nil)
                Readout(label: "Memory", value: Fmt.pct(h.memUsedFraction * 100), caption: "\(Fmt.bytes(h.memAvailable)) free",
                        samples: monitor.history[Metric.mem], domain: 0...100)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Disk").font(Theme.label).foregroundStyle(.secondary)
                    Text(Fmt.pct(h.diskUsedFraction * 100)).font(Theme.readout)
                    Meter(fraction: h.diskUsedFraction, tint: h.diskUsedFraction > 0.9 ? Theme.critical : Theme.series1)
                        .frame(height: 26, alignment: .bottom)
                    Text("\(Fmt.bytes(h.diskFree)) free of \(Fmt.bytes(h.diskTotal))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Readout(label: "Internet", value: Fmt.ms(s.wan.internet.avgMs).replacingOccurrences(of: " ms", with: ""), unit: "ms",
                        caption: "Ping to \(s.wan.internet.target)", samples: monitor.history[Metric.wanPing])
                Readout(label: "LAN download", value: down.value, unit: down.unit,
                        caption: "Upload \(Fmt.rate(monitor.history.last(Metric.lanUp)))", samples: monitor.history[Metric.lanDown])
            }
        }
    }

    private func thermalCaption(_ h: PiHost) -> String {
        guard let t = h.throttled else { return "Throttle state unknown" }
        if ThrottleFlags.isActive(t) { return "Throttling now" }
        if let fan = h.fanRpm, fan > 0 { return "Fan \(fan) rpm" }
        return t == 0 ? "Not throttled" : "Throttled earlier"
    }

    // MARK: Attention: problems first, notes folded away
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

    // MARK: What's running
    private func stack(_ s: Snapshot) -> some View {
        Card("Running on the Pi") {
            VStack(alignment: .leading, spacing: 14) {
                group("Tunnels", action: { go(.cloudflare) }) {
                    ForEach(s.tunnels.filter(\.isRunning)) { t in
                        StatusRow(level: t.level, name: t.name,
                                  value: t.isConnected ? String(format: "%.0f req/min", monitor.history.last(Metric.tunnelReq(t.name)) ?? 0) : "Not connected")
                    }
                }
                group("Apps", action: { go(.apps) }) {
                    ForEach(s.services) { svc in
                        StatusRow(level: svc.level(in: s), name: svc.name, value: svc.summary(in: s))
                    }
                }
                group("Containers", action: { go(.containers) }) {
                    ForEach(s.containersByProject, id: \.project) { g in
                        StatusRow(level: g.containers.filter(\.expectedRunning).map(\.level).max() ?? .off, name: g.project,
                                  value: "\(g.containers.filter(\.isRunning).count) of \(g.containers.count) running")
                    }
                }
            }
        }
    }

    private func group<C: View>(_ title: String, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: action) {
                HStack(spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.pressable)
            content()
        }
    }
}
