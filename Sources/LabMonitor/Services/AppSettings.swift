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

    // MARK: What the collector looks at
    /// Docker container that runs the Pi's router (dnsmasq + NAT).
    var routerContainer: String { didSet { defaults.set(routerContainer, forKey: "routerContainer") } }
    /// Host the Pi pings to measure internet latency.
    var pingTarget: String { didSet { defaults.set(pingTarget, forKey: "pingTarget") } }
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

    // MARK: Devices
    /// Names you give LAN devices, keyed by MAC address.
    var deviceNames: [String: String] { didSet { defaults.set(deviceNames, forKey: "deviceNames") } }

    /// Your name for a device, else its DHCP hostname, else a guess from its maker.
    func name(for lease: Lease) -> String {
        deviceNames[lease.mac] ?? lease.displayName
    }

    /// The settings the collector needs, as the single JSON argument it reads.
    var collectorArgument: String {
        let payload = ["router_container": routerContainer, "ping_target": pingTarget]
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    init() {
        sshHost = defaults.string(forKey: "sshHost") ?? "raspberrypi"
        interval = defaults.object(forKey: "interval") as? Double ?? 5
        routerContainer = defaults.string(forKey: "routerContainer") ?? "pi-router"
        pingTarget = defaults.string(forKey: "pingTarget") ?? "1.1.1.1"
        // Websites you serve through a tunnel, added in Settings. None by default.
        publicURLs = defaults.stringArray(forKey: "publicURLs") ?? []
        notificationsEnabled = defaults.object(forKey: "notifications") as? Bool ?? true
        alerts = AlertConfig(disabled: Set(defaults.stringArray(forKey: "disabledAlerts") ?? []),
                             thresholds: defaults.dictionary(forKey: "alertThresholds") as? [String: Double] ?? [:])
        deviceNames = defaults.dictionary(forKey: "deviceNames") as? [String: String] ?? [:]
    }
}
