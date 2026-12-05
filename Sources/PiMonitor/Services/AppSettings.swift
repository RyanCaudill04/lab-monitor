import Foundation
import Observation

/// User preferences, persisted in UserDefaults.
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    /// The `Host` alias from ~/.ssh/config.
    var sshHost: String { didSet { defaults.set(sshHost, forKey: "sshHost") } }
    /// Seconds between polls. The collector itself takes ~2 s, so 3 s is the floor.
    var interval: Double { didSet { defaults.set(interval, forKey: "interval") } }
    /// Public URLs checked from the Mac (through Cloudflare's edge).
    var publicURLs: [String] { didSet { defaults.set(publicURLs, forKey: "publicURLs") } }
    var notificationsEnabled: Bool { didSet { defaults.set(notificationsEnabled, forKey: "notifications") } }
    /// Alert thresholds
    var tempWarnC: Double { didSet { defaults.set(tempWarnC, forKey: "tempWarnC") } }
    var spikeMultiplier: Double { didSet { defaults.set(spikeMultiplier, forKey: "spikeMultiplier") } }

    init() {
        sshHost = defaults.string(forKey: "sshHost") ?? "raspberrypi"
        interval = defaults.object(forKey: "interval") as? Double ?? 5
        // Only hostnames that are websites behind a tunnel. game.example.com is the
        // Minecraft join address (direct DNS, no HTTPS), so it isn't checked here.
        publicURLs = defaults.stringArray(forKey: "publicURLs") ?? [
            "https://example.com",
            "https://app.example.com",
        ]
        notificationsEnabled = defaults.object(forKey: "notifications") as? Bool ?? true
        tempWarnC = defaults.object(forKey: "tempWarnC") as? Double ?? 75
        spikeMultiplier = defaults.object(forKey: "spikeMultiplier") as? Double ?? 5
    }
}
