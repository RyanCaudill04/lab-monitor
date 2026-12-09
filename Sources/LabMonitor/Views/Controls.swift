import SwiftUI

// The app's own controls, in place of the stock SwiftUI ones: switches, steppers, spinners,
// drop-down menus and pickers, disclosures, tables, empty states and dialogs. Each one uses
// the same wells, hairlines and tomato accent as the rest of Theme.

// MARK: - Button styles

/// No chrome; dims a little while pressed. For rows and tiles that are whole buttons.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Accent-coloured text that underlines on hover, for "Router details" and "All alerts".
struct TextLinkStyle: ButtonStyle {
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.accent)
            .underline(hovering && enabled)
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// A bare SF Symbol in a square that lights up on hover (refresh, settings, close, •••).
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        configuration.label
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(hovering && enabled ? Color.primary : Color.secondary)
            .frame(width: size, height: size)
            .background(configuration.isPressed ? Theme.selection : hovering && enabled ? Theme.hover : .clear, in: shape)
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// A list row you pick: soft hover, quiet selected state. Like the sidebar, for taller rows.
struct RowButtonStyle: ButtonStyle {
    var selected: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected || configuration.isPressed ? Theme.selection : hovering ? Theme.hover : .clear))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// The face of a drop-down: a small well with a hairline, like the inputs.
struct SelectButtonStyle: ButtonStyle {
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.system(size: 12.5))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.well, in: shape)
            .overlay(shape.fill(configuration.isPressed ? Theme.selection : hovering ? Theme.hover : .clear))
            .overlay(shape.strokeBorder(Theme.hairline))
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

extension ButtonStyle where Self == TextLinkStyle {
    static var textLink: TextLinkStyle { TextLinkStyle() }
}

extension ButtonStyle where Self == IconButtonStyle {
    static var icon: IconButtonStyle { IconButtonStyle() }
    static func icon(size: CGFloat) -> IconButtonStyle { IconButtonStyle(size: size) }
}

extension ButtonStyle where Self == SelectButtonStyle {
    static var select: SelectButtonStyle { SelectButtonStyle() }
}

// MARK: - Switch

/// An accent-coloured switch. `spread` puts the switch at the far right of its row (settings);
/// otherwise it sits right after its label (toolbars).
struct LabSwitchStyle: ToggleStyle {
    var spread = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 8) {
                configuration.label
                if spread { Spacer(minLength: 12) }
                Capsule()
                    .fill(configuration.isOn ? Theme.accentFill : Theme.grid)
                    .frame(width: 32, height: 19)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white)
                            .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                            .padding(2)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

extension ToggleStyle where Self == LabSwitchStyle {
    static var labSwitch: LabSwitchStyle { LabSwitchStyle() }
    static var inlineSwitch: LabSwitchStyle { LabSwitchStyle(spread: false) }
}

// MARK: - Stepper

/// "Warn at 80%   [ − | + ]": text on the left, a small pill of minus and plus on the right.
struct ValueStepper: View {
    var text: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 1

    var body: some View {
        HStack(spacing: 10) {
            Text(text)
            Spacer(minLength: 12)
            HStack(spacing: 0) {
                stepButton("minus", by: -step).disabled(value <= range.lowerBound)
                Rectangle().fill(Theme.hairline).frame(width: 1, height: 14)
                stepButton("plus", by: step).disabled(value >= range.upperBound)
            }
            .background(Theme.well, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(by: step)
            case .decrement: change(by: -step)
            @unknown default: break
            }
        }
    }

    private func stepButton(_ symbol: String, by delta: Double) -> some View {
        Button { change(by: delta) } label: {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .bold))
                .frame(width: 30, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(StepButtonStyle())
    }

    private func change(by delta: Double) {
        value = min(max(value + delta, range.lowerBound), range.upperBound)
    }

    private struct StepButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var enabled
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
                .background(configuration.isPressed ? Theme.selection : .clear, in: Capsule())
        }
    }
}

// MARK: - Spinner

/// A small accent-coloured arc going round, for "working on it".
struct Spinner: View {
    var size: CGFloat = 14

    var body: some View {
        TimelineView(.animation) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
            ZStack {
                Circle().stroke(Theme.grid, lineWidth: lineWidth)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(turn * 360))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Working")
    }

    private var lineWidth: CGFloat { max(1.5, size * 0.14) }
}

// MARK: - Disclosure

/// A chevron and a label that fold content away below them.
struct Disclosure<L: View, C: View>: View {
    @Binding var isExpanded: Bool
    @ViewBuilder var content: C
    @ViewBuilder var label: L

    init(isExpanded: Binding<Bool>, @ViewBuilder content: () -> C, @ViewBuilder label: () -> L) {
        _isExpanded = isExpanded
        self.content = content()
        self.label = label()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    label
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded { content.transition(.opacity) }
        }
    }
}

extension Disclosure where L == Text {
    init(_ title: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> C) {
        self.init(isExpanded: isExpanded, content: content) { Text(title) }
    }
}

// MARK: - Menus

