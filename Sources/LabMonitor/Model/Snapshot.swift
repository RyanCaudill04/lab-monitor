import Foundation

/// One poll's worth of data, exactly as `collector.py` prints it.
/// Keys arrive in snake_case; the decoder converts them (`cpu_jiffies` -> `cpuJiffies`).
struct Snapshot: Decodable {
    let schema: Int
    let t: Double
    let host: PiHost
    let interfaces: [NetInterface]
    let wifi: WiFi?
    let wan: WAN
    let containers: [Container]
    let router: Router?
    let tunnels: [Tunnel]
    let tailscale: Tailscale?
    let storage: Storage
    let services: [Service]
    let servicesConfig: ServicesConfig
    let collectorMs: Int
    let errors: [String]

    /// The collector output version this app understands (collector.py SCHEMA).
    static let expectedSchema = 7

    var date: Date { Date(timeIntervalSince1970: t) }

    func interface(_ name: String) -> NetInterface? { interfaces.first { $0.name == name } }
    func container(_ name: String) -> Container? { containers.first { $0.name == name } }

    /// Containers grouped by Compose project, sorted by name. Hand-started ones go under "No project".
    var containersByProject: [(project: String, containers: [Container])] {
        Dictionary(grouping: containers) { $0.projectName ?? "No project" }
            .map { ($0.key, $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.0 < $1.0 }
    }

    /// The tunnel serving a service: the one named in services.toml, else the one in its Compose project.
    func tunnel(for service: Service) -> Tunnel? {
        if let name = service.tunnel { return tunnels.first { $0.name == name } }
        return tunnels.first { $0.project != nil && $0.project == service.project }
    }

    static func decode(_ data: Data) throws -> Snapshot {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        // Check the version first, so a mismatch gives a clear message instead of a decoding error.
        struct Header: Decodable { let schema: Int }
        let found = (try? d.decode(Header.self, from: data))?.schema
        guard found == expectedSchema else { throw SnapshotError.schemaMismatch(found: found, expected: expectedSchema) }
        return try d.decode(Snapshot.self, from: data)
    }
}

enum SnapshotError: LocalizedError {
    case schemaMismatch(found: Int?, expected: Int)
    var errorDescription: String? {
        switch self {
        case .schemaMismatch(let found, let expected):
            return "The Pi sent data format \(found.map(String.init) ?? "unknown"), but this app reads format \(expected). Rebuild the app so its collector matches."
        }
    }
}

// MARK: - Host

/// Named PiHost because Foundation already has a `Host` type.
struct PiHost: Decodable {
    let hostname: String
    let model: String
    let os: String
    let kernel: String
    let uptimeS: Double
    let load: [Double]
    /// [total, idle] jiffies; index 0 is all cores, then one per core.
    let cpuJiffies: [[Int]]
    let cpuCount: Int
    let cpuMhz: Int
    let cpuMaxMhz: Int
    let tempC: Double
    let throttled: Int?
    let fanRpm: Int?
    let memTotal: Int64?
    let memAvailable: Int64?
    let swapTotal: Int64?
    let swapFree: Int64?
    let diskTotal: Int64
    let diskFree: Int64
    let memoryCgroup: Bool

    /// "Raspberry Pi 5" instead of "Raspberry Pi 5 Model B Rev 1.1".
    var shortModel: String {
        model.range(of: " Model ").map { String(model[..<$0.lowerBound]) } ?? model
    }

    var memUsed: Int64 { (memTotal ?? 0) - (memAvailable ?? 0) }
    var memUsedFraction: Double { memTotal.map { $0 > 0 ? Double(memUsed) / Double($0) : 0 } ?? 0 }
    var diskUsed: Int64 { diskTotal - diskFree }
    var diskUsedFraction: Double { diskTotal > 0 ? Double(diskUsed) / Double(diskTotal) : 0 }
}

struct NetInterface: Decodable, Identifiable {
    let name: String
    let state: String
    let carrier: Bool
    let speedMbps: Int?
    let mac: String
    let rxBytes: Int64
    let txBytes: Int64
    let addrs: [String]
    var id: String { name }
}

struct WiFi: Decodable {
    let ssid: String
    let signal: Int?
    let rate: String
    let channel: Int?
}

struct Ping: Decodable {
    let target: String
    let lossPct: Double
    let minMs: Double?
    let avgMs: Double?
    let maxMs: Double?
}

struct WAN: Decodable {
    let internet: Ping
    let gateway: Ping?
    let gatewayIp: String?
    let dev: String?
}

// MARK: - Docker

struct Container: Decodable, Identifiable {
    let id: String
    let name: String
    let image: String
    let state: String
    let health: String?
    let startedAt: Double?
    let finishedAt: Double?
    let exitCode: Int
    let restarts: Int
    let policy: String
    let network: String
    let project: String?
    let service: String?
    let ports: [String]
    let ips: [String]
    let tokenInArgs: Bool
    let pid: Int?
    /// From the `dev.labmonitor.web` label, if the container names its web port.
    let webPort: Int?
    /// Kernel counters for a running container (nil when stopped).
    let usage: ContainerUsage?

