import Foundation

/// All number/date formatting in one place so every screen reads the same.
enum Fmt {
    static func bytes(_ n: Int64?) -> String {
        guard let n else { return "—" }
        if n == 0 { return "0 B" }   // ByteCountFormatter says "Zero KB"
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .decimal)
    }
    static func bytes(_ n: Int?) -> String { bytes(n.map(Int64.init)) }

    static func rate(_ bytesPerSec: Double?) -> String {
        guard let b = bytesPerSec else { return "—" }
        let bits = b * 8
        switch bits {
        case ..<1_000: return String(format: "%.0f b/s", bits)
        case ..<1_000_000: return String(format: "%.0f kb/s", bits / 1_000)
        case ..<1_000_000_000: return String(format: "%.1f Mb/s", bits / 1_000_000)
        default: return String(format: "%.2f Gb/s", bits / 1_000_000_000)
        }
    }

    /// Bytes per second, for disk and per-container traffic ("1.2 MB/s").
    static func byteRate(_ bytesPerSec: Double?) -> String {
        guard let b = bytesPerSec else { return "—" }
        return b < 1 ? "0 B/s" : bytes(Int64(b)) + "/s"
    }

    /// Number and unit separately, for big readouts: (value: "16", unit: "kb/s").
    static func rateParts(_ bytesPerSec: Double?) -> (value: String, unit: String) {
        let parts = rate(bytesPerSec).split(separator: " ", maxSplits: 1).map(String.init)
        return (parts.first ?? "—", parts.count > 1 ? parts[1] : "")
    }

    /// "1 device", "3 devices". Pass `plural` for irregular words.
    static func count(_ n: Int, _ singular: String, plural: String? = nil) -> String {
        "\(n) \(n == 1 ? singular : (plural ?? singular + "s"))"
    }

    static func pct(_ v: Double?, digits: Int = 0) -> String {
        guard let v else { return "—" }
        return String(format: "%.\(digits)f%%", v)
    }
    static func temp(_ c: Double) -> String { String(format: "%.1f °C", c) }
    static func ms(_ v: Double?) -> String { v.map { String(format: $0 < 10 ? "%.1f ms" : "%.0f ms", $0) } ?? "—" }
    static func hex(_ v: Int) -> String { "0x" + String(v, radix: 16) }
    static func int(_ v: Int?) -> String { v.map { $0.formatted() } ?? "—" }

    static func duration(_ seconds: Double) -> String {
        var s = Int(seconds)
        let w = s / 604_800; s %= 604_800
        let d = s / 86_400; s %= 86_400
        let h = s / 3_600; s %= 3_600
        let m = s / 60
        if w > 0 { return "\(w)w \(d)d \(h)h" }
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let s = now.timeIntervalSince(date)
        if s < 5 { return "just now" }
        if s < 60 { return "\(Int(s)) s ago" }
        return duration(s) + " ago"
    }

    static func until(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let s = date.timeIntervalSince(now)
        return s <= 0 ? "expired" : "in " + duration(s)
    }

    /// "14:07", for chart-adjacent lists where seconds are noise.
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// "Tue 14:07", for charts that span days.
    static let dayClock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return f
    }()

    /// "3 Dec", for charts that span weeks.
    static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        return f
    }()

    /// Chart axis labels: the clock within a day, the weekday within a week, the date beyond.
    static func axisTime(window: TimeInterval) -> DateFormatter {
        window > 7 * 86400 ? day : window > 86400 ? dayClock : clock
    }

    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

/// Redacts token-shaped strings from text that came off the Pi (container logs).
func redactSecrets(_ text: String) -> String {
    let patterns = [#"eyJ[A-Za-z0-9_\-=.]{20,}"#, #"(?i)(token|secret|password|api[_-]?key)(["'=: ]+)\S+"#]
    var out = text
    for p in patterns {
        out = out.replacingOccurrences(of: p, with: p.hasPrefix("(?i)") ? "$1$2<redacted>" : "<redacted>",
                                       options: .regularExpression)
    }
    return out
}
