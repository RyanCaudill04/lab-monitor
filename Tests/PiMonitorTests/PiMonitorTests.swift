import XCTest
@testable import PiMonitor

final class SnapshotTests: XCTestCase {
    func testDecodesCollectorShape() throws {
        let s = try SampleSnapshot.make()
        XCTAssertEqual(s.host.cpuCount, 4)
        XCTAssertEqual(s.containers.count, 2)
        XCTAssertNil(s.containers[1].projectName, "empty compose project should read as nil")
        XCTAssertEqual(s.router?.leases.first?.displayName, "PS5 (Sony)")
        XCTAssertEqual(s.tunnels[0].terminatedLastDay, 3)
        XCTAssertEqual(s.minecraft?.serverState, "sleeping")
    }

    func testTunnelLevels() throws {
        let s = try SampleSnapshot.make()
        XCTAssertEqual(s.tunnels[0].level, .ok)
        XCTAssertTrue(s.tunnels[0].isOutdated)
        XCTAssertEqual(s.tunnels[1].level, .bad)
        XCTAssertTrue(s.tunnels[1].authFailing)
        XCTAssertEqual(s.tunnels[0].metrics?.count5xx, 2)
    }

    func testStoppedContainerWithoutRestartPolicyIsNotAnError() throws {
        let s = try SampleSnapshot.make()
        XCTAssertEqual(s.containers[1].level, .off)
    }
}

final class AlertRulesTests: XCTestCase {
    private func alerts(_ s: Snapshot?, failures: Int = 0) -> [Alert] {
        AlertRules.evaluate(AlertInput(snapshot: s, history: History(), publicChecks: [],
                                       consecutiveFailures: failures, lastError: nil,
                                       now: Date(timeIntervalSince1970: 1796487000)))
    }

    func testSecurityAndCloudflareFindings() throws {
        let ids = Set(alerts(try SampleSnapshot.make()).map(\.id))
        XCTAssertTrue(ids.contains("sec.token.old_tunnel"))
        XCTAssertTrue(ids.contains("cf.auth.cloudflared.service"))
        XCTAssertTrue(ids.contains("cf.outdated.cloudflared"))
        XCTAssertTrue(ids.contains("sys.cgroup"))
        XCTAssertFalse(ids.contains("ctr.down.old_tunnel"), "restart policy 'no' means nobody expects it running")
        XCTAssertFalse(ids.contains(where: { $0.hasPrefix("rt.") }), "healthy router should raise nothing")
    }

    func testUnreachablePi() {
        XCTAssertEqual(alerts(nil, failures: 2).first?.id, "conn.down")
        XCTAssertTrue(alerts(nil, failures: 1).isEmpty)
    }

    func testTrafficSpike() throws {
        var h = History()
        let now = Date(timeIntervalSince1970: 1796487000)
        for i in stride(from: 1800, to: 120, by: -10) {            // calm baseline: 10 req/min
            h.record(Metric.tunnelReq("cloudflared"), 10, at: now.addingTimeInterval(-Double(i)))
        }
        for i in stride(from: 110, through: 0, by: -10) {           // last 2 minutes: 200 req/min
            h.record(Metric.tunnelReq("cloudflared"), 200, at: now.addingTimeInterval(-Double(i)))
        }
        let out = AlertRules.evaluate(AlertInput(snapshot: try SampleSnapshot.make(), history: h, publicChecks: [],
                                                 consecutiveFailures: 0, lastError: nil, now: now))
        XCTAssertTrue(out.contains { $0.id == "cf.spike.cloudflared" })
    }
}

final class FormatTests: XCTestCase {
    func testRate() {
        XCTAssertEqual(Fmt.rate(125_000), "1.0 Mb/s")
        XCTAssertEqual(Fmt.rate(100), "800 b/s")
    }
    func testDuration() {
        XCTAssertEqual(Fmt.duration(400_000), "4d 15h")
        XCTAssertEqual(Fmt.duration(2_950_000), "4w 6d 3h")
    }
    func testRedaction() {
        let line = "tunnel run --token eyJhIjoiZmFrZS1hY2NvdW50LWZvci10ZXN0cyJ9"  // fake: {"a":"fake-account-for-tests"}
        XCTAssertFalse(redactSecrets(line).contains("eyJ"))
        XCTAssertEqual(redactSecrets("API_KEY=abc123"), "API_KEY=<redacted>")
    }
}

@MainActor
final class MenuBarIconTests: XCTestCase {
    func testGlyphsAreTemplatesAtMenuBarSize() {
        for state in [MenuBarIcon.State.normal, .attention, .offline] {
            let image = MenuBarIcon.image(state)
            XCTAssertTrue(image.isTemplate, "menu bar glyphs must be templates so macOS can tint them")
            XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
        }
    }
}

/// 🧩 Exercise tests: skipped until you implement ThrottleFlags.describe.
final class ThrottleFlagsTests: XCTestCase {
    func testDecodesCurrentAndHistoricFlags() throws {
        try XCTSkipIf(ThrottleFlags.describe(0x1).isEmpty, "ThrottleFlags exercise not done yet (see README)")
        XCTAssertEqual(ThrottleFlags.describe(0), [])
        XCTAssertEqual(ThrottleFlags.describe(0x50005).count, 4)
        XCTAssertEqual(ThrottleFlags.describe(0x80000).count, 1)
        XCTAssertEqual(ThrottleFlags.describe(0xF000F).count, 8)
    }

    func testHelpers() {
        XCTAssertTrue(ThrottleFlags.isActive(0x4))
        XCTAssertFalse(ThrottleFlags.isActive(0x40000))
        XCTAssertTrue(ThrottleFlags.happenedSinceBoot(0x40000))
    }
}
