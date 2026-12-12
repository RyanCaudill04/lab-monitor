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
    /// What every chart reads: the Pi's record for the chart window plus this app's newest readings.
    private(set) var history = History()
    /// Why the Pi's history couldn't be loaded, if it couldn't. Charts then show only this session.
    private(set) var recorderProblem: String?

    private var notifier = AlertNotifier()
    private var failures = 0
    private var lastError: String?
    private var loopTask: Task<Void, Never>?
    private var currentPoll: Task<Void, Never>?
    private var lastPublicCheck = Date.distantPast
    private var piHistory: (samples: [String: [Sample]], bucket: TimeInterval) = ([:], 60)
    private var piLoaded: (at: Date, window: TimeInterval)?

    init(settings: AppSettings) {
        self.settings = settings
        notifier.requestPermission()
    }

    var ssh: SSHClient { SSHClient(host: settings.sshHost) }

    // MARK: - What views read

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

    /// Container name -> its app, for apps you stopped from Lab Monitor.
    var stoppedContainers: [String: String] { snapshot?.containersStoppedOnPurpose(settings.stoppedApps) ?? [:] }
    /// A container's status, where one you stopped on purpose (with its app) is just off.
    func level(of c: Container) -> Level { stoppedContainers[c.name] != nil ? .off : c.level }
    /// The app you stopped that serves this public site, so a down site reads as expected.
    func stoppedApp(servingSite url: String) -> String? { snapshot?.stoppedApp(servingSite: url, settings.stoppedApps) }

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
                rebuildHistory()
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
        if connection == .connected { await loadPiHistory(force: false) }
        await runPublicChecks(force: false)
        evaluateAlerts()
    }

    func runPublicChecks(force: Bool) async {
        guard force || Date().timeIntervalSince(lastPublicCheck) > 60 else { return }
        lastPublicCheck = Date()
        publicChecks = await PublicChecker.check(settings.publicURLs)
    }

    // MARK: - History kept on the Pi

    /// Fetches the chart window from the Pi's recorder (installing it if needed). Runs at most
    /// once a minute unless forced or the window changed; the Pi only adds a row a minute.
    func loadPiHistory(force: Bool) async {
        let window = settings.chartWindow
        if !force, let piLoaded, piLoaded.window == window, Date().timeIntervalSince(piLoaded.at) < 60 { return }
        piLoaded = (Date(), window)
        do {
            let result = try await PiRecorder(ssh: ssh, config: settings.recorderConfig).load(window: window)
            piHistory = (result.samples, result.bucket)
            recorderProblem = nil
        } catch {
            if Task.isCancelled { piLoaded = nil; return }   // a newer poll replaced this one; try again then
            recorderProblem = error.localizedDescription
        }
        rebuildHistory()
    }

    private func rebuildHistory() {
        history = History.merged(pi: piHistory.samples, bucket: piHistory.bucket, live: tracker.history,
                                 window: settings.chartWindow)
    }

    /// The collector ships inside the app and is streamed to the Pi each poll.
    static let collectorScript = script("collector")
    /// Streamed to the Pi to install an app (see AppManager).
    static let installerScript = script("installer")
    /// Installed on the Pi to keep history (see PiRecorder).
    static let recorderScript = script("recorder")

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
        // Alerts look at this session's readings, which are every few seconds, not minute averages.
        if let snapshot {
            let still = AlertRules.stillStopped(settings.stoppedApps, in: snapshot)
            if still != settings.stoppedApps { settings.stoppedApps = still }
        }
        let input = AlertInput(snapshot: snapshot, history: tracker.history, publicChecks: publicChecks,
                               consecutiveFailures: failures, lastError: lastError, config: settings.alerts,
                               stoppedApps: Set(settings.stoppedApps.keys))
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
