import XCTest
@testable import LabMonitor

final class SnapshotTests: XCTestCase {
    func testDecodesCollectorShape() throws {
        let s = try SampleSnapshot.make()
        XCTAssertEqual(s.host.cpuCount, 4)
        XCTAssertEqual(s.containers.count, 2)
        XCTAssertNil(s.containers[1].projectName, "empty compose project should read as nil")
        XCTAssertEqual(s.router?.leases.first?.displayName, "PS5")
        XCTAssertEqual(s.tunnels[0].terminatedLastDay, 3)
        XCTAssertEqual(s.services.first { $0.minecraft != nil }?.minecraft?.serverState, "sleeping")
        XCTAssertEqual(s.containersByProject.map(\.project), ["No project", "pi-router"])
        XCTAssertEqual(s.host.shortModel, "Raspberry Pi 5")
    }

    func testTailscaleRoute() throws {
        let ts = try XCTUnwrap(try SampleSnapshot.make().tailscale)
        XCTAssertEqual(ts.route, .direct(endpoint: "192.168.1.46:41641"))
        XCTAssertNil(ts.keyExpiryDate, "null key_expiry means expiry is off")
        XCTAssertFalse(ts.keyExpiresSoon())

        func decode(_ peer: String, expiry: String = "null") throws -> Tailscale {
            let json = #"{"name": "raspberrypi", "ip": "100.64.0.2", "tailnet": "t.ts.net", "key_expiry": \#(expiry), "client_ip": "100.64.0.1", "peer": \#(peer)}"#
            let d = JSONDecoder()
            d.keyDecodingStrategy = .convertFromSnakeCase
            return try d.decode(Tailscale.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode(#"{"name": "mac", "ip": "100.64.0.1", "endpoint": null, "relay": "mia"}"#).route, .relayed(region: "mia"))
        XCTAssertEqual(try decode("null").route, .local)
        let soon = Date().addingTimeInterval(7 * 86_400).timeIntervalSince1970
        XCTAssertTrue(try decode("null", expiry: "\(soon)").keyExpiresSoon())
    }

    func testSchemaMismatchIsAClearError() {
        let old = Data(SampleSnapshot.json.replacingOccurrences(of: "\"schema\": \(Snapshot.expectedSchema)", with: "\"schema\": 1").utf8)
        XCTAssertThrowsError(try Snapshot.decode(old)) { error in
            XCTAssertTrue(error.localizedDescription.contains("format 1"), error.localizedDescription)
        }
    }

    func testServiceStatus() throws {
        let s = try SampleSnapshot.make()
        let mc = s.services[1]
        XCTAssertEqual(s.tunnel(for: mc)?.name, "cloudflared", "tunnel named in services.toml")
        XCTAssertEqual(mc.level(in: s), .bad, "a failing health check makes the service bad")
        XCTAssertEqual(mc.summary(in: s), "Sleeping, 0 of 20 players")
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
    private func alerts(_ s: Snapshot?, failures: Int = 0, config: AlertConfig = AlertConfig()) -> [Alert] {
        AlertRules.evaluate(AlertInput(snapshot: s, history: History(), publicChecks: [],
                                       consecutiveFailures: failures, lastError: nil, config: config,
                                       now: Date(timeIntervalSince1970: 1796487000)))
    }

    func testTurnedOffChecksRaiseNothing() throws {
        let s = try SampleSnapshot.make()
        let config = AlertConfig(disabled: [AlertRule.tokenInArgs.rawValue, AlertRule.memoryCgroup.rawValue])
        let ids = Set(alerts(s, config: config).map(\.id))
        XCTAssertFalse(ids.contains("sec.token.old_tunnel"))
        XCTAssertFalse(ids.contains("sys.cgroup"))
        XCTAssertTrue(ids.contains("cf.outdated.cloudflared"), "other checks still run")
    }

    func testThresholdsComeFromSettings() throws {
        let s = try SampleSnapshot.make()
        let cool = AlertConfig(thresholds: [AlertRule.temperature.rawValue: 40])
        XCTAssertTrue(alerts(s, config: cool).contains { $0.id == "sys.temp" }, "\(s.host.tempC) °C is above 40")
        XCTAssertFalse(alerts(s).contains { $0.id == "sys.temp" })
        let patient = AlertConfig(thresholds: [AlertRule.unreachable.rawValue: 5])
        XCTAssertTrue(alerts(nil, failures: 4, config: patient).isEmpty)
        XCTAssertEqual(alerts(nil, failures: 5, config: patient).first?.id, "conn.down")
    }

    func testEachDriveIsCheckedForSpace() throws {
        let s = try SampleSnapshot.make()
        XCTAssertFalse(alerts(s).contains { $0.rule == .disk }, "both drives have plenty free")
        let strict = AlertConfig(thresholds: [AlertRule.disk.rawValue: 99])   // SSD 95.6% free, SD card 99.8%
        let ids = Set(alerts(s, config: strict).map(\.id))
        XCTAssertTrue(ids.contains("sys.disk./"))
        XCTAssertFalse(ids.contains("sys.disk./mnt/data"))
        XCTAssertFalse(ids.contains("sys.disk./boot/firmware"), "small boot partitions don't count")
    }

    func testOldMinecraftBackupIsNotAnAlert() throws {
        let s = try SampleSnapshot.make()
        let later = AlertRules.evaluate(AlertInput(snapshot: s, history: History(), publicChecks: [],
                                                   consecutiveFailures: 0, lastError: nil,
                                                   now: Date(timeIntervalSince1970: 1796467002 + 30 * 86400)))
        XCTAssertFalse(later.contains { $0.id.hasPrefix("svc.mc.backup") })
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

    func testServiceAlertsUseServiceNames() throws {
        let ids = Set(alerts(try SampleSnapshot.make()).map(\.id))
        XCTAssertTrue(ids.contains("svc.http.http://127.0.0.1:8081/healthz"))
        XCTAssertFalse(ids.contains("svc.config"), "services.toml read fine")
    }

    func testAppStoppedOnPurposeRaisesNothing() throws {
        let s = try SampleSnapshot.make()
        let down = { (url: String) in PublicCheck(url: url, status: 502, latencyMs: nil, cfRay: nil, error: nil, checkedAt: Date()) }
        let checks = [down("https://mc-server.example.com"), down("https://blog.example.com")]
        func ids(stopped: Set<String>) -> Set<String> {
            Set(AlertRules.evaluate(AlertInput(snapshot: s, history: History(), publicChecks: checks, consecutiveFailures: 0,
                                               lastError: nil, stoppedApps: stopped, now: Date(timeIntervalSince1970: 1796487000))).map(\.id))
        }
        let normal = ids(stopped: [])
        XCTAssertTrue(normal.contains("svc.http.http://127.0.0.1:8081/healthz"))
        XCTAssertTrue(normal.contains("pub.https://mc-server.example.com"))

        let quiet = ids(stopped: ["Minecraft"])
        XCTAssertFalse(quiet.contains("svc.http.http://127.0.0.1:8081/healthz"), "its own check")
        XCTAssertFalse(quiet.contains("pub.https://mc-server.example.com"), "a site named after one of its containers")
        XCTAssertTrue(quiet.contains("pub.https://blog.example.com"), "other sites still alert")
        XCTAssertTrue(quiet.contains("sec.token.old_tunnel"), "other findings still alert")
        XCTAssertEqual(s.services.first { $0.name == "Minecraft" }?.level(in: s, stopped: ["Minecraft": Date()]), .off)
        XCTAssertEqual(s.containersStoppedOnPurpose(["Minecraft": Date()]), ["mc-server": "Minecraft"])
        XCTAssertEqual(s.stoppedApp(servingSite: "https://mc-server.example.com", ["Minecraft": Date()]), "Minecraft")
        XCTAssertNil(s.stoppedApp(servingSite: "https://mc-server.example.com", [:]), "only while it's stopped on purpose")
    }

    func testStoppedAppsUnmuteWhenRunningAgainOrGone() throws {
        // "Web app" points at the running pi-router container here, so it counts as running.
        let json = SampleSnapshot.json.replacingOccurrences(of: #""containers": ["webapp-api-1"]"#, with: #""containers": ["pi-router"]"#)
        let s = try Snapshot.decode(Data(json.utf8))
        let now = Date()
        let old = now.addingTimeInterval(-600)
        let kept = AlertRules.stillStopped(["Web app": old, "Minecraft": old, "Gone": old], in: s, now: now)
        XCTAssertEqual(Set(kept.keys), ["Minecraft"], "running again and missing apps are unmuted")
        XCTAssertEqual(Set(AlertRules.stillStopped(["Web app": now], in: s, now: now).keys), ["Web app"],
                       "a poll from just before the stop doesn't unmute it")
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

final class StorageTests: XCTestCase {
    func testDrivesAndMedia() throws {
        let storage = try SampleSnapshot.make().storage
        XCTAssertEqual(storage.drives.map(\.kind), ["SSD", "SD card"])
        XCTAssertEqual(storage.drive(holding: "/mnt/data")?.symbol, "sdcard.fill")
        let root = try XCTUnwrap(storage.drives[0].partitions.last)
        XCTAssertEqual(root.used, 21_000_000_000)
        XCTAssertEqual(try XCTUnwrap(root.usedFraction), 0.0436, accuracy: 0.001, "like df: used / (used + free)")
        XCTAssertEqual(storage.usage?.items.map(\.mount), ["/", "/mnt/data"])
        XCTAssertEqual(storage.movable.first?.locations.map(\.path), ["/home/pi/media/Movies", "/mnt/data/media/Movies"])
    }

    func testMoveChecksTheDriveAndNeverOverwrites() {
        let item = Storage.Item(folder: "~/media/Movies", name: "Film's Title", path: "/home/pi/media/Movies/Film's Title", mount: "/", bytes: 1)
        let toData = AppManager.moveCommand(item, to: .init(mount: "/mnt/data", path: "/mnt/data/media/Movies", exists: false))
        XCTAssertTrue(toData.contains("mountpoint -q '/mnt/data'"))
        XCTAssertTrue(toData.contains("[ ! -e '/mnt/data/media/Movies/Film'\\''s Title' ]"), toData)
        let toRoot = AppManager.moveCommand(item, to: .init(mount: "/", path: "/home/pi/media/Movies", exists: true))
        XCTAssertFalse(toRoot.contains("mountpoint"), "/ is always mounted")
    }
}

final class FormatTests: XCTestCase {
    func testCountAndRateParts() {
        XCTAssertEqual(Fmt.count(1, "device"), "1 device")
        XCTAssertEqual(Fmt.count(3, "device"), "3 devices")
        XCTAssertEqual(Fmt.rateParts(125_000).value, "1.0")
        XCTAssertEqual(Fmt.rateParts(125_000).unit, "Mb/s")
    }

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

final class RateTrackerTests: XCTestCase {
    /// The sample snapshot moved forward in time with bigger counters.
    private func later(by seconds: Double, rxBytes: Int64) throws -> Snapshot {
        var json = SampleSnapshot.json
            .replacingOccurrences(of: "\"t\": 1796487000.0", with: "\"t\": \(1796487000.0 + seconds)")
            .replacingOccurrences(of: "[[1000, 900]", with: "[[2000, 1700]")       // 1000 jiffies, 800 idle -> 20 %
        json = json.replacingOccurrences(of: "\"rx_bytes\": 1000", with: "\"rx_bytes\": \(rxBytes)")
        return try Snapshot.decode(Data(json.utf8))
    }

    func testRatesFromTwoSnapshots() throws {
        var tracker = RateTracker()
        XCTAssertTrue(tracker.ingest(try SampleSnapshot.make()))
        XCTAssertNil(tracker.cpuPercent, "CPU needs two snapshots")
        XCTAssertTrue(tracker.ingest(try later(by: 5, rxBytes: 6000)))
        XCTAssertEqual(tracker.cpuPercent ?? 0, 20, accuracy: 0.01)
        XCTAssertEqual(tracker.rates["eth0"]?.rx ?? 0, 1000, accuracy: 0.01, "5000 bytes over 5 s")
        XCTAssertEqual(tracker.history.last(Metric.lanUp) ?? 0, 1000, accuracy: 0.01)
    }

    func testOlderSnapshotIsIgnored() throws {
        var tracker = RateTracker()
        tracker.ingest(try later(by: 5, rxBytes: 6000))
        XCTAssertFalse(tracker.ingest(try SampleSnapshot.make()), "a late poll must not move time backwards")
        XCTAssertNil(tracker.rates["eth0"])
    }
}

final class UsageTests: XCTestCase {
    func testRankingPutsUnmeasurableLast() throws {
        let s = try SampleSnapshot.make()
        let router = s.container("pi-router")!
        let measured = UsageEntry(container: router, rates: ContainerRates(cpuPct: 3, diskRead: 0, diskWrite: 0, netRx: nil, netTx: nil))
        let unknown = UsageEntry(container: s.containers[1], rates: nil)
        XCTAssertEqual([unknown, measured].ranked(by: .cpu).map(\.container.name), ["pi-router", "old_tunnel"])
        XCTAssertNil(measured.value(.network), "host-network containers can't be measured alone")
        XCTAssertTrue(measured.memoryIsApproximate)
    }

    func testFormats() {
        XCTAssertEqual(UsageMetric.cpu.format(3.25), "3.2%")
        XCTAssertEqual(UsageMetric.cpu.format(nil), "—")
        XCTAssertEqual(UsageMetric.cpu.format(0.04), "0.04%", "small values keep two decimals")
        XCTAssertEqual(UsageMetric.disk.format(0.2), "0 B/s")
    }
}

final class AppRecipeTests: XCTestCase {
    func testPresetsAreOnlyReachableThroughTheTunnel() throws {
        for preset in AppPresets.all {
            XCTAssertNil(preset.problem(taken: []), preset.id)
            let compose = try XCTUnwrap(preset.recipe().files["compose.yaml"])
            XCTAssertTrue(compose.contains("\"127.0.0.1:\(preset.webPort):"), "\(preset.id) must bind its web port to loopback only")
            XCTAssertNil(compose.range(of: #"- "\d+:\d+""#, options: .regularExpression), "\(preset.id) publishes a port on all interfaces")
        }
        XCTAssertEqual(Set(AppPresets.all.map(\.id)).count, AppPresets.all.count, "ids are unique")
        XCTAssertEqual(Set(AppPresets.all.map(\.webPort)).count, AppPresets.all.count, "ports are unique")
    }

    func testImageFieldsBecomeAComposeFile() {
        let r = AppPresets.vaultwarden.recipe()
        XCTAssertEqual(r.files["compose.yaml"], """
        services:
          vaultwarden:
            image: "vaultwarden/server:latest"
            container_name: vaultwarden
            restart: unless-stopped
            environment:
              DOMAIN: "http://localhost:8222"
              SIGNUPS_ALLOWED: "true"
            volumes:
              - "./data:/data"
            ports:
              - "127.0.0.1:8222:80"   # open it through Lab Monitor

        """)
        XCTAssertEqual(r.setup, "mkdir -p './data'\ndocker compose up -d --quiet-pull")
        XCTAssertEqual(r.uninstall, "docker compose down")
        XCTAssertEqual(r.url, "")
    }

    func testOnlyYourOwnFoldersAreCreated() {
        XCTAssertEqual(AppDraft.ownFolder("./data:/data"), "'./data'")
        XCTAssertEqual(AppDraft.ownFolder("${HOME}/media:/media:ro"), "\"$HOME/\"'media'")
        XCTAssertEqual(AppDraft.ownFolder("~/it's here:/x"), "\"$HOME/\"'it'\\''s here'")
        XCTAssertNil(AppDraft.ownFolder("/var/run/docker.sock:/var/run/docker.sock"))
        XCTAssertNil(AppDraft.ownFolder("named-volume:/data"))
    }

    func testEachKindChecksItsOwnFields() {
        var c = AppDraft(kind: .container)
        c.name = "Kuma"; c.id = "kuma"
        XCTAssertNotNil(c.problem(taken: []), "needs an image")
        c.image = "louislam/uptime-kuma:1"
        XCTAssertNil(c.problem(taken: []))
        c.volumes = "data"
        XCTAssertNotNil(c.problem(taken: []), "a volume needs folder:path")
        c.volumes = "./data:/app/data"; c.environment = "1BAD=x"
        XCTAssertNotNil(c.problem(taken: []), "env keys can't start with a digit")
        c.environment = "TZ=Europe/London"; c.containerPort = "3001"
        XCTAssertNotNil(c.problem(taken: []), "a container port needs a web port")
        c.webPort = "3001"
        XCTAssertNil(c.problem(taken: []))
        XCTAssertNotNil(c.problem(taken: ["kuma"]), "folder in use")

        var g = AppDraft(kind: .git)
        g.name = "Thing"; g.id = "thing"
        XCTAssertNotNil(g.problem(taken: []), "needs a repo URL")
        g.url = "https://github.com/owner/thing"
        XCTAssertNil(g.problem(taken: []))
        XCTAssertTrue(g.recipe().setup.contains("docker compose up -d --build"))
        XCTAssertTrue(g.recipe().files.isEmpty)
    }

    func testSlugMakesAValidFolderName() {
        XCTAssertEqual(AppRecipe.slug("My App 2"), "my-app-2")
        XCTAssertEqual(AppRecipe.slug("  Home—Assistant!! "), "home-assistant")
        XCTAssertTrue(AppRecipe.isValidID(AppRecipe.slug("Uptime Kuma")))
        XCTAssertFalse(AppRecipe.isValidID("../etc"))
        XCTAssertFalse(AppRecipe.isValidID("-leading"))
    }

    func testRecipeSentToThePiHasOnlyInstallFields() throws {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppPresets.vaultwarden.recipe())) as! [String: Any]
        XCTAssertEqual(json["web_port"] as? Int, 8222)
        XCTAssertNotNil((json["files"] as? [String: String])?["compose.yaml"])
        XCTAssertEqual(Set(json.keys), ["id", "name", "summary", "symbol", "url", "web_port", "files", "setup", "update", "uninstall", "start", "stop"])
    }
}

final class MediaTransferTests: XCTestCase {
    func testUploadStagesThenLinksWithoutOverwriting() {
        let cmd = MediaTransfer.uploadCommand(.shows)
        XCTAssertTrue(cmd.contains(#"dest="$HOME/media/Shows""#))
        XCTAssertTrue(cmd.contains("mktemp -d \"$HOME/media/.upload-"), "stages in a hidden folder Jellyfin skips")
        XCTAssertTrue(cmd.contains("trap 'rm -rf \"$stage\"'"), "a cancelled upload leaves nothing behind")
        XCTAssertTrue(cmd.contains("--update=none"), "existing files are never replaced")
        XCTAssertTrue(cmd.contains(#"chmod --reference="$dest" "$stage""#), "the library folder keeps its permissions")
    }

    func testTarKeepsEachItemsOwnName() {
        let args = MediaTransfer.tarArguments([URL(fileURLWithPath: "/Users/me/Movies/Arrival (2016)"), URL(fileURLWithPath: "/tmp/a.mkv")])
        XCTAssertEqual(Array(args.suffix(6)), ["-C", "/Users/me/Movies", "Arrival (2016)", "-C", "/tmp", "a.mkv"])
        XCTAssertTrue(args.contains("--no-mac-metadata"))
    }

    func testTotalSizeCountsFilesInFolders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Season 01"), withIntermediateDirectories: true)
        try Data(count: 1000).write(to: dir.appendingPathComponent("Season 01/e1.mkv"))
        try Data(count: 500).write(to: dir.appendingPathComponent("poster.jpg"))
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(MediaTransfer.totalSize([dir]), 1500)
        XCTAssertEqual(MediaTransfer.totalSize([dir.appendingPathComponent("poster.jpg")]), 500)
    }

    func testTorrentRequestTargetsTheLibrary() throws {
        let magnet = try JSONSerialization.jsonObject(with: MediaTransfer.torrentRequest(.magnet("magnet:?xt=urn:btih:abc"), library: .movies)) as! [String: Any]
        let args = magnet["arguments"] as! [String: String]
        XCTAssertEqual(magnet["method"] as? String, "torrent-add")
        XCTAssertEqual(args["download-dir"], "/media/Movies")
        XCTAssertEqual(args["filename"], "magnet:?xt=urn:btih:abc")
        let file = try JSONSerialization.jsonObject(with: MediaTransfer.torrentRequest(.file(Data([1, 2, 3])), library: .music)) as! [String: Any]
        XCTAssertEqual((file["arguments"] as! [String: String])["metainfo"], "AQID")
    }

    func testTorrentAnswers() {
        let added = Data(#"{"result":"success","arguments":{"torrent-added":{"name":"Big Buck Bunny","id":1}}}"#.utf8)
        XCTAssertEqual(try MediaTransfer.torrentResult(added).get(), "Big Buck Bunny")
        let dup = Data(#"{"result":"success","arguments":{"torrent-duplicate":{"name":"Big Buck Bunny"}}}"#.utf8)
        XCTAssertThrowsError(try MediaTransfer.torrentResult(dup).get())
        XCTAssertThrowsError(try MediaTransfer.torrentResult(Data(#"{"result":"invalid or corrupt torrent file"}"#.utf8)).get())
        XCTAssertTrue(MediaTransfer.isMagnet(" Magnet:?xt=urn:btih:abc"))
        XCTAssertFalse(MediaTransfer.isMagnet("https://example.com/a.torrent"))
    }

    func testTorrentCommandOnlyTalksToLoopback() {
        let cmd = MediaTransfer.torrentCommand(rpcPort: 9091)
        XCTAssertTrue(cmd.contains("url=http://127.0.0.1:9091/transmission/rpc"))
        XCTAssertTrue(cmd.contains("--data-binary @-"), "the torrent comes on stdin, not the command line")
        XCTAssertTrue(cmd.contains(#""incomplete-dir":"/downloads/incomplete""#))
    }
}

final class PortForwardingTests: XCTestCase {
    func testTunnelIsLoopbackOnBothEnds() {
        let args = SSHClient.forwardArguments(host: "raspberrypi", localPort: 18222, remotePort: 8222)
        XCTAssertTrue(args.contains("127.0.0.1:18222:127.0.0.1:8222"))
        XCTAssertTrue(args.contains("ExitOnForwardFailure=yes"))
        XCTAssertTrue(args.contains("-N"), "no remote command, forwarding only")
        XCTAssertTrue(args.contains("ControlPath=none"), "own connection, so the process owns the tunnel")
        XCTAssertEqual(args.last, "raspberrypi")
    }

    @MainActor
    func testFreePortCheck() throws {
        let port = try PortForwarder.freePort()
        XCTAssertTrue(PortForwarder.isFree(port))
        XCTAssertFalse(PortForwarder.accepts(port), "nothing listens on a free port")
    }
}

final class SSHArgumentsTests: XCTestCase {
    func testInteractiveSessionAllowsPromptsAndGetsATerminal() {
        let args = SSHClient.interactiveArguments(host: "raspberrypi")
        XCTAssertEqual(args.last, "raspberrypi")
        XCTAssertTrue(args.contains("-t"))
        XCTAssertFalse(args.contains("BatchMode=yes"), "a terminal must be able to ask for passphrases and host keys")
        XCTAssertTrue(args.contains { $0.hasPrefix("ControlPath=") }, "reuses the app's shared connection")
    }
}

final class AlertCenterTests: XCTestCase {
    private func alert(_ id: String, _ severity: Alert.Severity = .warning) -> Alert {
        Alert(id: id, severity: severity, rule: .disk, title: id, detail: "")
    }

    func testRaiseAndClear() {
        var center = AlertCenter()
        XCTAssertEqual(center.update([alert("a"), alert("b", .info)]).map(\.id), ["a", "b"])
        XCTAssertEqual(center.update([alert("a")]).map(\.id), [], "nothing new")
        XCTAssertEqual(center.log.first?.raised, false, "b was cleared")
        XCTAssertEqual(center.problems.map(\.id), ["a"])
        XCTAssertEqual(center.worstSeverity, .warning)
    }

    func testLogIsCapped() {
        var center = AlertCenter()
        center.logLimit = 3
        for i in 0..<5 { center.update([alert("x\(i)")]) }
        XCTAssertEqual(center.log.count, 3)
    }
}

final class LogLineTests: XCTestCase {
    func testDockerLineWithAppTimestamp() {
        let l = LogLine.parse("2026-12-04T15:02:35.123456789Z 2026-12-04T15:02:35Z WRN Serve tunnel error connIndex=1")[0]
        XCTAssertNotNil(l.time)
        XCTAssertEqual(l.level, .warning)
        XCTAssertEqual(l.message, "WRN Serve tunnel error connIndex=1")
    }

    func testJournalLine() {
        let l = LogLine.parse("2026-12-05T10:19:54-06:00 raspberrypi cloudflared[1510]: 2026-12-05T16:19:54Z ERR Connection terminated")[0]
        XCTAssertNotNil(l.time)
        XCTAssertEqual(l.level, .error)
        XCTAssertEqual(l.message, "ERR Connection terminated")
    }

    func testPlainLineAndGoTimestamp() {
        let l = LogLine.parse("2026-11-17T00:54:37.016141796Z 2026/11/17 00:54:37 serving /app/sites/admin")[0]
        XCTAssertEqual(l.level, .plain)
        XCTAssertEqual(l.message, "serving /app/sites/admin")
        XCTAssertEqual(LogLine.parse("a\n\nb").count, 2, "blank lines are skipped")
        XCTAssertEqual(LogLine.parse("2026-12-05T11:41:14.1Z dnsmasq[24]: query[A] ps5.np.playstation.net")[0].message,
                       "query[A] ps5.np.playstation.net")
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

final class HistoryMergeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 100_000)
    private func at(_ secondsAgo: Double, _ v: Double) -> Sample { Sample(date: now.addingTimeInterval(-secondsAgo), value: v) }

    func testPiRecordThenNewerLiveReadings() {
        var live = History()
        for (ago, v) in [(200.0, 1.0), (50, 2), (5, 3)] { live.record("cpu", v, at: now.addingTimeInterval(-ago)) }
        let pi = ["cpu": [at(7200, 9), at(3000, 8), at(180, 7)]]   // the first is outside the hour
        let h = History.merged(pi: pi, bucket: 60, live: live, window: 3600, now: now)
        XCTAssertEqual(h["cpu"].map(\.value), [8, 7, 2, 3])   // live from after the Pi's last minute
        XCTAssertEqual(h.last("cpu"), 3)
    }

    func testNewestLiveReadingIsAlwaysLast() {
        var live = History()
        live.record("cpu", 42, at: now.addingTimeInterval(-10))
        // A 7-day window: the Pi's last bucket started 20 min ago and covers until now.
        let h = History.merged(pi: ["cpu": [at(1200, 5)]], bucket: 2520, live: live, window: 7 * 86400, now: now)
        XCTAssertEqual(h["cpu"].map(\.value), [5, 42])
    }

    func testWithoutThePiItsJustLiveReadings() {
        var live = History()
        live.record("mem", 50, at: now.addingTimeInterval(-30))
        let h = History.merged(pi: [:], bucket: 60, live: live, window: 3600, now: now)
        XCTAssertEqual(h["mem"].map(\.value), [50])
    }
}
