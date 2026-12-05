import SwiftUI
import Charts

extension Level {
    var color: Color {
        switch self {
        case .ok: return .green
        case .warn: return .orange
        case .bad: return .red
        case .off: return .secondary
        }
    }
}

extension Alert.Severity {
    var color: Color {
        switch self {
        case .info: return .blue
        case .warning: return .orange
        case .critical: return .red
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
        Circle().fill(level.color).frame(width: size, height: size)
            .accessibilityLabel(Text(String(describing: level)))
    }
}

/// White rounded panel used everywhere (direction A's card).
struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    var trailing: AnyView?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, subtitle: String? = nil, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || trailing != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let title { Text(title).font(.headline) }
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    trailing
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.6)))
    }
}

/// Big number + unit + bar + caption, with an optional sparkline.
struct MetricCard: View {
    var label: String
    var value: String
    var unit: String = ""
    var fraction: Double?
    var caption: String
    var tint: Color = .accentColor
    var samples: [Sample] = []

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(unit).foregroundStyle(.secondary)
                }
                if samples.count > 2 {
                    Sparkline(samples: samples, tint: tint).frame(height: 28)
                } else if let fraction {
                    ProgressView(value: min(max(fraction, 0), 1)).tint(tint)
                }
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct Sparkline: View {
    var samples: [Sample]
    var tint: Color = .accentColor
    var body: some View {
        Chart(samples) {
            AreaMark(x: .value("t", $0.date), y: .value("v", $0.value))
                .foregroundStyle(tint.opacity(0.15))
            LineMark(x: .value("t", $0.date), y: .value("v", $0.value))
                .foregroundStyle(tint)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityHidden(true)
    }
}

/// Label/value pair for detail grids.
struct Stat: View {
    var label: String
    var value: String
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.body.weight(.semibold)).monospacedDigit()
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Pill: View {
    var text: String
    var level: Level = .ok
    var body: some View {
        HStack(spacing: 5) {
            StatusDot(level: level, size: 6)
            Text(text).font(.caption.monospaced())
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.quaternary.opacity(0.5), in: Capsule())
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
            .background(color.opacity(0.12), in: Capsule())
    }
}

/// A suggested fix command with a Copy button. The app never runs these itself.
struct FixCommand: View {
    var command: String
    @State private var copied = false
    var body: some View {
        HStack(spacing: 8) {
            Text(command).font(.caption.monospaced()).textSelection(.enabled)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct AlertRow: View {
    var alert: Alert
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: alert.severity.symbol).foregroundStyle(alert.severity.color)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(alert.title).font(.body.weight(.semibold))
                    Badge(text: alert.category.rawValue)
                }
                Text(alert.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let fix = alert.fix { FixCommand(command: fix) }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Grey placeholder shown before the first snapshot arrives.
struct Waiting: View {
    var body: some View {
        ContentUnavailableView("Waiting for the Pi…", systemImage: "antenna.radiowaves.left.and.right",
                               description: Text("Connecting over SSH."))
    }
}

/// Page scaffolding: title, subtitle, scrolling content.
struct Page<Content: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).font(.largeTitle.bold())
                    if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
                }
                content
            }
            .padding(24)
            .frame(maxWidth: 1400, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