/// One line in a `DropMenu`. `checked` marks the current choice of a picker; leave it nil for actions.
struct MenuItem {
    var title: String
    var symbol: String?
    var checked: Bool?
    var destructive = false
    var enabled = true
    var isDivider = false
    var action: () -> Void

    init(_ title: String, symbol: String? = nil, checked: Bool? = nil, destructive: Bool = false,
         enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.checked = checked
        self.destructive = destructive
        self.enabled = enabled
        self.action = action
    }

    static var divider: MenuItem {
        var item = MenuItem("") {}
        item.isDivider = true
        return item
    }
}

/// A button that opens a list of actions in a popover. Give it a button style
/// (`.icon`, `.select`, `.quietAction`…) for its face.
struct DropMenu<L: View>: View {
    var items: [MenuItem]
    @ViewBuilder var label: L
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: { label }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                MenuList(items: items) { open = false }
            }
    }
}

/// The popover's contents: rows that light up on hover.
private struct MenuList: View {
    var items: [MenuItem]
    var dismiss: () -> Void

    var body: some View {
        let hasChecks = items.contains { $0.checked != nil }
        VStack(alignment: .leading, spacing: 1) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                if item.isDivider {
                    Hairline().padding(.vertical, 4).padding(.horizontal, 8)
                } else {
                    Button {
                        dismiss()
                        item.action()
                    } label: {
                        HStack(spacing: 8) {
                            if hasChecks {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Theme.accent)
                                    .opacity(item.checked == true ? 1 : 0)
                                    .frame(width: 14)
                            }
                            if let symbol = item.symbol {
                                Image(systemName: symbol).frame(width: 18)
                                    .foregroundStyle(item.destructive ? Theme.critical : .secondary)
                            }
                            Text(item.title).lineLimit(1)
                            Spacer(minLength: 12)
                        }
                        .foregroundStyle(item.destructive ? Theme.critical : Color.primary)
                    }
                    .buttonStyle(MenuRowStyle())
                    .disabled(!item.enabled)
                    .accessibilityAddTraits(item.checked == true ? .isSelected : [])
                }
            }
        }
        .font(.system(size: 13))
        .padding(5)
        .frame(minWidth: 190, alignment: .leading)
        .background(Theme.panel)
    }
}

private struct MenuRowStyle: ButtonStyle {
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 8).frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(configuration.isPressed ? Theme.selection : hovering && enabled ? Theme.hover : .clear))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// One choice from a list, shown as its current value with ⌃⌄. Opens a `DropMenu` of the rest.
struct DropPicker<Value: Hashable>: View {
    var options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        DropMenu(items: options.map { option in
            MenuItem(option.label, checked: option.value == selection) { selection = option.value }
        }) {
            HStack(spacing: 6) {
                Text(options.first { $0.value == selection }?.label ?? "Choose").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.select)
        .fixedSize()
    }
}

// MARK: - Search

/// A compact filter box with a magnifying glass and a clear button.
struct SearchField: View {
    @Binding var text: String
    var placeholder = "Filter"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Clear filter")
            }
        }
        .font(Theme.label)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .inputWell(focused: focused)
        .onTapGesture { focused = true }
    }
}

// MARK: - Lines, empty states, tables

/// A 1 pt line in the hairline colour.
struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }
}

