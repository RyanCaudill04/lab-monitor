import Foundation

/// One log line split into time, level and message, so the Logs screen can
/// show times in your time zone and pick out warnings and errors.
struct LogLine: Identifiable {
    enum Level: Int, Comparable {
        case plain, debug, info, warning, error
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    let id: Int
    let time: Date?
    let level: Level
    let message: String

    /// Parses `docker logs --timestamps` and `journalctl -o short-iso` output.
    static func parse(_ text: String) -> [LogLine] {
        text.split(separator: "\n", omittingEmptySubsequences: true).enumerated().map { i, raw in
            var rest = Substring(raw)
            let time = takeTimestamp(&rest)
            // journald "raspberrypi cloudflared[1510]: msg", or syslog-style "dnsmasq[24]: msg"
            if let r = rest.range(of: #"^(\S+ )?[\w.-]+\[\d+\]: "#, options: .regularExpression) {
                rest = rest[r.upperBound...]
            }
            // Many apps print their own timestamp too; drop the duplicate.
            var inner = rest
            if takeTimestamp(&inner) != nil { rest = inner }
            else if let r = rest.range(of: #"^\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2} "#, options: .regularExpression) {
                rest = rest[r.upperBound...]
            }
            let message = String(rest)
            return LogLine(id: i, time: time, level: level(of: message), message: message)
        }
    }

    private static func takeTimestamp(_ s: inout Substring) -> Date? {
        guard let space = s.firstIndex(of: " ") else { return nil }
        let token = String(s[..<space])
        guard token.count >= 20, token.first?.isNumber == true, let date = parseISO(token) else { return nil }
        s = s[s.index(after: space)...]
        return date
    }

    private static func parseISO(_ token: String) -> Date? {
        // Trim nanoseconds to milliseconds; ISO8601DateFormatter only reads 3 digits.
        let t = token.replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t)
    }

    /// The level comes from the line's leading tag ("WRN ...", "[ERROR] ...")
    /// or a `level=` field. Never from words in the message, so
    /// "WRN connection error" is a warning, not an error.
    private static func level(of message: String) -> Level {
        let upper = message.uppercased()
        let tag = upper.split(separator: " ", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "[]():")) } ?? ""
        let field = upper.range(of: #"LEVEL=\"?([A-Z]+)"#, options: .regularExpression)
            .map { String(upper[$0].drop(while: { $0 != "=" }).dropFirst().filter(\.isLetter)) }
        switch field ?? tag {
        case "ERR", "ERROR", "FATAL", "PANIC", "CRIT", "CRITICAL": return .error
        case "WRN", "WARN", "WARNING": return .warning
        case "INF", "INFO", "NOTICE": return .info
        case "DBG", "DEBUG", "TRACE": return .debug
        default: return .plain
        }
    }
}