    /// Compose project, or nil for containers started by hand (`project` arrives as "").
    var projectName: String? { (project?.isEmpty ?? true) ? nil : project }
    var isRunning: Bool { state == "running" }
    var isCloudflared: Bool { image.contains("cloudflare/cloudflared") }
    var started: Date? { startedAt.map(Date.init(timeIntervalSince1970:)) }
    var finished: Date? { finishedAt.map(Date.init(timeIntervalSince1970:)) }
    /// Restart policy "no" means nobody expects it to be running.
    var expectedRunning: Bool { policy != "no" && !policy.isEmpty }

    var level: Level {
        if state == "running" {
            if health == "unhealthy" { return .bad }
            if health == "starting" { return .warn }
            return .ok
        }
        if state == "restarting" { return .warn }
        return expectedRunning ? .bad : .off
    }
}

/// Raw counters from the container's cgroup. RateTracker turns them into rates.
struct ContainerUsage: Decodable {
    let cpuUsec: Int64?        // total CPU time used, microseconds
    let memBytes: Int64?
    /// True when memory comes from the kernel's memory cgroup; false = sum of process memory (approximate).
    let memExact: Bool?
    let ioRead: Int64?
    let ioWrite: Int64?
    let pids: Int?
    /// nil for host-network containers: their traffic is the Pi's own.
    let netRx: Int64?
    let netTx: Int64?
}

// MARK: - Router

struct Router: Decodable {
    let container: String
    let lanIf: String
    let wanIf: String
    let lanAddr: String
    let lanNet: String
    let dnsmasqRunning: Bool
    let ipForward: Bool
    let leases: [Lease]
    let flows: [Flow]
    let conntrackCount: Int?
    let conntrackMax: Int?
    let rules: [String]
    let dnsQueries: [DNSQuery]
    let dhcpEvents: [DHCPEvent]

    var lanIP: String { String(lanAddr.split(separator: "/").first ?? "") }

    func lease(ip: String?) -> Lease? { leases.first { $0.ip == ip } }
    func flows(from ip: String) -> [Flow] { flows.filter { $0.src == ip } }
    func lookups(from ip: String) -> [DNSQuery] { dnsQueries.filter { $0.client == ip } }
}

struct Lease: Decodable, Identifiable {
    let expires: Int?
    let mac: String
    let ip: String
    let hostname: String?
    let reachability: String?
    var id: String { mac }
    var expiry: Date? { expires.map { Date(timeIntervalSince1970: Double($0)) } }
    /// Friendly device name from the MAC vendor prefix when DHCP gave no hostname.
    var displayName: String { hostname ?? Vendor.guess(mac: mac) ?? ip }
    var isReachable: Bool { ["REACHABLE", "DELAY", "PROBE", "STALE"].contains(reachability ?? "") }
}

struct Flow: Decodable, Identifiable {
    let proto: String
    let src: String?
    let dst: String?
    let sport: Int?
    let dport: Int?
    let state: String?
    let natIp: String?
    let assured: Bool
    let ttl: Int?
    var id: String { "\(proto)|\(src ?? "")|\(sport ?? 0)|\(dst ?? "")|\(dport ?? 0)" }
    var destination: String { "\(dst ?? "?")\(dport.map { ":\($0)" } ?? "")" }
    var service: String { Vendor.portName(dport, proto: proto) }
}

struct DNSQuery: Decodable, Identifiable {
    let t: Double?
    let type: String
    let name: String
    let client: String
    var id: String { "\(t ?? 0)|\(type)|\(name)" }
    var date: Date? { t.map(Date.init(timeIntervalSince1970:)) }
}

struct DHCPEvent: Decodable, Identifiable {
    let t: Double?
    let event: String
    let ip: String
    let mac: String?
    var id: String { "\(t ?? 0)|\(event)|\(ip)" }
    var date: Date? { t.map(Date.init(timeIntervalSince1970:)) }
}

// MARK: - Cloudflare

struct Tunnel: Decodable, Identifiable {
    let name: String
    let kind: String          // "container" | "systemd" | "unknown"
    let project: String?
    let state: String
    let startedAt: Double?
    let tokenInArgs: Bool
    let metrics: TunnelMetrics?
    let registeredLastDay: Int
    let terminatedLastDay: Int
    let recentIssues: [String]
    let latestVersion: String?
    var id: String { name }

