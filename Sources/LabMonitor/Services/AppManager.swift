import Foundation
import Observation

/// Installs, updates, starts, stops and removes apps on the Pi. Every action is one
/// visible `docker` / `docker compose` command over SSH, then a refresh.
@MainActor
@Observable
final class AppManager {
    private let monitor: Monitor
    /// What's happening to each app right now ("Installing…"), keyed by app or service name.
    private(set) var busy: [String: String] = [:]
    /// A message to show once, e.g. an error or first-run instructions.
    var notice: Notice?

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    init(monitor: Monitor) { self.monitor = monitor }

    func install(_ app: CatalogApp) async {
        let folders = ([app.folder] + app.extraFolders).map { "\"\($0)\"" }.joined(separator: " ")
        let command = "mkdir -p \(folders) && cat > \"\(app.folder)/compose.yaml\" && cd \"\(app.folder)\" && docker compose up -d --quiet-pull 2>&1"
        if await run(app.id, "Installing…", command, input: Data(app.compose.utf8)) {
            notice = Notice(title: "\(app.name) is installed", message: app.firstRun)
        }
    }

    /// Pulls the newest image and recreates the app (also applies edits to its compose.yaml).
    func update(_ app: CatalogApp) async {
        _ = await run(app.id, "Updating…", "cd \"\(app.folder)\" && docker compose pull --quiet && docker compose up -d 2>&1")
    }

    /// Stops and removes the app's containers. With `deleteData`, its folder goes too.
    /// The folder is removed through Docker because containers may have written root-owned files.
    func uninstall(_ app: CatalogApp, deleteData: Bool) async {
        var command = "cd \"\(app.folder)\" && docker compose down 2>&1"
        if deleteData {
            command += " && docker run --rm -v \"$HOME/lab-apps:/apps\" alpine rm -rf \"/apps/\(app.id)\""
        }
        _ = await run(app.id, "Removing…", command)
    }

    func setRunning(_ service: Service, _ running: Bool) async {
        guard !service.containers.isEmpty else { return }
        let names = service.containers.map(shellQuote).joined(separator: " ")
        _ = await run(service.name, running ? "Starting…" : "Stopping…", "docker \(running ? "start" : "stop") \(names) 2>&1")
    }

    func isBusy(_ key: String) -> String? { busy[key] }

    @discardableResult
    private func run(_ key: String, _ label: String, _ command: String, input: Data? = nil) async -> Bool {
        busy[key] = label
        defer { busy[key] = nil }
        do {
            _ = try await monitor.ssh.run(command, input: input, timeout: 900)   // image pulls can be slow
            await monitor.poll()
            return true
        } catch {
            notice = Notice(title: "That didn't work", message: redactSecrets(error.localizedDescription))
            return false
        }
    }
}
