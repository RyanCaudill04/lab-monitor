import XCTest
@testable import PiMonitor

/// Runs the real collector on the real Pi and decodes it.
/// Opt-in, because it needs SSH access:  PIMON_LIVE=1 swift test --filter Live
final class LiveSnapshotTests: XCTestCase {
    func testLiveCollectorDecodes() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PIMON_LIVE"] == "1", "set PIMON_LIVE=1 to run against the Pi")
        let host = ProcessInfo.processInfo.environment["PIMON_HOST"] ?? "raspberrypi"
        let script = try Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PiMonitor/Resources/collector.py"))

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
        print("LIVE: \(s.containers.count) containers, \(s.tunnels.count) tunnels, \(s.router?.leases.count ?? 0) leases, collector \(s.collectorMs) ms")
        for a in alerts { print("LIVE ALERT [\(a.severity.label)] \(a.title)") }
    }
}
