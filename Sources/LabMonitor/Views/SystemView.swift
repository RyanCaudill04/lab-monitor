import SwiftUI
import Charts

struct SystemView: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        if let s = monitor.snapshot {
            let h = s.host
            Page(title: "System", subtitle: h.os) {
                let issues = monitor.alerts(in: .system)
                if !issues.isEmpty { Card("Notes") { VStack(alignment: .leading, spacing: 6) { ForEach(issues) { AlertRow(alert: $0) } } } }
                HStack(alignment: .top, spacing: 14) {
                    chart("CPU", key: Metric.cpu, unit: "%", domain: 0...100, tint: Theme.series1)
                    chart("Temperature", key: Metric.temp, unit: "°C", domain: 30...90, tint: Theme.series2)
                }
                HStack(alignment: .top, spacing: 14) {
                    cores
                    chart("Memory used", key: Metric.mem, unit: "%", domain: 0...100, tint: Theme.series1)
                }
                HStack(alignment: .top, spacing: 14) {
                    details(h)
                    power(h)
                }
                interfaces(s)
            }
        }
    }

    private func chart(_ title: String, key: String, unit: String, domain: ClosedRange<Double>, tint: Color) -> some View {
        let data = monitor.history[key]
        return Card(title, subtitle: data.last.map { String(format: "%.1f %@", $0.value, unit) }) {
            Chart(data) {
                AreaMark(x: .value("Time", $0.date), yStart: .value("base", domain.lowerBound), yEnd: .value(unit, $0.value))
                    .foregroundStyle(tint.opacity(0.10)).interpolationMethod(.monotone)
                LineMark(x: .value("Time", $0.date), y: .value(unit, $0.value)).foregroundStyle(tint).benchLine()
            }
            .chartYScale(domain: domain)
            .benchTimeAxes { String(format: "%.0f", $0) }
            .frame(height: 160)
        }
    }

    private var cores: some View {
        Card("Each core", subtitle: "latest reading") {
            Chart(Array(monitor.corePercents.enumerated()), id: \.offset) {
                BarMark(x: .value("Core", "Core \($0.offset + 1)"), y: .value("%", $0.element), width: .fixed(28))
                    .foregroundStyle(Theme.series1)
                    .cornerRadius(4)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis { AxisMarks { AxisValueLabel().font(.caption).foregroundStyle(Color.secondary) } }
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 100]) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.grid)
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(.caption2).foregroundStyle(.secondary) }
                }
            }
            .frame(height: 160)
        }
    }

    private func details(_ h: PiHost) -> some View {
        Card("Host") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Stat(label: "Uptime", value: Fmt.duration(h.uptimeS), detail: "kernel \(h.kernel.split(separator: "+").first ?? "")")
                    Stat(label: "Load (1/5/15)", value: h.load.map { String(format: "%.2f", $0) }.joined(separator: " "))
                }
                GridRow {
                    Stat(label: "CPU clock", value: "\(h.cpuMhz) MHz", detail: "max \(h.cpuMaxMhz)")
                    Stat(label: "Fan", value: h.fanRpm.map { $0 == 0 ? "idle" : "\($0) rpm" } ?? "—")
                }
                GridRow {
                    Stat(label: "Memory", value: "\(Fmt.bytes(h.memUsed)) / \(Fmt.bytes(h.memTotal))")
                    Stat(label: "Swap", value: "\(Fmt.bytes((h.swapTotal ?? 0) - (h.swapFree ?? 0))) / \(Fmt.bytes(h.swapTotal))")
                }
                GridRow {
                    Stat(label: "NVMe", value: "\(Fmt.bytes(h.diskUsed)) / \(Fmt.bytes(h.diskTotal))")
                    Stat(label: "Container memory", value: h.memoryCgroup ? "tracked" : "not tracked", detail: h.memoryCgroup ? nil : "cgroup off")
                }
            }
        }
    }

    private func power(_ h: PiHost) -> some View {
        Card("Power & throttling", subtitle: h.throttled.map(Fmt.hex)) {
            if let t = h.throttled {
                if t == 0 {
                    Label("No under-voltage or throttling since boot", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.good)
                } else {
                    let lines = ThrottleFlags.describe(t)
                    if lines.isEmpty {
                        // Shown until the ThrottleFlags exercise is done (see README).
                        Text("Raw flags: \(Fmt.hex(t)). Decode them in ThrottleFlags.swift.").foregroundStyle(Theme.warning)
                    } else {
                        ForEach(lines, id: \.self) { Label($0, systemImage: "bolt.trianglebadge.exclamationmark").foregroundStyle(Theme.warning) }
                    }
                }
            } else {
                Text("vcgencmd isn't available.").foregroundStyle(.secondary)
            }
        }
    }

    private func interfaces(_ s: Snapshot) -> some View {
        Card("Network interfaces") {
            Table(s.interfaces) {
                TableColumn("Name") { i in HStack { StatusDot(level: i.carrier ? .ok : .off); Text(i.name).monospaced() } }.width(90)
                TableColumn("Address") { Text($0.addrs.joined(separator: ", ")).monospaced() }
                TableColumn("Link") { Text($0.speedMbps.map { "\($0) Mb/s" } ?? $0.state) }.width(90)
                TableColumn("Now ↓ / ↑") { i in
                    let r = monitor.rates[i.name]
                    Text("\(Fmt.rate(r?.rx)) / \(Fmt.rate(r?.tx))").monospaced()
                }.width(170)
                TableColumn("Total ↓ / ↑") { Text("\(Fmt.bytes($0.rxBytes)) / \(Fmt.bytes($0.txBytes))").monospaced() }.width(170)
                TableColumn("MAC") { Text($0.mac).monospaced().foregroundStyle(.secondary) }.width(140)
            }
            .frame(height: 120)
        }
    }
}
