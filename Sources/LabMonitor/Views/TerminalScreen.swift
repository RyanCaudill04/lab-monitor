import SwiftUI
import SwiftTerm

/// SSH into the Pi from inside the app. Tabs stay open while you use other screens.
struct TerminalScreen: View {
    @Environment(TerminalStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Terminal", subtitle: "ssh \(settings.sshHost)") {
                Button { store.open(host: settings.sshHost) } label: { Label("New tab", systemImage: "plus") }
                    .buttonStyle(.smallQuietAction)
                    .keyboardShortcut("t")
                    .help("New SSH tab (⌘T)")
            }
            if !store.sessions.isEmpty { tabBar }
            Group {
                if let session = store.selected {
                    TerminalPane(session: session).id(session.id)
                } else {
                    EmptyState("No open sessions", symbol: "terminal",
                               actionTitle: "Connect to \(settings.sshHost)") { store.open(host: settings.sshHost) }
                    .environment(\.colorScheme, .dark)
                }
            }
            .background(Color(nsColor: NSColor(hex: 0x1C1C1F)), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, Theme.margin)
        }
        .onAppear { if store.sessions.isEmpty { store.open(host: settings.sshHost) } }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(store.sessions) { s in
                    TerminalTab(session: s, selected: store.selected?.id == s.id,
                                select: { store.selectedID = s.id }, close: { store.close(s) })
                }
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, 10)
    }
}

private struct TerminalTab: View {
    var session: TerminalSession
    var selected: Bool
    var select: () -> Void
    var close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: select) {
                HStack(spacing: 6) {
                    StatusDot(level: session.isRunning ? .ok : .off, size: 6)
                    Text(session.title).lineLimit(1).frame(maxWidth: 180, alignment: .leading)
                }
            }
            .buttonStyle(.pressable)
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.icon(size: 18))
                .help("Close tab")
                .accessibilityLabel("Close \(session.title)")
        }
        .font(.system(size: 13, weight: selected ? .semibold : .regular))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(selected ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The live terminal, with a "session ended" bar once ssh exits.
private struct TerminalPane: View {
    var session: TerminalSession

    var body: some View {
        TerminalHost(view: session.view)
            .padding(8)
            .overlay(alignment: .bottom) {
                if !session.isRunning {
                    HStack(spacing: 12) {
                        Text(session.exitCode.map { "Session ended (exit \($0))." } ?? "Session ended.")
                        Button("Reconnect") { session.start() }
                            .buttonStyle(.smallAction)
                            .keyboardShortcut(.defaultAction)
                    }
                    .font(Theme.label)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline))
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                    .padding(16)
                }
            }
    }
}

/// Hosts the session's existing terminal view (never a new one), and gives it keyboard focus.
private struct TerminalHost: NSViewRepresentable {
    let view: LocalProcessTerminalView

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {}
}
