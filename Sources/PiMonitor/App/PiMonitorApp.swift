import SwiftUI

@main
struct PiMonitorApp: App {
    @State private var settings: AppSettings
    @State private var monitor: Monitor

    init() {
        let s = AppSettings()
        _settings = State(initialValue: s)
        let m = Monitor(settings: s)
        _monitor = State(initialValue: m)
        if let dir = SnapshotExporter.requestedDirectory {
            Task { @MainActor in await SnapshotExporter.run(monitor: m, settings: s, to: dir) }
        }
    }

    var body: some Scene {
        // Direction A: the full "lab console" window
        Window("Pi Monitor", id: "main") {
            ContentView()
                .environment(monitor)
                .environment(settings)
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