    var isRunning: Bool { state == "running" || state.hasPrefix("active") }
    var isConnected: Bool { (metrics?.readyConnections ?? 0) > 0 }
    var authFailing: Bool { recentIssues.contains { $0.contains("Invalid tunnel secret") || $0.contains("Unauthorized") } }
    var isOutdated: Bool {
        guard let latest = latestVersion, let v = metrics?.version else { return latestVersion != nil }
        return v != latest
    }
    var level: Level {
        if !isRunning { return .off }
        if !isConnected || authFailing { return .bad }
        if (metrics?.readyConnections ?? 0) < 4 { return .warn }
        return .ok
    }
}

struct TunnelMetrics: Decodable {
    let codes: [String: Int]
    let locations: [String]
    let version: String?
    let concurrentRequests: Int?
    let haConnections: Int?
    let requestErrors: Int?
    let totalRequests: Int?
    let processStart: Double?
    let endpoint: String
    let ready: Bool
    let readyConnections: Int?
    let connectorId: String?

    /// Responses bucketed into 2xx / 3xx / 4xx / 5xx.
    var codeClasses: [CodeClass] {
        var b: [String: Int] = [:]
        for (code, n) in codes { b["\(code.prefix(1))xx", default: 0] += n }
        return ["2xx", "3xx", "4xx", "5xx"].map { CodeClass(label: $0, count: b[$0] ?? 0) }
    }

    struct CodeClass: Identifiable {
        let label: String
        let count: Int
        var id: String { label }
    }
    var count5xx: Int { codes.filter { $0.key.hasPrefix("5") }.map(\.value).reduce(0, +) }
}

// MARK: - Services

/// A service on the Pi: from services.toml, or auto-discovered from a Compose project.
struct Service: Decodable, Identifiable {
    let name: String
    let project: String?
    let source: String            // "config" | "installed" | "discovered"
    let containers: [String]
    let tunnel: String?
    let checks: [HTTPCheck]
    let updater: Updater?
    let minecraft: Minecraft?
    /// Port on the Pi (127.0.0.1) serving its web interface, if it has one.
    let webPort: Int?
    /// Set for apps installed by Lab Monitor: the folder name in ~/lab-apps.
    let appId: String?
    let about: String?
    let symbol: String?
    /// Which of its management commands the app has ("update", "uninstall", "start", "stop").
    let commands: [String]
    var id: String { name }
    var isDiscovered: Bool { source == "discovered" }
}

struct ServicesConfig: Decodable {
    let path: String
    let found: Bool
    let error: String?
}

struct HTTPCheck: Decodable, Identifiable {
    let name: String
    let url: String
    let status: Int?
    let latencyMs: Double?
    let ok: Bool
    var id: String { url }
}

struct Minecraft: Decodable {
    let port: Int
    let statusPort: Int?
    let level: String?
    let online: Bool
    let error: String?
    let latencyMs: Double?
    let playersOnline: Int?
    let playersMax: Int?
    let players: [String]?
    let version: String?
    let motd: String?
    let serverState: String?   // "awake" | "sleeping" | "stopped" (lazymc)
    let backupCount: Int
    let backupTotalBytes: Int64
    let latestBackup: Backup?

    struct Backup: Decodable {
        let name: String
        let t: Double
        let bytes: Int64
        var date: Date { Date(timeIntervalSince1970: t) }
    }
}

struct Updater: Decodable {
    let container: String
    let lastActivity: Double?
    let lastLine: String
    var date: Date? { lastActivity.map(Date.init(timeIntervalSince1970:)) }
}

// MARK: - Shared

/// One status scale used for every dot and badge in the app.
enum Level: Int, Comparable {
    case off, ok, warn, bad
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
}
