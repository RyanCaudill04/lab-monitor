import SwiftUI

/// Your apps as tiles. Clicking one opens it in your browser through an SSH tunnel.
/// Below them, presets and a custom app you can install on the Pi. Media apps (Jellyfin,
/// Transmission) also take dropped files and torrents, through Add Media.
struct AppsView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppManager.self) private var apps
    @State private var request: InstallRequest?
    @State private var media: MediaRequest?

    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 14)]

    var body: some View {
        if let s = monitor.snapshot {
            let installed = Set(s.services.compactMap(\.appId))
            let presets = AppPresets.all.filter { !installed.contains($0.id) }

            Page(title: "Apps", subtitle: subtitle(s)) {
                let issues = monitor.alerts(in: .services)
                if !issues.isEmpty {
                    Card("Needs attention") {
                        VStack(alignment: .leading, spacing: 6) { ForEach(issues) { AlertRow(alert: $0) } }
                    }
                }
                let (active, stopped) = split(s)
                if !active.isEmpty {
                    if !stopped.isEmpty { Text("Active").font(Theme.panelTitle) }
                    tiles(active, in: s)
                }
                if !stopped.isEmpty {
                    Text("Inactive").font(Theme.panelTitle).padding(.top, active.isEmpty ? 0 : 6)
                    tiles(stopped, in: s)
                }
                Text("Add apps").font(Theme.panelTitle).padding(.top, 6)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(presets, id: \.id) { preset in AddAppTile(preset: preset) { request = InstallRequest(preset: preset) } }
                    AddAppTile(preset: nil) { request = InstallRequest(preset: nil) }
                }
            }
            .sheet(item: $request) { InstallSheet(preset: $0.preset, taken: installed) }
            .sheet(item: $media) { m in
                AddMediaSheet(dropped: m.items,
                              transmissionPort: s.services.first { $0.appId == "transmission" }?.webPort) {
                    // Let this sheet close before the install sheet opens.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { request = InstallRequest(preset: AppPresets.transmission) }
                }
            }
        }
    }

    /// Running apps first; stopped ones (by you, or not running at all) in their own section.
    private func split(_ s: Snapshot) -> (active: [Service], stopped: [Service]) {
        let stopped = { (svc: Service) in monitor.settings.stoppedApps[svc.name] != nil || !svc.isRunning(in: s) }
        return (s.services.filter { !stopped($0) }, s.services.filter(stopped))
    }

    private func tiles(_ services: [Service], in s: Snapshot) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(services) { service in
                AppTile(service: service, snapshot: s,
                        addMedia: MediaRequest.apps.contains(service.appId ?? "") ? { media = MediaRequest(items: $0) } : nil)
            }
        }
    }

    private func subtitle(_ s: Snapshot) -> String {
        if let error = s.servicesConfig.error { return "services.toml couldn't be read: \(error)" }
        let stopped = split(s).stopped.count
        return "\(Fmt.count(s.services.count, "app")) on the Pi\(stopped > 0 ? ", \(stopped) inactive" : ""). Click one to open it."
    }
}

