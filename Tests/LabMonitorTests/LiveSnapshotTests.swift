import XCTest
@testable import LabMonitor

/// Runs the real collector on the real Pi and decodes it.
/// Opt-in, because it needs SSH access:  LABMON_LIVE=1 swift test --filter Live
final class LiveSnapshotTests: XCTestCase {
    func testLiveCollectorDecodes() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LABMON_LIVE"] == "1", "set LABMON_LIVE=1 to run against the Pi")
        let host = ProcessInfo.processInfo.environment["LABMON_HOST"] ?? "raspberrypi"
        let script = try Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LabMonitor/Resources/collector.py"))

        let data = try await SSHClient(host: host).run("python3 -", input: script, timeout: 30)
        let s = try Snapshot.decode(data)

        XCTAssertTrue(s.errors.isEmpty, "collector errors: \(s.errors)")
        XCTAssertFalse(s.containers.isEmpty)
        XCTAssertNotNil(s.router)
        XCTAssertFalse(s.tunnels.isEmpty)
        // The privacy promise: nothing token-shaped leaves the Pi.
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("eyJ"), "token-shaped string in snapshot")

        let alerts = AlertRules.evaluate(AlertInput(snapshot: s, history: History(), publicChecks: [],
                                                    consecutiveFailures: 0, lastError: nil))
        XCTAssertFalse(s.services.isEmpty)
        print("LIVE: \(s.containers.count) containers, \(s.tunnels.count) tunnels, \(s.router?.leases.count ?? 0) leases, "
              + "\(s.services.map(\.name)) services (file found: \(s.servicesConfig.found)), collector \(s.collectorMs) ms")
        for a in alerts { print("LIVE ALERT [\(a.severity.label)] \(a.title)") }
    }

    /// A refresh during a poll cancels the older one; the app still ends up connected with one snapshot.
    @MainActor
    func testOverlappingPollsCancelTheOlderOne() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LABMON_LIVE"] == "1", "set LABMON_LIVE=1 to run against the Pi")
        let monitor = Monitor(settings: AppSettings())
        async let first: Void = monitor.poll()
        try await Task.sleep(for: .milliseconds(300))
        await monitor.poll()                 // cancels `first` and kills its ssh
        await first
        XCTAssertEqual(monitor.connection, .connected)
        XCTAssertNotNil(monitor.snapshot)
        XCTAssertEqual(monitor.history[Metric.temp].count, 1, "only the newest poll was applied")
    }
}

/// Moves a test folder from the system drive to another drive and back, with the app's own command.
/// Opt-in: LABMON_LIVE=1 LABMON_MOUNT=/mnt/data swift test --filter LiveMoveTests
final class LiveMoveTests: XCTestCase {
    func testMoveBothWays() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["LABMON_LIVE"] == "1", "set LABMON_LIVE=1 to run against the Pi")
        let mount = try XCTUnwrap(env["LABMON_MOUNT"], "set LABMON_MOUNT to a second drive's mount point")
        let ssh = SSHClient(host: env["LABMON_HOST"] ?? "raspberrypi")
        let home = try await ssh.runString("printf %s \"$HOME\"", timeout: 10)
        let here = Storage.MovableFolder.Location(mount: "/", path: home + "/lab-monitor-move-test", exists: true)
        let there = Storage.MovableFolder.Location(mount: mount, path: mount + "/lab-monitor-move-test", exists: false)
        let name = "Item with a 'quote'"
        func item(in loc: Storage.MovableFolder.Location) -> Storage.Item {
            Storage.Item(folder: "~/lab-monitor-move-test", name: name, path: "\(loc.path)/\(name)", mount: loc.mount, bytes: 0)
        }
        func exists(_ path: String) async throws -> Bool {
            try await ssh.runString("[ -e \(shellQuote(path)) ] && echo yes || echo no", timeout: 10).contains("yes")
        }
        _ = try await ssh.runString("mkdir -p \(shellQuote(here.path + "/" + name)) && head -c 1000000 /dev/urandom > \(shellQuote(here.path + "/" + name + "/data"))", timeout: 10)
        defer { Task { _ = try? await ssh.runString("rm -rf \(shellQuote(here.path)) \(shellQuote(there.path))", timeout: 10) } }

        _ = try await ssh.run(AppManager.moveCommand(item(in: here), to: there), timeout: 120)
        let e1 = try await exists(there.path + "/" + name + "/data")
        XCTAssertTrue(e1)
        let e2 = try await exists(here.path + "/" + name)
        XCTAssertFalse(e2)

        _ = try await ssh.runString("mkdir -p \(shellQuote(here.path + "/" + name))", timeout: 10)
        do {
            _ = try await ssh.run(AppManager.moveCommand(item(in: there), to: here), timeout: 120)
            XCTFail("should refuse to overwrite")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("already exists"), error.localizedDescription)
        }
        _ = try await ssh.runString("rmdir \(shellQuote(here.path + "/" + name))", timeout: 10)

        _ = try await ssh.run(AppManager.moveCommand(item(in: there), to: here), timeout: 120)
        let e3 = try await exists(here.path + "/" + name + "/data")
        XCTAssertTrue(e3)
        let e4 = try await exists(there.path + "/" + name)
        XCTAssertFalse(e4)
    }
}
