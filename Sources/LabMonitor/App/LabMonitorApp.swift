import SwiftUI

@main
struct LabMonitorApp: App {
    @State private var settings: AppSettings
    @State private var monitor: Monitor
    /// Terminal tabs live here, so they stay open while you switch screens.
    @State private var terminals = TerminalStore()
    @State private var apps: AppManager
    @State private var forwarder = PortForwarder()
    @State private var uploader: MediaUploader

    init() {
        let s = AppSettings()
        _settings = State(initialValue: s)
        let m = Monitor(settings: s)
        _monitor = State(initialValue: m)
        _apps = State(initialValue: AppManager(monitor: m))
        _uploader = State(initialValue: MediaUploader(monitor: m))
        if let dir = SnapshotExporter.requestedDirectory {
            Task { @MainActor in await SnapshotExporter.run(monitor: m, settings: s, terminals: TerminalStore(), apps: AppManager(monitor: m), to: dir) }
        }
    }

    var body: some Scene {
        // Direction A: the full "lab console" window
        Window("Lab Monitor", id: "main") {
            ContentView()
                .environment(monitor)
                .environment(settings)
                .environment(terminals)
                .environment(apps)
                .environment(forwarder)
                .environment(uploader)
                .frame(minWidth: 980, minHeight: 640)
                .task { monitor.start() }
        }
        .defaultSize(width: 1280, height: 860)
        .windowStyle(.hiddenTitleBar)   // no title bar: traffic lights float over the sidebar
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh Now") { monitor.refreshNow() }
                    .keyboardShortcut("r")
            }
        }

        // Direction B: always-there menu bar companion
        MenuBarExtra {
            MenuBarView()
                .environment(monitor)
                .environment(settings)
                .task { monitor.start() }
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(monitor)
                .environment(settings)
        }
    }
}

struct MenuBarLabel: View {
    var monitor: Monitor
    var body: some View {
        let temp = monitor.snapshot.map { String(format: "%.0f°", $0.host.tempC) } ?? "–"
        HStack(spacing: 3) {
            Image(nsImage: MenuBarIcon.image(iconState))
            Text(temp)
        }
    }

    private var iconState: MenuBarIcon.State {
        if case .failed = monitor.connection { return .offline }
        return monitor.worstLevel >= .warn ? .attention : .normal
    }
}