/// One app. The whole tile opens its web interface; the ••• menu manages it.
private struct AppTile: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppManager.self) private var apps
    @Environment(PortForwarder.self) private var forwarder
    var service: Service
    var snapshot: Snapshot
    /// Set for media apps: opens Add Media, with any files dropped on the tile.
    var addMedia: (([URL]) -> Void)?
    @State private var dropTargeted = false

    private var running: Bool { service.isRunning(in: snapshot) }
    private var canStartStop: Bool {
        !service.containers.isEmpty || service.commands.contains("start") || service.commands.contains("stop")
    }

    var body: some View {
        let busy = apps.isBusy(service.appId ?? service.name)
        ZStack(alignment: .topTrailing) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 10) {
                    IconTile(symbol: symbol, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(service.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Text(busy ?? service.summary(in: snapshot)).font(Theme.label).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        StatusDot(level: service.level(in: snapshot, stopped: monitor.settings.stoppedApps), size: 7)
                        Text(footer).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .padding(16)
                .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .opacity(busy == nil ? 1 : 0.6)
            }
            .buttonStyle(.pressable)
            .disabled(service.webPort == nil || busy != nil)
            .help(service.webPort == nil ? "This app has no web interface" : "Open \(service.name) in your browser")

            HStack(spacing: 6) {
                if busy != nil { Spinner(size: 13) }
                menu.disabled(busy != nil)
            }
            .padding(12)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .overlay(Label("Add to the Pi", systemImage: "arrow.down.doc").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent))
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let addMedia, !urls.isEmpty else { return false }
            addMedia(urls)
            return true
        } isTargeted: { dropTargeted = addMedia != nil && $0 }
    }

    private var menu: some View {
        DropMenu(items: menuItems) {
            Image(systemName: "ellipsis")
        }
        .buttonStyle(.icon)
        .accessibilityLabel("\(service.name) actions")
    }

    private var menuItems: [MenuItem] {
        var items: [MenuItem] = []
        if service.webPort != nil { items.append(MenuItem("Open in Browser", symbol: "safari", action: open)) }
        if let addMedia { items.append(MenuItem("Add Media…", symbol: "plus.rectangle.on.folder") { addMedia([]) }) }
        if canStartStop {
            items.append(MenuItem(running ? "Stop" : "Start", symbol: running ? "stop.fill" : "play.fill") {
                Task { await apps.setRunning(service, !running) }
            })
        }
        if service.appId != nil {
            items.append(.divider)
            if service.commands.contains("update") {
                items.append(MenuItem("Update", symbol: "arrow.down.circle") { Task { await apps.update(service) } })
            }
            items.append(MenuItem("Uninstall…", symbol: "trash", destructive: true, action: confirmUninstall))
        }
        return items
    }

    private func confirmUninstall() {
        Dialogs.shared.show(LabDialog(
            title: "Uninstall \(service.name)?",
            message: "Runs its uninstall command. Its folder ~/lab-apps/\(service.appId ?? "") can be kept for a reinstall, or deleted for good.",
            symbol: "trash",
            buttons: [
                .cancel,
                DialogButton("Uninstall, keep its data") { _ in Task { await apps.uninstall(service, deleteData: false) } },
                DialogButton("Uninstall and delete its data", role: .destructive) { _ in Task { await apps.uninstall(service, deleteData: true) } },
            ]))
    }

    private var symbol: String {
        if let symbol = service.symbol { return symbol }
        if service.minecraft != nil { return "gamecontroller.fill" }
        return service.webPort != nil ? "globe" : "square.stack.3d.up.fill"
    }

    private var footer: String {
        if let port = service.webPort { return "localhost:\(port) via SSH" }
        return service.isDiscovered ? "No web interface found" : "No web interface"
    }

    private func open() {
        guard let port = service.webPort else { return }
        Task {
            do { try await forwarder.open(remotePort: port, host: monitor.settings.sshHost) }
            catch { Dialogs.shared.alert("Couldn't open \(service.name)", error.localizedDescription) }
        }
    }
}

/// Opening Add Media, with whatever was dropped on a media app's tile.
private struct MediaRequest: Identifiable {
    /// Apps whose tiles open Add Media.
    static let apps: Set<String> = ["jellyfin", "transmission"]
    let id = UUID()
    let items: [URL]
}

/// Opening the install sheet, for a preset or (with none) a custom app.
private struct InstallRequest: Identifiable {
    let id = UUID()
    let preset: AppDraft?
}

/// A preset that isn't installed yet, or (with no preset) the tile for a custom app.
private struct AddAppTile: View {
    @Environment(AppManager.self) private var apps
    var preset: AppDraft?
    var install: () -> Void

    var body: some View {
        let busy = preset.flatMap { apps.isBusy($0.id) }
        VStack(alignment: .leading, spacing: 10) {
            IconTile(symbol: preset?.symbol ?? "plus", size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(preset?.name ?? "Custom app").font(.system(size: 16, weight: .semibold))
                Text(preset?.summary ?? "A container, a Git repo, or anything with your own setup commands.")
                    .font(Theme.label).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack {
                if let memory = preset?.memory {
                    Text("Uses \(memory)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let busy {
                    Spinner(size: 12)
                    Text(busy).font(.caption)
                } else {
                    Button(preset == nil ? "Set Up…" : "Install…", action: install).buttonStyle(.action)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .padding(16)
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
    }
}
