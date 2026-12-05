import SwiftUI
import Charts

extension Level {
    var color: Color {
        switch self {
        case .ok: return Theme.good
        case .warn: return Theme.warning
        case .bad: return Theme.critical
        case .off: return .secondary
        }
    }
    var word: String {
        switch self {
        case .ok: return "OK"
        case .warn: return "Warning"
        case .bad: return "Problem"
        case .off: return "Off"
        }
    }
}

extension Alert.Severity {
    var color: Color {
        switch self {
        case .info: return Theme.accent
        case .warning: return Theme.warning
        case .critical: return Theme.critical
        }
    }
    var symbol: String {
        switch self {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }
}

struct StatusDot: View {
    var level: Level
    var size: CGFloat = 8
    var body: some View {
        Circle()
            .fill(level == .off ? AnyShapeStyle(.quaternary) : AnyShapeStyle(level.color))
            .frame(width: size, height: size)
            .accessibilityLabel(Text(level.word))
    }
}

/// A panel on the bench. Hierarchy comes from content and spacing, not from
/// a different card style per section.
struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    var trailing: AnyView?
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    init(_ title: String? = nil, subtitle: String? = nil, trailing: AnyView? = nil,
         padding: CGFloat = Theme.pad, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if title != nil || trailing != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let title { Text(title).font(Theme.panelTitle) }
                    if let subtitle { Text(subtitle).font(Theme.label).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    trailing
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .well(padding: padding)
    }
}

extension View {
    /// The one section style: a soft, borderless well on the canvas.
    func well(padding: CGFloat = Theme.pad) -> some View {
        self.padding(padding)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// Title, friendly subtitle, and the live-status controls. Shared by every screen.
struct PageHeader<Accessory: View>: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    var title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.pageTitle)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(Theme.body).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            accessory
            Text(monitor.connectionSummary).font(Theme.label).foregroundStyle(.secondary).monospacedDigit()
            Menu {
                Picker("Check every", selection: Bindable(settings).interval) {
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                    Text("15 seconds").tag(15.0)
                    Text("1 minute").tag(60.0)
                }
            } label: {
                Image(systemName: "arrow.clockwise")
            } primaryAction: {
                monitor.refreshNow()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Refresh now. Hold for how often Lab Monitor checks.")
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 22)
        .padding(.bottom, 14)
    }

}

extension PageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// One instrument reading: label, value, a sparkline on a fixed scale, caption.
struct Readout: View {
    var label: String
    var value: String
    var unit: String = ""
    var caption: String
    var samples: [Sample] = []
    /// Fixed y-range, so 8% CPU looks like 8% and not a full block.
    var domain: ClosedRange<Double>? = nil
    var tint: Color = Theme.series1
    var level: Level? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(label).font(Theme.label).foregroundStyle(.secondary)
                if let level, level > .ok {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(level.color)
                        .accessibilityLabel(level.word)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(Theme.readout).contentTransition(.numericText())
                Text(unit).font(Theme.label).foregroundStyle(.secondary)
            }
            Sparkline(samples: samples, tint: tint, domain: domain)
                .frame(height: 26)
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Sparkline: View {
    var samples: [Sample]
    var tint: Color = Theme.series1
    var domain: ClosedRange<Double>? = nil

    var body: some View {
        if samples.count < 2 {
            // Empty baseline instead of a blank gap while history fills.
            Rectangle().fill(Theme.grid).frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom)
        } else {
            Chart(samples) {
                AreaMark(x: .value("t", $0.date), yStart: .value("base", domain?.lowerBound ?? 0), yEnd: .value("v", $0.value))
                    .foregroundStyle(tint.opacity(0.12))
                LineMark(x: .value("t", $0.date), y: .value("v", $0.value))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: domain ?? autoDomain)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .accessibilityHidden(true)
        }
    }

    /// Without a fixed domain, still start at zero and leave headroom.
    private var autoDomain: ClosedRange<Double> {
        let m = samples.map(\.value).max() ?? 1
        return 0...max(m * 1.25, 0.0001)
    }
}

/// Thin horizontal meter (disk, memory) with the status colour only when it matters.
struct Meter: View {
    var fraction: Double
    var tint: Color = Theme.series1
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.grid)
                Capsule().fill(tint).frame(width: max(3, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 5)
        .accessibilityValue(Text("\(Int(fraction * 100)) percent"))
    }
}

/// Label/value pair for detail grids.
struct Stat: View {
    var label: String
    var value: String
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.label).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Status chip: icon + word, never colour alone.
struct Pill: View {
    var text: String
    var level: Level = .ok
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2.weight(.bold)).foregroundStyle(level == .off ? Color.secondary : level.color)
            Text(text).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Theme.well, in: Capsule())
    }
    private var icon: String {
        switch level {
        case .ok: return "checkmark"
        case .warn: return "exclamationmark"
        case .bad: return "xmark"
        case .off: return "minus"
        }
    }
}

struct Badge: View {
    var text: String
    var color: Color = .secondary
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// A suggested fix command with a Copy button. The app never runs these itself.
struct FixCommand: View {
    var command: String
    @State private var copied = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal").font(.caption).foregroundStyle(.secondary)
            Text(command).font(Theme.mono).textSelection(.enabled).lineLimit(2)
            Spacer(minLength: 0)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Alert row. `compact` is the one-line form used on the Overview and in lists.
struct AlertRow: View {
    var alert: Alert
    var compact = false
    @State private var showFix = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: alert.severity.symbol)
                .foregroundStyle(alert.severity.color)
                .accessibilityLabel(alert.severity.label)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(alert.title).font(.body.weight(.medium))
                    Spacer(minLength: 8)
                    Text(alert.category.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                if !compact {
                    Text(alert.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let fix = alert.fix {
                        DisclosureGroup(isExpanded: $showFix) {
                            FixCommand(command: fix).padding(.top, 4)
                        } label: {
                            Text("Suggested fix").font(.callout)
                        }
                    }
                }
            }
        }
        .padding(.vertical, compact ? 2 : 6)
    }
}

/// Shown before the first snapshot arrives.
struct Waiting: View {
    var body: some View {
        ContentUnavailableView {
            Label("Connecting to the Pi", systemImage: "antenna.radiowaves.left.and.right")
        } description: {
            Text("The first reading arrives in a few seconds.")
        }
    }
}

/// Page scaffolding: shared header, then scrolling sections on the canvas.
struct Page<Content: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title, subtitle: subtitle)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    content
                }
                .padding(.horizontal, Theme.margin)
                .padding(.bottom, Theme.margin)
                .frame(maxWidth: 1320, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// "● name ........ value": the one list row used for services, tunnels and container groups.
struct StatusRow: View {
    var level: Level
    var name: String
    var value: String

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(level: level)
            Text(name).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }
}

/// An SF Symbol on a soft indigo tile (devices, services, map nodes).
struct IconTile: View {
    var symbol: String
    var size: CGFloat = 36
    var highlighted = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(highlighted ? Color.white : Theme.accent)
            .frame(width: size, height: size)
            .background(highlighted ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.accentSoft),
                        in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }
}
