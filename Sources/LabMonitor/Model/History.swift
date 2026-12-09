import Foundation

struct Sample: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Fixed-size time series. Keeps the newest `capacity` samples (1 h at 5 s polls).
struct Series {
    private(set) var samples: [Sample] = []
    var capacity = 720

    init() {}

    init(samples: [Sample]) {
        self.samples = samples
        capacity = Swift.max(capacity, samples.count)
    }

    mutating func append(_ value: Double?, at date: Date) {
        guard let value, value.isFinite else { return }
        samples.append(Sample(date: date, value: value))
        if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
    }

    var last: Double? { samples.last?.value }
    var max: Double? { samples.map(\.value).max() }

    /// Mean of the samples between `from` and `to` seconds ago.
    func mean(from: TimeInterval, to: TimeInterval, now: Date = Date()) -> Double? {
        let window = samples.filter {
            let age = now.timeIntervalSince($0.date)
            return age >= to && age <= from
        }
        guard !window.isEmpty else { return nil }
        return window.map(\.value).reduce(0, +) / Double(window.count)
    }
}

/// Every chart in the app reads from here. Keys are free-form so containers and
/// tunnels can add their own series ("tunnel.req.cloudflared", ...).
struct History {
    private(set) var storage: [String: Series] = [:]

    mutating func record(_ key: String, _ value: Double?, at date: Date) {
        storage[key, default: Series()].append(value, at: date)
    }

    subscript(key: String) -> [Sample] { storage[key]?.samples ?? [] }
    func last(_ key: String) -> Double? { storage[key]?.last }
    func series(_ key: String) -> Series { storage[key] ?? Series() }

    /// What charts show: the Pi's record for the window (one point per `bucket` seconds),
    /// then the app's own readings from after the Pi's last bucket. The newest live reading
    /// always comes last, so `last(_:)` is the value right now, not a bucket's average.
    /// With nothing from the Pi yet, it's just the app's readings.
    static func merged(pi: [String: [Sample]], bucket: TimeInterval, live: History,
                       window: TimeInterval, now: Date = Date()) -> History {
        let start = now.addingTimeInterval(-window)
        var out = History()
        for key in Set(pi.keys).union(live.storage.keys) {
            let older = (pi[key] ?? []).filter { $0.date >= start }
            let recent = live[key].filter { $0.date >= start }
            guard let lastPi = older.last?.date else {
                out.storage[key] = Series(samples: recent)
                continue
            }
            var newer = recent.filter { $0.date >= lastPi.addingTimeInterval(bucket) }
            if newer.isEmpty, let now = recent.last, now.date > lastPi { newer = [now] }
            out.storage[key] = Series(samples: older + newer)
        }
        return out
    }
}

enum Metric {
    static let cpu = "host.cpu"
    static let temp = "host.temp"
    static let mem = "host.mem"
    static let lanDown = "router.lan.down"   // Pi -> LAN devices (bytes/s)
    static let lanUp = "router.lan.up"       // LAN devices -> Pi
    static let wanDown = "router.wan.down"
    static let wanUp = "router.wan.up"
    static let wanPing = "router.wan.ping"
    static func core(_ i: Int) -> String { "host.core.\(i)" }
    static func tunnelReq(_ name: String) -> String { "tunnel.req.\(name)" }     // requests / min
    static func tunnel5xx(_ name: String) -> String { "tunnel.5xx.\(name)" }
    static func containerCPU(_ name: String) -> String { "ctr.cpu.\(name)" }    // % of the whole Pi
    static func containerMem(_ name: String) -> String { "ctr.mem.\(name)" }    // bytes
    static func containerDisk(_ name: String) -> String { "ctr.disk.\(name)" }  // read + write, bytes/s
    static func containerNet(_ name: String) -> String { "ctr.net.\(name)" }    // rx + tx, bytes/s
}
