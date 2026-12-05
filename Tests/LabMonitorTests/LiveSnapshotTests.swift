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
