import Foundation
import Observation

/// App-level settings, stored on this Mac (UserDefaults) and edited in Settings.
/// Services are described on the Pi instead, in ~/.config/lab-monitor/services.toml.
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    // MARK: Connection
    /// The `Host` alias from ~/.ssh/config.
    var sshHost: String { didSet { defaults.set(sshHost, forKey: "sshHost") } }
    /// Seconds between polls. The collector itself takes ~1.5 s, so 3 s is the floor.
    var interval: Double { didSet { defaults.set(interval, forKey: "interval") } }

    // MARK: Charts
    /// The choices for how often to check the Pi.
    static let intervals: [(value: Double, label: String)] = [
        (3, "Every 3 s"), (5, "Every 5 s"), (15, "Every 15 s"), (60, "Every minute"),
    ]
    /// Seconds of history every chart shows. The Pi keeps 30 days.
    var chartWindow: Double { didSet { defaults.set(chartWindow, forKey: "chartWindow") } }
    static let chartWindows: [(seconds: Double, label: String)] = [
        (3600, "Last hour"), (6 * 3600, "Last 6 hours"), (12 * 3600, "Last 12 hours"),
        (86400, "Last 24 hours"), (7 * 86400, "Last 7 days"), (30 * 86400, "Last 30 days"),
    ]
    /// The real time span every chart's x-axis covers, ending now, whether or not there's data for all of it.
    func chartDomain(now: Date = Date()) -> ClosedRange<Date> { now.addingTimeInterval(-chartWindow)...now }
    var chartWindowLabel: String {
        Self.chartWindows.first { $0.seconds == chartWindow }?.label ?? "Last \(Fmt.duration(chartWindow))"
    }

    // MARK: What the collector looks at
    /// Docker container that runs the Pi's router (dnsmasq + NAT).
    var routerContainer: String { didSet { defaults.set(routerContainer, forKey: "routerContainer") } }
    /// Host the Pi pings to measure internet latency.
    var pingTarget: String { didSet { defaults.set(pingTarget, forKey: "pingTarget") } }
    /// Folders whose contents the Storage page can move to the same folder on another drive.
    var movableFolders: [String] { didSet { defaults.set(movableFolders, forKey: "movableFolders") } }
    /// Public URLs checked from the Mac (through Cloudflare's edge).
    var publicURLs: [String] { didSet { defaults.set(publicURLs, forKey: "publicURLs") } }

    // MARK: Alerts
    var notificationsEnabled: Bool { didSet { defaults.set(notificationsEnabled, forKey: "notifications") } }
    /// Which checks are off, and thresholds you changed (Settings › Alerts).
    var alerts: AlertConfig {
        didSet {
            defaults.set(alerts.disabled.sorted(), forKey: "disabledAlerts")
            defaults.set(alerts.thresholds, forKey: "alertThresholds")
        }
    }
    /// Apps you stopped from Lab Monitor, by service name, and when. Their alerts stay quiet
    /// until you start them again (or they're seen running again).
    var stoppedApps: [String: Date] {
        didSet { defaults.set(stoppedApps.mapValues(\.timeIntervalSince1970), forKey: "stoppedApps") }
    }

    // MARK: Containers
    /// Leave stopped containers out of the Containers list.
    var hideStoppedContainers: Bool { didSet { defaults.set(hideStoppedContainers, forKey: "hideStoppedContainers") } }

    // MARK: Devices
    /// Names you give LAN devices, keyed by MAC address.
    var deviceNames: [String: String] { didSet { defaults.set(deviceNames, forKey: "deviceNames") } }

    /// Your name for a device, else its DHCP hostname, else a guess from its maker.
    func name(for lease: Lease) -> String {
        deviceNames[lease.mac] ?? lease.displayName
    }

    /// The settings the collector needs, as the single JSON argument it reads.
    var collectorArgument: String {
        let payload: [String: Any] = ["router_container": routerContainer, "ping_target": pingTarget,
                                      "movable_folders": movableFolders]
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// The settings the Pi's history recorder needs (see PiRecorder).
    var recorderConfig: String {
        let payload: [String: Any] = ["router_container": routerContainer, "ping_target": pingTarget]
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    init() {
        sshHost = defaults.string(forKey: "sshHost") ?? "raspberrypi"
        interval = defaults.object(forKey: "interval") as? Double ?? 5
        chartWindow = defaults.object(forKey: "chartWindow") as? Double ?? 3600
        routerContainer = defaults.string(forKey: "routerContainer") ?? "pi-router"
        pingTarget = defaults.string(forKey: "pingTarget") ?? "1.1.1.1"
        // Websites you serve through a tunnel, added in Settings. None by default.
        publicURLs = defaults.stringArray(forKey: "publicURLs") ?? []
        movableFolders = defaults.stringArray(forKey: "movableFolders") ?? []
        notificationsEnabled = defaults.object(forKey: "notifications") as? Bool ?? true
        alerts = AlertConfig(disabled: Set(defaults.stringArray(forKey: "disabledAlerts") ?? []),
                             thresholds: defaults.dictionary(forKey: "alertThresholds") as? [String: Double] ?? [:])
        deviceNames = defaults.dictionary(forKey: "deviceNames") as? [String: String] ?? [:]
        hideStoppedContainers = defaults.bool(forKey: "hideStoppedContainers")
        stoppedApps = (defaults.dictionary(forKey: "stoppedApps") as? [String: Double] ?? [:])
            .mapValues(Date.init(timeIntervalSince1970:))
    }
}
