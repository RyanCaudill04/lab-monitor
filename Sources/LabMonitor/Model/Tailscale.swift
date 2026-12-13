import Foundation

/// Tailscale on the Pi, and how this poll's SSH session reached it (collector `parse_tailscale`).
/// Missing from the snapshot when Tailscale isn't running on the Pi.
struct Tailscale: Decodable {
    let name: String?
    let ip: String?
    let tailnet: String?
    /// nil when key expiry is turned off for the Pi.
    let keyExpiry: Double?
    /// This Mac's address as the Pi sees it.
    let clientIp: String?
    /// This Mac as a tailnet peer; nil when the session came in over the LAN instead.
    let peer: Peer?

    struct Peer: Decodable {
        let name: String?
        let ip: String
        /// ip:port of a direct path; nil while traffic goes through a DERP relay.
        let endpoint: String?
        /// The peer's home DERP region, e.g. "mia".
        let relay: String?
    }

    enum Route: Equatable {
        case direct(endpoint: String)
        case relayed(region: String?)
        /// Tailscale runs on the Pi, but this session came in over the local network.
        case local
    }

    var route: Route {
        guard let peer else { return .local }
        if let endpoint = peer.endpoint { return .direct(endpoint: endpoint) }
        return .relayed(region: peer.relay)
    }

    var keyExpiryDate: Date? { keyExpiry.map(Date.init(timeIntervalSince1970:)) }

    /// Warn a month ahead: once the key expires the Pi drops off the tailnet until someone signs in on it.
    func keyExpiresSoon(now: Date = Date()) -> Bool {
        guard let d = keyExpiryDate else { return false }
        return d.timeIntervalSince(now) < 30 * 86_400
    }
}

extension Tailscale.Route {
    var level: Level {
        switch self {
        case .direct: return .ok
        case .relayed: return .warn
        case .local: return .off
        }
    }

    /// Short word for the path line and the sidebar: "Direct", "Relayed", "Local network".
    var word: String {
        switch self {
        case .direct: return "Direct"
        case .relayed: return "Relayed"
        case .local: return "Local network"
        }
    }

    var detail: String {
        switch self {
        case .direct: return "Peer to peer, no relay"
        case .relayed(let region): return "Through Tailscale relay \(region?.uppercased() ?? "")".trimmingCharacters(in: .whitespaces)
        case .local: return "Over your LAN, not Tailscale"
        }
    }
}
