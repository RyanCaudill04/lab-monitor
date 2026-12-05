import Foundation
import Observation

/// The coordinator views read from. It schedules polls, feeds results to the
/// RateTracker and AlertCenter, and runs the few actions the app can take.
/// The maths and alert bookkeeping live in those two types, not here.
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
    private(set) var publicChecks: [PublicCheck] = []
    private(set) var tracker = RateTracker()
    private(set) var alertCenter = AlertCenter()

    private var notifier = AlertNotifier()
    private var failures = 0
    private var lastError: String?
    private var loopTask: Task<Void, Never>?
    private var currentPoll: Task<Void, Never>?
    private var lastPublicCheck = Date.distantPast

    init(settings: AppSettings) {
        self.settings = settings
        notifier.requestPermission()
    }

    var ssh: SSHClient { SSHClient(host: settings.sshHost) }

    // MARK: - What views read

    var history: History { tracker.history }
    var cpuPercent: Double? { tracker.cpuPercent }
    var corePercents: [Double] { tracker.corePercents }
    var rates: [String: (rx: Double, tx: Double)] { tracker.rates }
    var containerRates: [String: ContainerRates] { tracker.containerRates }
    /// Running containers with their latest usage, for the Usage screen and Containers sorting.
    var usage: [UsageEntry] {
        (snapshot?.containers ?? []).filter(\.isRunning)
            .map { UsageEntry(container: $0, rates: tracker.containerRates[$0.name]) }
    }
    var alerts: [Alert] { alertCenter.active }
    var alertLog: [AlertEvent] { alertCenter.log }
    /// Warnings and criticals only.
    var problems: [Alert] { alertCenter.problems }
    func alerts(in category: Alert.Category) -> [Alert] { alertCenter.alerts(in: category) }

    var worstLevel: Level {
        if case .failed = connection { return .bad }
        switch alertCenter.worstSeverity {
        case .critical: return .bad
        case .warning: return .warn
        default: return snapshot == nil ? .off : .ok
        }
    }

    /// One line for headers and the sidebar: "Updated 4 s ago", "Can't reach raspberrypi", ...
    var connectionSummary: String {
        switch connection {
        case .connecting: return "Connecting to \(settings.sshHost)…"
        case .failed: return "Can't reach \(settings.sshHost)"
        case .connected: return "Updated \(Fmt.ago(lastUpdated))"
        }
    }

    // MARK: - Polling

    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                try? await Task.sleep(for: .seconds(max(self.settings.interval, 3)))
            }
        }
    }

    func restart() {
        loopTask?.cancel()
        loopTask = nil
        start()
    }

    func refreshNow() {
        Task { await poll(); await runPublicChecks(force: true) }
    }

    /// Runs one poll. A poll already in flight is cancelled (and its ssh killed),
    /// so only the newest request updates the app and two never overlap.
    func poll() async {
        currentPoll?.cancel()
        let task = Task { await pollOnce() }
        currentPoll = task
        await task.value
    }

    private func pollOnce() async {
        let started = Date()
        do {
            let command = "python3 - \(shellQuote(settings.collectorArgument))"
            let data = try await ssh.run(command, input: Self.collectorScript, timeout: 30)
            try Task.checkCancellation()
            let snap = try Snapshot.decode(data)
            if tracker.ingest(snap) {
                snapshot = snap
                lastUpdated = Date()
            }
            failures = 0
            lastError = nil
            connection = .connected
        } catch {
            if Task.isCancelled { return }   // replaced by a newer poll; it will report instead
            failures += 1
            lastError = error.localizedDescription
            if failures >= 2 || snapshot == nil { connection = .failed(error.localizedDescription) }
        }
        lastPollDuration = Date().timeIntervalSince(started)
        await runPublicChecks(force: false)
        evaluateAlerts()
    }

    func runPublicChecks(force: Bool) async {
        guard force || Date().timeIntervalSince(lastPublicCheck) > 60 else { return }
        lastPublicCheck = Date()
        publicChecks = await PublicChecker.check(settings.publicURLs)
    }

    /// The collector ships inside the app and is streamed to the Pi each poll.
    static let collectorScript = script("collector")
    /// Streamed to the Pi to install an app (see AppManager).
    static let installerScript = script("installer")

    private static func script(_ name: String) -> Data {
        // In the .app bundle it's in Contents/Resources; under `swift run` it's in the SwiftPM resource bundle.
        if let url = Bundle.main.url(forResource: name, withExtension: "py"),
           let data = try? Data(contentsOf: url) { return data }
        if let url = Bundle.module.url(forResource: name, withExtension: "py"),
           let data = try? Data(contentsOf: url) { return data }
        fatalError("\(name).py missing from the app bundle")
    }

    // MARK: - Alerts

    private func evaluateAlerts() {
        let input = AlertInput(snapshot: snapshot, history: history, publicChecks: publicChecks,
                               consecutiveFailures: failures, lastError: lastError,
                               tempWarnC: settings.tempWarnC, spikeMultiplier: settings.spikeMultiplier)
        for alert in alertCenter.update(AlertRules.evaluate(input)) {
            notifier.post(alert, enabled: settings.notificationsEnabled)
        }
    }

    // MARK: - Actions (each one is a single, visible docker/journalctl command)

    enum ContainerAction: String { case start, stop, restart }

    func perform(_ action: ContainerAction, on container: String) async throws {
        _ = try await ssh.runString("docker \(action.rawValue) \(shellQuote(container))", timeout: 60)
        await poll()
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
