import CryptoKit
import Foundation

/// The history recorder that runs on the Pi all the time (recorder.py), so charts
/// cover the chosen window even when this app was closed.
///
/// The app keeps it up to date: when the copy on the Pi is missing or differs from the
/// one in this app (or the settings it records with changed), `install` copies it and
/// the collector it reuses to ~/.local/share/lab-monitor and restarts it.
@MainActor
struct PiRecorder {
    static let dir = "~/.local/share/lab-monitor"
    /// Points per series the Pi sends back; more would only be thinner lines.
    static let points = 240

    var ssh: SSHClient
    /// JSON settings the recorder runs with (router container, ping target).
    var config: String

    /// Changes whenever either script or the config changes, so the Pi gets the new one.
    var version: String {
        var hash = SHA256()
        hash.update(data: Monitor.collectorScript)
        hash.update(data: Monitor.recorderScript)
        hash.update(data: Data(config.utf8))
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    struct Result: Decodable {
        /// Seconds each point averages.
        var bucket: Double
        var series: [String: [[Double]]]
        /// The installed recorder's version; empty when it isn't installed.
        var version: String

        var samples: [String: [Sample]] {
            series.mapValues { $0.compactMap { p in
                p.count == 2 ? Sample(date: Date(timeIntervalSince1970: p[0]), value: p[1]) : nil
            } }
        }
    }

    /// The last `window` seconds from the Pi, installing or updating the recorder first if needed.
    func load(window: TimeInterval) async throws -> Result {
        let result = try await query(window: window)
        if result.version == version { return result }
        try await install()
        return try await query(window: window)
    }

    private func query(window: TimeInterval) async throws -> Result {
        let empty = #"{"bucket":60,"series":{},"version":""}"#
        let cmd = "if [ -f \(Self.dir)/recorder.py ]; then python3 \(Self.dir)/recorder.py query \(Int(window)) \(Self.points); "
            + "else echo \(shellQuote(empty)); fi"
        return try JSONDecoder().decode(Result.self, from: try await ssh.run(cmd, timeout: 30))
    }

    private func install() async throws {
        let d = Self.dir
        for (name, script) in [("collector", Monitor.collectorScript), ("recorder", Monitor.recorderScript)] {
            _ = try await ssh.run("mkdir -p \(d) && cat > \(d)/\(name).py.new && mv \(d)/\(name).py.new \(d)/\(name).py",
                                  input: script, timeout: 30)
        }
        _ = try await ssh.run("python3 \(d)/recorder.py install \(shellQuote(config)) \(version)", timeout: 30)
    }
}
