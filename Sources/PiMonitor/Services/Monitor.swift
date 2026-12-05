import Foundation
import Observation
import UserNotifications

/// The app's single source of truth. Polls the Pi, keeps history,
/// derives rates from counters and evaluates alerts. Views only read from here.
@MainActor
@Observable
final class Monitor {
    enum Connection: Equatable {
        case connecting, connected, failed(String)
    }

    let settings: AppSettings

    private(set) var snapshot: Snapshot?
    private(set) var connection: Connection = .connecting
    private(set) var lastUpdated: Date?
    private(set) var lastPollDuration: TimeInterval?
    private(set) var history = History()
    private(set) var publicChecks: [PublicCheck] = []
    private(set) var alerts: [Alert] = []
    private(set) var alertLog: [AlertEvent] = []
    /// Per-core and total CPU % computed from the last two polls.
    private(set) var cpuPercent: Double?
    private(set) var corePercents: [Double] = []
    /// Bytes/second, computed from interface counters.
    private(set) var rates: [String: (rx: Double, tx: Double)] = [:]

    private var previous: Snapshot?
    private var failures = 0
    private var lastError: String?
    private var pollTask: Task<Void, Never>?
    private var publicTask: Task<Void, Never>?
    private var lastPublicCheck = Date.distantPast
    private let notificationsAvailable: Bool

    init(settings: AppSettings) {
        self.settings = settings
        // UNUserNotificationCenter crashes when the binary isn't inside a .app (e.g. `swift run`).
        notificationsAvailable = Bundle.main.bundleURL.pathExtension == "app"
        if notificationsAvailable {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    var ssh: SSHClient { SSHClient(host: settings.sshHost) }

    // MARK: - Polling

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollOnce()
                let wait = max(self.settings.interval, 3)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func restart() {
        pollTask?.cancel()
        pollTask = nil
        start()
    }

    func refreshNow() {
        Task { await pollOnce(); await runPublicChecks(force: true) }
    }

    private func pollOnce() async {
        let started = Date()
        do {
            let data = try await ssh.run("python3 -", input: Self.collectorScript, timeout: 30)
            let snap = try Snapshot.decode(data)
            ingest(snap)
            failures = 0
            lastError = nil
            connection = .connected
        } catch {
            failures += 1
            lastError = error.localizedDescription
            if failures >= 2 || snapshot == nil { connection = .failed(error.localizedDescription) }
        }
        lastPollDuration = Date().timeIntervalSince(started)
        if Date().timeIntervalSince(lastPublicCheck) > 60 {
            await runPublicChecks(force: false)
        }
        evaluateAlerts()
    }

    func runPublicChecks(force: Bool) async {
        guard force || Date().timeIntervalSince(lastPublicCheck) > 60 else { return }
        lastPublicCheck = Date()
        publicChecks = await PublicChecker.check(settings.publicURLs)
    }

    /// The collector ships inside the app and is streamed to the Pi each poll.
    static let collectorScript: Data = {
        // In the .app bundle it's in Contents/Resources; under `swift run` it's in the SwiftPM resource bundle.
        if let url = Bundle.main.url(forResource: "collector", withExtension: "py"),
           let data = try? Data(contentsOf: url) { return data }
        if let url = Bundle.module.url(forResource: "collector", withExtension: "py"),
           let data = try? Data(contentsOf: url) { return data }
        fatalError("collector.py missing from the app bundle")
    }()

    // MARK: - Turning counters into rates and history

    private func ingest(_ s: Snapshot) {
        let now = s.date
        let prev = snapshot
        previous = prev
        snapshot = s
        lastUpdated = Date()

        // CPU % from jiffies deltas
        if let prev, prev.host.cpuJiffies.count == s.host.cpuJiffies.count {
            let pcts = zip(prev.host.cpuJiffies, s.host.cpuJiffies).map { a, b -> Double in
                let total = Double(b[0] - a[0]), idle = Double(b[1] - a[1])
                return total > 0 ? max(0, min(100, 100 * (1 - idle / total))) : 0
            }
            cpuPercent = pcts.first
            corePercents = Array(pcts.dropFirst())
        }
        history.record(Metric.cpu, cpuPercent, at: now)
        for (i, p) in corePercents.enumerated() { history.record(Metric.core(i), p, at: now) }
        history.record(Metric.temp, s.host.tempC, at: now)
        history.record(Metric.mem, s.host.memUsedFraction * 100, at: now)

        // Interface byte rates
        let dt = prev.map { s.t - $0.t } ?? 0
        if let prev, dt > 0 {
            for i in s.interfaces {
                guard let p = prev.interface(i.name) else { continue }
                let rx = Double(max(0, i.rxBytes - p.rxBytes)) / dt
                let tx = Double(max(0, i.txBytes - p.txBytes)) / dt
                rates[i.name] = (rx, tx)
            }
        }
        if let r = s.router {
            // From the PS5's point of view: Pi *transmits* on eth0 = PS5 downloads.
            history.record(Metric.lanDown, rates[r.lanIf]?.tx, at: now)
            history.record(Metric.lanUp, rates[r.lanIf]?.rx, at: now)
            history.record(Metric.wanDown, rates[r.wanIf]?.rx, at: now)
            history.record(Metric.wanUp, rates[r.wanIf]?.tx, at: now)
            history.record(Metric.flows, Double(r.flows.count), at: now)
            let recent = r.dnsQueries.filter { ($0.t ?? 0) > s.t - 60 }.count
            history.record(Metric.dnsRate, Double(recent), at: now)
        }
        history.record(Metric.wanPing, s.wan.internet.avgMs, at: now)
        history.record(Metric.gwPing, s.wan.gateway?.avgMs, at: now)

        // Tunnel request rates (per minute) from Cloudflare's own counters
        if let prev, dt > 0 {
            for t in s.tunnels {
                guard let m = t.metrics, let pm = prev.tunnels.first(where: { $0.name == t.name })?.metrics,
                      let total = m.totalRequests, let ptotal = pm.totalRequests, total >= ptotal else { continue }
                history.record(Metric.tunnelReq(t.name), Double(total - ptotal) / dt * 60, at: now)
                history.record(Metric.tunnelErr(t.name), Double(max(0, (m.requestErrors ?? 0) - (pm.requestErrors ?? 0))) / dt * 60, at: now)
                history.record(Metric.tunnel5xx(t.name), Double(max(0, m.count5xx - pm.count5xx)) / dt * 60, at: now)
            }
        }
        for c in s.containers {
            history.record(Metric.containerCPU(c.name), c.stats?.cpuPct, at: now)
        }
    }

    // MARK: - Alerts

    private func evaluateAlerts() {
        let input = AlertInput(snapshot: snapshot, history: history, publicChecks: publicChecks,
                               consecutiveFailures: failures, lastError: lastError,
                               tempWarnC: settings.tempWarnC, spikeMultiplier: settings.spikeMultiplier)
        let new = AlertRules.evaluate(input)
        let oldIDs = Set(alerts.map(\.id)), newIDs = Set(new.map(\.id))
        let now = Date()
        for a in new where !oldIDs.contains(a.id) {
            alertLog.insert(AlertEvent(date: now, alert: a, raised: true), at: 0)
            notify(a)
        }
        for a in alerts where !newIDs.contains(a.id) {
            alertLog.insert(AlertEvent(date: now, alert: a, raised: false), at: 0)
        }
        if alertLog.count > 300 { alertLog.removeLast(alertLog.count - 300) }
        alerts = new
    }

    private var notifiedOnce = Set<String>()

    private func notify(_ alert: Alert) {
        // Info alerts stay in the app; warnings/criticals become macOS notifications.
        guard notificationsAvailable, settings.notificationsEnabled, alert.severity >= .warning else { return }
        // Don't spam on launch for long-standing issues: only notify an id once per app run.
        guard notifiedOnce.insert(alert.id).inserted else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.detail
        content.sound = alert.severity == .critical ? .default : nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil))
    }

