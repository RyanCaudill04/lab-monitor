import Foundation

/// One definition of "how is this service doing", shared by every screen and the alerts.
extension Service {
    /// The service's containers as they are right now (missing ones are skipped).
    func containerList(in s: Snapshot) -> [Container] {
        containers.compactMap(s.container)
    }

    /// Worst of: its containers (those expected to run), health checks, Minecraft, and tunnel.
    func level(in s: Snapshot) -> Level {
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
