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
            DropPicker(options: AppSettings.intervals, selection: Bindable(settings).interval)
                .help("How often Lab Monitor checks the Pi")
            Button { monitor.refreshNow() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.icon)
                .help("Refresh now (⌘R)")
                .accessibilityLabel("Refresh now")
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
    @Environment(AppSettings.self) private var settings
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
            .chartXScale(domain: settings.chartDomain())
            .chartPlotStyle { $0.clipped() }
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
            .buttonStyle(.smallQuietAction)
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
                        Disclosure(isExpanded: $showFix) {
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
        EmptyState("Connecting to the Pi", symbol: "antenna.radiowaves.left.and.right",
                   message: "The first reading arrives in a few seconds.")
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

/// An SF Symbol on a soft accent tile (devices, services, map nodes).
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

// MARK: - Forms
// The app's own form pieces: inputs are soft wells with an accent ring while focused,
// labels sit above them, hints below. Used by the install sheet.

/// A label above any input, with an optional hint below it.
struct Field<Content: View>: View {
    var label: String
    var hint: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
            content
            if let hint { Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A one-line text input. `prefix` shows fixed text before what you type (e.g. a folder path).
struct InputField: View {
    var placeholder: String
    @Binding var text: String
    var prefix: String?
    var monospaced = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            if let prefix { Text(prefix).foregroundStyle(.secondary) }
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .focused($focused)
        }
        .font(monospaced ? Theme.mono : Theme.body)
        .padding(.horizontal, 11).padding(.vertical, 8)
        .inputWell(focused: focused)
        .onTapGesture { focused = true }
    }
}

/// A multi-line, monospaced input for commands, files and lists. Scrolls inside a fixed height.
struct CodeField: View {
    @Binding var text: String
    var placeholder = ""
    var height: CGFloat = 90
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(Theme.mono)
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .focused($focused)
            .padding(.horizontal, 6).padding(.vertical, 7)
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).font(Theme.mono).foregroundStyle(.tertiary)
                        .padding(.horizontal, 11).padding(.vertical, 7).allowsHitTesting(false)
                }
            }
            .inputWell(focused: focused)
    }
}

extension View {
    /// The input look: a well with a hairline, and an accent ring while focused.
    func inputWell(focused: Bool) -> some View {
        background(Theme.well, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(focused ? Theme.accent.opacity(0.8) : Theme.hairline, lineWidth: focused ? 1.5 : 1))
            .animation(.easeOut(duration: 0.12), value: focused)
    }
}

/// Two or more choices as pills on a track (in place of a switch or segmented control).
struct PillPicker<Value: Hashable>: View {
    var options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.label).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .background(on ? Theme.panel : .clear, in: Capsule())
                        .shadow(color: .black.opacity(on ? 0.08 : 0), radius: 1.5, y: 0.5)
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(3)
        .background(Theme.well, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline))
        .animation(.easeOut(duration: 0.15), value: selection)
    }
}

/// A large choice: icon, title and one line, the whole row clickable.
struct ChoiceCard: View {
    var symbol: String
    var title: String
    var detail: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconTile(symbol: symbol, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14.5, weight: .semibold))
                    Text(detail).font(Theme.label).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(WellButtonStyle())
    }
}

/// A well that darkens on hover and press. For cards that act as buttons.
struct WellButtonStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .fill(configuration.isPressed ? Theme.selection : hovering ? Theme.hover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .onHover { hovering = $0 }
    }
}

/// The main action: an accent capsule. The quiet one sits beside it (Cancel), and the red one
/// is for actions that remove things. `small` fits card headers and rows.
struct ActionButtonStyle: ButtonStyle {
    var prominent = true
    var fill: Color = Theme.accentFill
    var small = false
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 12 : 13, weight: .semibold))
            .padding(.horizontal, small ? 11 : 16).padding(.vertical, small ? 4 : 7)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? AnyShapeStyle(fill) : AnyShapeStyle(Theme.well), in: Capsule())
            .overlay(Capsule().fill(!prominent && hovering && enabled ? Theme.hover : .clear))
            .overlay(Capsule().strokeBorder(prominent ? .clear : Theme.hairline))
            .brightness(prominent && hovering && enabled ? 0.04 : 0)
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var action: ActionButtonStyle { ActionButtonStyle() }
    static var quietAction: ActionButtonStyle { ActionButtonStyle(prominent: false) }
    static var destructiveAction: ActionButtonStyle { ActionButtonStyle(fill: Theme.critical) }
    static var smallAction: ActionButtonStyle { ActionButtonStyle(small: true) }
    static var smallQuietAction: ActionButtonStyle { ActionButtonStyle(prominent: false, small: true) }
}