    var worstLevel: Level {
        if case .failed = connection { return .bad }
        if alerts.contains(where: { $0.severity == .critical }) { return .bad }
        if alerts.contains(where: { $0.severity == .warning }) { return .warn }
        return snapshot == nil ? .off : .ok
    }

    func alerts(in category: Alert.Category) -> [Alert] { alerts.filter { $0.category == category } }

    // MARK: - Actions (each one is a single, visible docker/journalctl command)

    enum ContainerAction: String { case start, stop, restart }

    func perform(_ action: ContainerAction, on container: String) async throws {
        _ = try await ssh.runString("docker \(action.rawValue) \(shellQuote(container))", timeout: 60)
        await pollOnce()
    }

    func logs(for source: LogSource, lines: Int) async throws -> String {
        let cmd: String
        switch source {
        case .container(let name):
            cmd = "docker logs --timestamps --tail \(lines) \(shellQuote(name)) 2>&1"
        case .journal(let unit):
            cmd = "journalctl -u \(shellQuote(unit)) -n \(lines) --no-pager -o short-iso"
        }
        return redactSecrets(try await ssh.runString(cmd, timeout: 20))
    }
}

enum LogSource: Hashable, Identifiable {
    case container(String)
    case journal(String)
    var id: String { label }
    var label: String {
        switch self {
        case .container(let n): return n
        case .journal(let u): return "\(u) (systemd)"
        }
    }
}
