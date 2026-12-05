import SwiftUI

/// Your apps as tiles. Clicking one opens it in your browser through an SSH tunnel.
/// Below them, catalog apps you can install on the Pi in one click.
struct AppsView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppManager.self) private var apps
    @State private var installing: CatalogApp?

    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 14)]

    var body: some View {
        if let s = monitor.snapshot {
            let installed = Set(s.services.compactMap(\.appId))
            let available = AppCatalog.all.filter { !installed.contains($0.id) }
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
                if !available.isEmpty {
                    Text("Add apps").font(Theme.panelTitle).padding(.top, 6)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        ForEach(available) { app in CatalogTile(app: app) { installing = app } }
                    }
                }
            }
            .confirmationDialog(installing.map { "Install \($0.name)?" } ?? "", isPresented: Binding(
                get: { installing != nil }, set: { if !$0 { installing = nil } }), presenting: installing) { app in
                Button("Install") { Task { await self.apps.install(app) } }
            } message: { app in
                Text("Runs on your Pi in ~/lab-apps/\(app.id), using \(app.memory) of memory. It's only reachable from this Mac, through Lab Monitor.")
            }
            .alert(apps.notice?.title ?? "", isPresented: Binding(
                get: { apps.notice != nil }, set: { if !$0 { apps.notice = nil } })) {
                Button("OK") {}
            } message: { Text(apps.notice?.message ?? "") }
        }
    }

    private func subtitle(_ s: Snapshot) -> String {
        if let error = s.servicesConfig.error { return "services.toml couldn't be read: \(error)" }
        let n = s.services.count
        return "\(Fmt.count(n, "app")) on the Pi. Click one to open it."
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

    private var catalog: CatalogApp? { AppCatalog.app(service.appId) }
    private var name: String { catalog?.name ?? service.name }
    private var running: Bool { service.containerList(in: snapshot).contains(where: \.isRunning) }

    var body: some View {
        let busy = apps.isBusy(service.appId ?? service.name) ?? apps.isBusy(service.name)
        ZStack(alignment: .topTrailing) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 10) {
                    IconTile(symbol: symbol, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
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
            .help(service.webPort == nil ? "This app has no web interface" : "Open \(name) in your browser")

            HStack(spacing: 6) {
                if busy != nil { ProgressView().controlSize(.small) }
                menu
            }
            .padding(12)
        }
        .confirmationDialog("Uninstall \(name)?", isPresented: $removing) {
            if let app = catalog {
                Button("Uninstall, keep its data") { Task { await apps.uninstall(app, deleteData: false) } }
                Button("Uninstall and delete its data", role: .destructive) { Task { await apps.uninstall(app, deleteData: true) } }
            }
        } message: {
            Text("Its data in ~/lab-apps/\(service.appId ?? "") can be kept for a reinstall, or deleted for good.")
        }
        .alert("Couldn't open \(name)", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
            Button("OK") {}
        } message: { Text(openError ?? "") }
    }

    private var menu: some View {
        Menu {
            if service.webPort != nil { Button("Open in Browser", action: open) }
            if !service.containers.isEmpty {
                Button(running ? "Stop" : "Start") { Task { await apps.setRunning(service, !running) } }
            }
            if let app = catalog {
                Divider()
                Button("Update") { Task { await apps.update(app) } }
                Button("Uninstall…", role: .destructive) { removing = true }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 16))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(name) actions")
    }

    private var symbol: String {
        if let app = catalog { return app.symbol }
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

/// A catalog app that isn't installed yet.
private struct CatalogTile: View {
    @Environment(AppManager.self) private var apps
    var app: CatalogApp
    var install: () -> Void

    var body: some View {
        let busy = apps.isBusy(app.id)
        VStack(alignment: .leading, spacing: 10) {
            IconTile(symbol: app.symbol, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.system(size: 16, weight: .semibold))
                Text(app.summary).font(Theme.label).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack {
                Text("Uses \(app.memory)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let busy {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.caption)
                } else {
                    Button("Install", action: install).buttonStyle(.borderedProminent).controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .padding(16)
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
    }
}
