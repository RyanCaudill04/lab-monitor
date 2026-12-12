import Foundation

/// One definition of "how is this service doing", shared by every screen and the alerts.
extension Service {
    /// The service's containers as they are right now (missing ones are skipped).
    func containerList(in s: Snapshot) -> [Container] {
        containers.compactMap(s.container)
    }

    /// Containers decide, or for an app without any, whether its web interface answers.
    func isRunning(in s: Snapshot) -> Bool {
        let ctrs = containerList(in: s)
        return ctrs.isEmpty ? checks.contains(where: \.ok) : ctrs.contains(where: \.isRunning)
    }

    /// Worst of: its containers (those expected to run), health checks, Minecraft, and tunnel.
    /// An app you stopped from Lab Monitor is just off.
    func level(in s: Snapshot, stopped: [String: Date] = [:]) -> Level {
        if stopped[name] != nil { return .off }
        var levels = containerList(in: s).filter(\.expectedRunning).map(\.level)
        levels += checks.map { $0.ok ? Level.ok : .bad }
        if let mc = minecraft { levels.append(mc.online ? .ok : .bad) }
        if let t = s.tunnel(for: self), t.isRunning { levels.append(t.level) }
        return levels.max() ?? .off
    }

    /// One short line: Minecraft state, failing checks, or how many containers run.
    func summary(in s: Snapshot) -> String {
        if let mc = minecraft {
            return "\(mc.serverState?.capitalized ?? "Unknown"), \(mc.playersOnline ?? 0) of \(mc.playersMax ?? 0) players"
        }
        let failing = checks.filter { !$0.ok }.count
        if failing > 0 { return "\(Fmt.count(failing, "check")) failing" }
        let list = containerList(in: s)
        return "\(list.filter(\.isRunning).count) of \(list.count) running"
    }
}

// MARK: - Apps stopped on purpose

extension Service {
    /// Whether a public site is served by one of its containers: play.example.com by "play".
    func servesSite(_ url: String) -> Bool {
        guard let label = URL(string: url)?.host?.split(separator: ".").first?.lowercased() else { return false }
        return containers.contains { $0.lowercased() == label }
    }
}

extension Snapshot {
    /// Container name -> its app, for apps you stopped from Lab Monitor (`AppSettings.stoppedApps`).
    func containersStoppedOnPurpose(_ stopped: [String: Date]) -> [String: String] {
        var out: [String: String] = [:]
        for svc in services where stopped[svc.name] != nil {
            for name in svc.containers { out[name] = svc.name }
        }
        return out
    }

    /// The stopped-on-purpose app serving a public site, if any.
    func stoppedApp(servingSite url: String, _ stopped: [String: Date]) -> String? {
        services.first { stopped[$0.name] != nil && $0.servesSite(url) }?.name
    }
}
