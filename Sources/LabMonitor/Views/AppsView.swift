import SwiftUI

/// Your apps as tiles. Clicking one opens it in your browser through an SSH tunnel.
/// Below them, presets and a custom app you can install on the Pi.
struct AppsView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppManager.self) private var apps
    @State private var request: InstallRequest?

    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 14)]

    var body: some View {
        if let s = monitor.snapshot {
            let installed = Set(s.services.compactMap(\.appId))
            let presets = AppPresets.all.filter { !installed.contains($0.id) }
            @Bindable var apps = apps

            Page(title: "Apps", subtitle: subtitle(s)) {
                let issues = monitor.alerts(in: .services)
                if !issues.isEmpty {
                    Card("Needs attention") {
                        VStack(alignment: .leading, spacing: 6) { ForEach(issues) { AlertRow(alert: $0) } }
                    }
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(s.services) { AppTile(service: $0, snapshot: s) }
                }
                Text("Add apps").font(Theme.panelTitle).padding(.top, 6)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(presets, id: \.id) { preset in AddAppTile(preset: preset) { request = InstallRequest(preset: preset) } }
                    AddAppTile(preset: nil) { request = InstallRequest(preset: nil) }
                }
            }
            .sheet(item: $request) { InstallSheet(preset: $0.preset, taken: installed) }
            .alert(apps.notice?.title ?? "", isPresented: Binding(
                get: { apps.notice != nil }, set: { if !$0 { apps.notice = nil } })) {
                Button("OK") {}
            } message: { Text(apps.notice?.message ?? "") }
        }
    }

    private func subtitle(_ s: Snapshot) -> String {
        if let error = s.servicesConfig.error { return "services.toml couldn't be read: \(error)" }
        return "\(Fmt.count(s.services.count, "app")) on the Pi. Click one to open it."
    }
}

/// One app. The whole tile opens its web interface; the ••• menu manages it.
private struct AppTile: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppManager.self) private var apps
    @Environment(PortForwarder.self) private var forwarder
    var service: Service
    var snapshot: Snapshot
    @State private var removing = false
    @State private var openError: String?

    /// Containers decide, or for an app without any, whether its web interface answers.
    private var running: Bool {
        let ctrs = service.containerList(in: snapshot)
        return ctrs.isEmpty ? service.checks.contains(where: \.ok) : ctrs.contains(where: \.isRunning)
    }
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
                        StatusDot(level: service.level(in: snapshot), size: 7)
                        Text(footer).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .padding(16)
                .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .opacity(busy == nil ? 1 : 0.6)
            }
            .buttonStyle(.plain)
            .disabled(service.webPort == nil || busy != nil)
            .help(service.webPort == nil ? "This app has no web interface" : "Open \(service.name) in your browser")

            HStack(spacing: 6) {
                if busy != nil { ProgressView().controlSize(.small) }
                menu.disabled(busy != nil)
            }
            .padding(12)
        }
        .confirmationDialog("Uninstall \(service.name)?", isPresented: $removing) {
            Button("Uninstall, keep its data") { Task { await apps.uninstall(service, deleteData: false) } }
            Button("Uninstall and delete its data", role: .destructive) { Task { await apps.uninstall(service, deleteData: true) } }
        } message: {
            Text("Runs its uninstall command. Its folder ~/lab-apps/\(service.appId ?? "") can be kept for a reinstall, or deleted for good.")
        }
        .alert("Couldn't open \(service.name)", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
            Button("OK") {}
        } message: { Text(openError ?? "") }
    }

    private var menu: some View {
        Menu {
            if service.webPort != nil { Button("Open in Browser", action: open) }
            if canStartStop {
                Button(running ? "Stop" : "Start") { Task { await apps.setRunning(service, !running) } }
            }
            if service.appId != nil {
                Divider()
                if service.commands.contains("update") { Button("Update") { Task { await apps.update(service) } } }
                Button("Uninstall…", role: .destructive) { removing = true }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 16))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(service.name) actions")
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
            catch { openError = error.localizedDescription }
        }
    }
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
                    ProgressView().controlSize(.small)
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
