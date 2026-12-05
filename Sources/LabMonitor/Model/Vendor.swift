import Foundation

/// Small lookup tables that make raw network data readable.
enum Vendor {
    /// First three bytes of a MAC address (the OUI) -> manufacturer.
    /// Only a few common ones; unknown devices fall back to their IP.
    private static let ouis: [String: String] = [
        "bc:33:29": "PS5",
        "00:d9:d1": "PlayStation (Sony)",
        "28:3f:69": "Sony",
        "f8:46:1c": "Sony",
        "2c:cf:67": "Raspberry Pi",
        "d8:3a:dd": "Raspberry Pi",
        "dc:a6:32": "Raspberry Pi",
        "b8:27:eb": "Raspberry Pi",
        "98:b6:e9": "Nintendo",
        "7c:bb:8a": "Nintendo",
        "c4:9d:ed": "Microsoft (Xbox)",
    ]

    static func guess(mac: String) -> String? {
        ouis[String(mac.lowercased().prefix(8))]
    }

    /// SF Symbol for a device, from its name or maker.
    static func symbol(for name: String) -> String {
        let n = name.lowercased()
        if ["ps5", "playstation", "xbox", "nintendo", "switch"].contains(where: n.contains) { return "gamecontroller.fill" }
        if ["tv", "roku", "fire"].contains(where: n.contains) { return "tv" }
        if n.contains("raspberry") { return "cpu" }
        return "desktopcomputer"
    }

    static func portName(_ port: Int?, proto: String) -> String {
        guard let port else { return proto }
        switch port {
        case 53: return "DNS"
        case 80: return "HTTP"
        case 443: return proto == "udp" ? "QUIC" : "HTTPS"
        case 123: return "NTP"
        case 3478...3480: return "PSN / STUN"
        case 9295...9308: return "PS Remote Play"
        default: return "\(proto)/\(port)"
        }
    }
}