/// Nothing to show yet: an icon tile, a title, a line of help and maybe one action.
struct EmptyState: View {
    var symbol: String
    var title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    init(_ title: String, symbol: String, message: String? = nil, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.symbol = symbol
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        VStack(spacing: 10) {
            IconTile(symbol: symbol, size: 46)
            Text(title).font(.system(size: 16, weight: .semibold))
            if let message {
                Text(message).font(Theme.body).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 380)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.action).padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One column of a `LabTable`. Leave `width` nil for the column that takes the spare room.
struct LabColumn<Row> {
    var title: String
    var width: CGFloat?
    var cell: (Row) -> AnyView

    init<V: View>(_ title: String, width: CGFloat? = nil, @ViewBuilder cell: @escaping (Row) -> V) {
        self.title = title
        self.width = width
        self.cell = { AnyView(cell($0)) }
    }
}

/// Header, hairline, then rows that light up on hover. Scrolls past `maxVisibleRows`.
struct LabTable<Row: Identifiable>: View {
    var rows: [Row]
    var columns: [LabColumn<Row>]
    var maxVisibleRows = 8
    private let rowHeight: CGFloat = 30

    init(_ rows: [Row], maxVisibleRows: Int = 8, columns: [LabColumn<Row>]) {
        self.rows = rows
        self.columns = columns
        self.maxVisibleRows = maxVisibleRows
    }

    var body: some View {
        VStack(spacing: 0) {
            line { Text($0.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
                .padding(.bottom, 6)
            Hairline()
            if rows.isEmpty {
                Text("Nothing here").font(Theme.label).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            } else if rows.count > maxVisibleRows {
                ScrollView { rowList }.frame(height: rowHeight * CGFloat(maxVisibleRows))
            } else {
                rowList
            }
        }
        .font(Theme.label)
    }

    private var rowList: some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                HoverRow { line { $0.cell(row) } }.frame(height: rowHeight)
            }
        }
    }

    private func line<V: View>(_ cell: @escaping (LabColumn<Row>) -> V) -> some View {
        HStack(spacing: 12) {
            ForEach(columns.indices, id: \.self) { i in
                let column = columns[i]
                cell(column).lineLimit(1)
                    .frame(width: column.width, alignment: .leading)
                    .frame(maxWidth: column.width == nil ? .infinity : nil, alignment: .leading)
            }
        }
        .padding(.horizontal, 8)
    }

    private struct HoverRow<Content: View>: View {
        @ViewBuilder var content: Content
        @State private var hovering = false
        var body: some View {
            content
                .frame(maxHeight: .infinity)
                .background(hovering ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - Dialogs

/// A question or a message over the whole window, in place of system alerts.
struct LabDialog: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var symbol: String?
    /// A text box above the buttons (e.g. a new name). Each button's action receives its text.
    var input: Input?
    var buttons: [DialogButton]

    struct Input {
        var placeholder: String
        var text: String
    }
}

struct DialogButton {
    enum Role { case normal, primary, destructive, cancel }
    var title: String
    var role: Role
    var action: (String) -> Void

    init(_ title: String, role: Role = .normal, action: @escaping (String) -> Void = { _ in }) {
        self.title = title
        self.role = role
        self.action = action
    }

    static var cancel: DialogButton { DialogButton("Cancel", role: .cancel) }
}

/// Shows one dialog at a time over the main window. Views call `Dialogs.shared.show(…)`.
@Observable
final class Dialogs {
    static let shared = Dialogs()
    private(set) var current: LabDialog?

    func show(_ dialog: LabDialog) { current = dialog }
    func dismiss() { current = nil }

    /// A message with one OK button.
    func alert(_ title: String, _ message: String, symbol: String? = "exclamationmark.triangle") {
        show(LabDialog(title: title, message: message, symbol: symbol, buttons: [DialogButton("OK", role: .primary)]))
    }

    /// "Are you sure?" with Cancel and one action.
    func confirm(_ title: String, _ message: String, action: String, destructive: Bool = false, run: @escaping () -> Void) {
        show(LabDialog(title: title, message: message, buttons: [
            .cancel, DialogButton(action, role: destructive ? .destructive : .primary) { _ in run() },
        ]))
    }
}

extension View {
    /// Dims the window and shows `Dialogs.shared.current` on top. Applied once, at the window root.
    func dialogHost() -> some View { modifier(DialogHost()) }
}

private struct DialogHost: ViewModifier {
    private var dialogs = Dialogs.shared

    func body(content: Content) -> some View {
        content
            .overlay {
                if let dialog = dialogs.current {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {}   // keep clicks off the page underneath
                        DialogCard(dialog: dialog).id(dialog.id)
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: dialogs.current?.id)
    }
}

private struct DialogCard: View {
    var dialog: LabDialog
    @State private var text: String

    init(dialog: LabDialog) {
        self.dialog = dialog
        _text = State(initialValue: dialog.input?.text ?? "")
    }

    var body: some View {
        // Long button titles stack full-width; short pairs sit side by side on the right.
        let stacked = dialog.buttons.count > 2
        VStack(alignment: .leading, spacing: 14) {
            if let symbol = dialog.symbol { IconTile(symbol: symbol, size: 40) }
            VStack(alignment: .leading, spacing: 6) {
                Text(dialog.title).font(.system(size: 17, weight: .semibold))
                if !dialog.message.isEmpty {
                    Text(dialog.message).font(Theme.body).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let input = dialog.input {
                InputField(placeholder: input.placeholder, text: $text)
            }
            if stacked {
                VStack(spacing: 8) {
                    ForEach(ordered.indices, id: \.self) { button(ordered[$0], fill: true) }
                }
                .padding(.top, 4)
            } else {
                HStack(spacing: 8) {
                    Spacer()
                    ForEach(ordered.indices, id: \.self) { button(ordered[$0], fill: false) }
                }
                .padding(.top, 4)
            }
        }
        .padding(22)
        .frame(width: 400, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .background {
            // Escape always closes, even with no Cancel button.
            if !dialog.buttons.contains(where: { $0.role == .cancel }) {
                Button("") { Dialogs.shared.dismiss() }.keyboardShortcut(.cancelAction).opacity(0)
            }
        }
    }

    /// Cancel first, the main action last (where Return lands).
    private var ordered: [DialogButton] {
        dialog.buttons.filter { $0.role == .cancel } + dialog.buttons.filter { $0.role != .cancel }
    }

    @ViewBuilder private func button(_ b: DialogButton, fill: Bool) -> some View {
        let isDefault = b.role != .cancel && b.title == ordered.last?.title
        let style: ActionButtonStyle = switch b.role {
        case .primary: .action
        case .destructive: .destructiveAction
        case .normal, .cancel: .quietAction
        }
        Button {
            Dialogs.shared.dismiss()
            b.action(text)
        } label: {
            Text(b.title).frame(maxWidth: fill ? .infinity : nil)
        }
        .buttonStyle(style)
        .keyboardShortcut(b.role == .cancel ? KeyboardShortcut.cancelAction : isDefault ? KeyboardShortcut.defaultAction : nil)
    }
}
