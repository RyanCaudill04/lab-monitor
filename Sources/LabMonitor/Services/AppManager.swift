import Foundation
import Observation

/// Installs and manages apps on the Pi. Installing streams `installer.py` with the recipe;
/// everything else runs the app's own scripts in ~/lab-apps/<id>/.lab (or plain `docker`
/// for containers), then refreshes.
@MainActor
@Observable
final class AppManager {
    private let monitor: Monitor
    /// What's happening to each app right now ("Updating…"), keyed by app id or service name.
    private(set) var busy: [String: String] = [:]
    /// A message to show once, e.g. an error or first-run instructions.
    var notice: Notice?

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    init(monitor: Monitor) { self.monitor = monitor }

    func isBusy(_ key: String) -> String? { busy[key] }

    /// Throws with the installer's output when a step fails, so the install form can show it.
    /// `note` is shown once it's installed (a preset's first-run tip).
    func install(_ recipe: AppRecipe, note: String? = nil) async throws {
        busy[recipe.id] = "Installing…"
        defer { busy[recipe.id] = nil }
        let json = String(decoding: try JSONEncoder().encode(recipe), as: UTF8.self)
        do {
            _ = try await monitor.ssh.run("python3 - \(shellQuote(json))", input: Monitor.installerScript, timeout: 3600)
        } catch {
            await monitor.poll()   // a failed setup still leaves the app installed
            throw error
        }
        await monitor.poll()
        if let note { notice = Notice(title: "\(recipe.name) is installed", message: note) }
    }

    func update(_ service: Service) async {
        guard let id = service.appId else { return }
        await run(id, "Updating…", "cd \(folder(id)) && sh .lab/update.sh 1>&2")
    }

    /// Uses the app's start/stop commands if it has them, otherwise starts or stops its containers.
    /// Stopping an app here mutes its alerts, since it's meant to be down; starting it unmutes them.
    func setRunning(_ service: Service, _ running: Bool) async {
        let command = running ? "start" : "stop"
        let label = running ? "Starting…" : "Stopping…"
        let shell: String
        if let id = service.appId, service.commands.contains(command) {
            shell = "cd \(folder(id)) && sh .lab/\(command).sh 1>&2"
        } else if !service.containers.isEmpty {
            shell = "docker \(command) \(service.containers.map(shellQuote).joined(separator: " ")) 1>&2"
        } else {
            return
        }
        // Mute before stopping, so a poll that lands mid-stop doesn't raise alerts.
        if !running { monitor.settings.stoppedApps[service.name] = Date() }
        let ok = await run(service.appId ?? service.name, label, shell)
        if running == ok { monitor.settings.stoppedApps[service.name] = nil }   // started, or the stop failed
    }

    /// Runs the app's uninstall command, then removes its .lab folder (so it's no longer an app)
    /// or, with `deleteData`, the whole folder. That goes through Docker when it can, because
    /// containers may have written root-owned files.
    func uninstall(_ service: Service, deleteData: Bool) async {
        guard let id = service.appId else { return }
        var command = "cd \(folder(id)) && if [ -s .lab/uninstall.sh ]; then sh .lab/uninstall.sh 1>&2; fi"
        if deleteData {
            command += " && cd .. && { docker run --rm -v \"$HOME/lab-apps:/apps\" alpine rm -rf /apps/\(shellQuote(id)) 1>&2 || rm -rf \(shellQuote(id)); }"
        } else {
            command += " && rm -rf .lab"
        }
        await run(id, "Removing…", command)
    }

    /// Moves an item from a movable folder to the same folder on another drive.
    /// Across drives `mv` copies, then deletes the original, so a failure leaves the original in place.
    /// Marking the usage file old makes the next poll measure again.
    func move(_ item: Storage.Item, to target: Storage.MovableFolder.Location) async {
        await run(item.path, "Moving…", Self.moveCommand(item, to: target), timeout: 6 * 3600)   // big folders on slow drives
    }

    nonisolated static func moveCommand(_ item: Storage.Item, to target: Storage.MovableFolder.Location) -> String {
        let mountCheck = target.mount == "/" ? "" : """
            mountpoint -q \(shellQuote(target.mount)) || { echo \(shellQuote("Nothing is mounted at \(target.mount).")) >&2; exit 1; }

            """
        return """
            set -e
            \(mountCheck)[ ! -e \(shellQuote(target.path + "/" + item.name)) ] || { echo \(shellQuote("\(item.name) already exists in \(target.path).")) >&2; exit 1; }
            mkdir -p \(shellQuote(target.path))
            mv \(shellQuote(item.path)) \(shellQuote(target.path))/ 1>&2
            touch -d @0 "$HOME/.cache/lab-monitor/usage.json" 2>/dev/null || true
            """
    }

    private func folder(_ id: String) -> String { "\"$HOME/lab-apps/\"\(shellQuote(id))" }

    /// Commands send their output to stderr, so a failure's message carries it. Returns whether it worked.
    @discardableResult
    private func run(_ key: String, _ label: String, _ command: String, timeout: TimeInterval = 1800) async -> Bool {
        busy[key] = label
        defer { busy[key] = nil }
        var ok = true
        do {
            _ = try await monitor.ssh.run(command, timeout: timeout)   // image pulls can be slow
        } catch {
            ok = false
            notice = Notice(title: "That didn't work", message: redactSecrets(error.localizedDescription))
        }
        await monitor.poll()
        return ok
    }
}
