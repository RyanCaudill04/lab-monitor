import Foundation

enum SSHError: LocalizedError {
    case failed(status: Int32, stderr: String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .failed(let status, let stderr):
            let msg = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return msg.isEmpty ? "ssh exited with status \(status)" : msg
        case .timedOut:
            return "ssh timed out"
        }
    }
}

/// Runs commands on the Pi through the system `ssh`, so it reuses the
/// `Host raspberrypi` entry and key from ~/.ssh/config. Nothing else to configure.
///
/// ControlMaster keeps one SSH connection open between polls, so each poll
/// skips the handshake (≈ 300 ms saved every few seconds).
struct SSHClient {
    var host: String

    private var baseArguments: [String] {
        let control = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ssh/pimon-%C").path
        return [
            "-o", "BatchMode=yes",        // never hang on a password prompt
            "-o", "ConnectTimeout=5",
            "-o", "ServerAliveInterval=10",
            "-o", "ControlMaster=auto",
            "-o", "ControlPath=\(control)",
            "-o", "ControlPersist=120",
        ]
    }

    /// Runs `command` on the Pi, optionally piping `input` to its stdin.
    func run(_ command: String, input: Data? = nil, timeout: TimeInterval = 25) async throws -> Data {
        let args = baseArguments + [host, command]
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
                process.arguments = args
                let stdout = Pipe(), stderr = Pipe(), stdin = Pipe()
                process.standardOutput = stdout
                process.standardError = stderr
                process.standardInput = stdin

                do { try process.run() } catch {
                    continuation.resume(throwing: error)
                    return
                }
                if let input { stdin.fileHandleForWriting.write(input) }
                try? stdin.fileHandleForWriting.close()

                var timedOut = false
                let killer = DispatchWorkItem {
                    if process.isRunning { timedOut = true; process.terminate() }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                // Drain stderr on another thread so a full pipe can't deadlock us.
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errData = stderr.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                killer.cancel()

                if timedOut {
                    continuation.resume(throwing: SSHError.timedOut)
                } else if process.terminationStatus == 0 {
                    continuation.resume(returning: outData)
                } else {
                    continuation.resume(throwing: SSHError.failed(
                        status: process.terminationStatus,
                        stderr: String(decoding: errData, as: UTF8.self)))
                }
            }
        }
    }

    func runString(_ command: String, timeout: TimeInterval = 25) async throws -> String {
        String(decoding: try await run(command, timeout: timeout), as: UTF8.self)
    }
}

/// Single-quotes a value for a remote shell command line.
func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
