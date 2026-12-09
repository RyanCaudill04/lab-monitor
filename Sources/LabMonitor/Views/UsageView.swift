import SwiftUI
import Charts

/// What's using the Pi: containers ranked by CPU, memory, disk or network.
/// The four tiles are the picker: each shows a total and its biggest user.
struct UsageView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @State private var metric = UsageMetric.cpu

    var body: some View {
        let all = monitor.usage
        let ranked = all.ranked(by: metric)
        let top = Array(ranked.filter { ($0.value(metric) ?? 0) > 0 }.prefix(5))
        let colors = Dictionary(uniqueKeysWithValues: top.enumerated().map { ($0.element.container.name, Theme.series[$0.offset]) })

        Page(title: "Usage", subtitle: "\(Fmt.count(all.count, "running container")). Pick a measure to rank them.") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                ForEach(UsageMetric.allCases) { m in
                    UsageTile(metric: m, entries: all, selected: m == metric) { metric = m }
                }
            }
            Card(settings.chartWindowLabel, subtitle: top.isEmpty ? nil : "Top \(top.count) by \(label(metric))") {
                TopChart(names: top.map(\.container.name), metric: metric)
            }
            Card("Ranking", subtitle: note) {
                RankingList(entries: ranked, metric: metric, colors: colors)
            }
        }
    }

    private func label(_ m: UsageMetric) -> String { m == .cpu ? "CPU" : m.rawValue.lowercased() }

    private var note: String? {
        switch metric {
        case .cpu: return "Share of the whole Pi, all 4 cores = 100%"
        case .memory: return monitor.usage.contains(where: \.memoryIsApproximate) ? "Approximate while the memory cgroup is off" : nil
        case .disk: return "Reads plus writes on the NVMe"
        case .network: return "Host-network containers share the Pi's traffic"
        }
    }
}

// MARK: - Tiles

/// Total across containers plus the biggest user; clicking it ranks by this measure.
private struct UsageTile: View {
    var metric: UsageMetric
    var entries: [UsageEntry]
    var selected: Bool
    var action: () -> Void

    var body: some View {
        let values = entries.compactMap { e in e.value(metric).map { (e.container.name, $0) } }
        let total = values.map(\.1).reduce(0, +)
        let top = values.max { $0.1 < $1.1 }
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(metric.rawValue).font(Theme.label).foregroundStyle(selected ? Theme.accent : .secondary)
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                }
                Text(metric.format(values.isEmpty ? nil : total))
                    .font(.system(size: 24, weight: .semibold)).monospacedDigit()
                Text(top.map { "Most: \($0.0)" } ?? "Nothing measured")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radius))
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Ranks containers by \(metric.rawValue.lowercased())")
    }
}

// MARK: - Ranking

/// One line per container: colour dot (matches the chart), name, project, bar, value.
/// Containers using little or nothing fold into one line so the busy ones stand out.
private struct RankingList: View {
    var entries: [UsageEntry]
    var metric: UsageMetric
    var colors: [String: Color]
    @State private var showQuiet = false

    var body: some View {
        let peak = entries.compactMap { $0.value(metric) }.max() ?? 0
        let isBusy: (UsageEntry) -> Bool = { e in
            guard let v = e.value(metric), peak > 0 else { return false }
            return v >= peak * 0.02
        }
        let busy = entries.filter(isBusy)
        let quiet = entries.filter { !isBusy($0) }

        VStack(spacing: 0) {
            if busy.isEmpty {
                Text("Nothing is using any \(metric.rawValue.lowercased()) right now.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            }
            ForEach(busy) { row($0, peak: peak) }
            if !quiet.isEmpty {
                Disclosure(isExpanded: $showQuiet) {
                    VStack(spacing: 0) { ForEach(quiet) { row($0, peak: peak) } }
                } label: {
                    Text("\(Fmt.count(quiet.count, "more container")) using little or nothing")
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            }
        }
    }

    private func row(_ e: UsageEntry, peak: Double) -> some View {
        let value = e.value(metric)
        return HStack(spacing: 12) {
            Circle().fill(colors[e.container.name] ?? Theme.grid).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(e.container.name).lineLimit(1)
                Text(e.container.projectName ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 280, alignment: .leading)
            if let value {
                Meter(fraction: peak > 0 ? value / peak : 0, tint: colors[e.container.name] ?? Theme.axis)
            } else {
                Text("Shared with the Pi").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(metric.format(value)).monospacedDigit()
                .foregroundStyle(value == nil ? .secondary : .primary)
                .frame(width: 90, alignment: .trailing)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chart

/// The busiest containers over the chart window, colours matching the ranking dots.
private struct TopChart: View {
    @Environment(Monitor.self) private var monitor
    var names: [String]
    var metric: UsageMetric

    var body: some View {
        if names.isEmpty || names.allSatisfy({ monitor.history[metric.historyKey($0)].count < 2 }) {
            Text("Collecting. The chart fills in over the next few readings.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 180)
        } else {
            Chart {
                ForEach(names, id: \.self) { name in
                    ForEach(monitor.history[metric.historyKey(name)]) {
                        LineMark(x: .value("Time", $0.date), y: .value(metric.rawValue, $0.value), series: .value("Container", name))
                            .foregroundStyle(by: .value("Container", name))
                            .benchLine()
                    }
                }
            }
            .chartForegroundStyleScale(domain: names, range: Array(Theme.series.prefix(names.count)))
            .chartLegend(position: .top, alignment: .leading)
            .benchTimeAxes { metric.format($0) }
            .frame(height: 200)
        }
    }
}
