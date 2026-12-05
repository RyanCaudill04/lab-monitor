import AppKit
import Observation
import SwiftTerm

/// One SSH session in a tab: a SwiftTerm terminal view running your normal `ssh`.
/// The view is created once and kept, so the session survives switching screens.
@MainActor
@Observable
final class TerminalSession: Identifiable {
    let id = UUID()
    let host: String
    var title: String
    private(set) var isRunning = false
    private(set) var exitCode: Int32?
    @ObservationIgnored let view: LocalProcessTerminalView
    @ObservationIgnored private var delegate: Delegate?

    init(host: String, number: Int) {
        self.host = host
        self.title = number == 1 ? host : "\(host) \(number)"
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        view.nativeBackgroundColor = NSColor(hex: 0x1C1C1F)
        view.nativeForegroundColor = NSColor(hex: 0xE6E6E9)
        let d = Delegate(session: self)
        delegate = d
        view.processDelegate = d
        start()
    }

    /// Starts (or restarts after it ended) `ssh <host>`.
    func start() {
        exitCode = nil
        isRunning = true
        view.startProcess(executable: "/usr/bin/ssh",
                          args: SSHClient.interactiveArguments(host: host),
                          environment: Terminal.getEnvironmentVariables(termName: "xterm-256color"),
                          execName: "ssh")
    }

    func close() {
        if isRunning { view.terminate() }
    }

    fileprivate func ended(_ code: Int32?) {
        isRunning = false
        exitCode = code
    }

    /// SwiftTerm's callbacks, forwarded to the session on the main actor.
    private final class Delegate: LocalProcessTerminalViewDelegate {
        weak var session: TerminalSession?
        init(session: TerminalSession) { self.session = session }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
            let t = title.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return }
            Task { @MainActor [weak session] in session?.title = t }
        }

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            Task { @MainActor [weak session] in session?.ended(exitCode) }
        }
    }
}

/// The open terminal tabs. Owned by the app, so tabs stay alive while you use other screens.
@MainActor
@Observable
final class TerminalStore {
    private(set) var sessions: [TerminalSession] = []
    var selectedID: TerminalSession.ID?
    private var opened = 0

    var selected: TerminalSession? { sessions.first { $0.id == selectedID } ?? sessions.last }

    func open(host: String) {
        opened += 1
        let session = TerminalSession(host: host, number: opened)
        sessions.append(session)
        selectedID = session.id
    }

    func close(_ session: TerminalSession) {
        session.close()
        let index = sessions.firstIndex { $0.id == session.id }
        sessions.removeAll { $0.id == session.id }
        if selectedID == session.id, let index {
            selectedID = sessions.isEmpty ? nil : sessions[min(index, sessions.count - 1)].id
        }
    }
}
