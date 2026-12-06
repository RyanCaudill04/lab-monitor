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

    /// Shares one SSH connection between polls and terminal tabs.
    private static var connectionSharing: [String] {
        let control = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ssh/labmon-%C").path
        return [
            "-o", "ConnectTimeout=5",
            "-o", "ServerAliveInterval=10",
            "-o", "ControlMaster=auto",
            "-o", "ControlPath=\(control)",
            "-o", "ControlPersist=120",
        ]
    }

    /// For background commands: never stop to ask a question.
    private var baseArguments: [String] {
        ["-o", "BatchMode=yes"] + Self.connectionSharing
    }

    /// Arguments for running `command` with your own pipes (e.g. streaming an upload).
    func arguments(for command: String) -> [String] {
        baseArguments + [host, command]
    }

    /// For an interactive terminal: prompts (host keys, passphrases) are allowed,
    /// and a terminal is always allocated.
    static func interactiveArguments(host: String) -> [String] {
        connectionSharing + ["-t", host]
    }

    /// For an app tunnel: forward 127.0.0.1:<local> on this Mac to 127.0.0.1:<remote> on the Pi.
    /// Both ends are loopback only, so nothing is opened up on either network.
    /// The tunnel gets its own connection (no ControlPath): through a shared master, ssh would
    /// hand the forward to the master and exit, so it couldn't be tracked or closed.
    static func forwardArguments(host: String, localPort: Int, remotePort: Int) -> [String] {
        ["-o", "BatchMode=yes", "-o", "ExitOnForwardFailure=yes", "-o", "ControlPath=none",
         "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=10",
         "-N", "-L", "127.0.0.1:\(localPort):127.0.0.1:\(remotePort)", host]
    }

    /// Runs `command` on the Pi, optionally piping `input` to its stdin.
    /// Cancelling the calling task kills ssh; so does running past `timeout`.
    func run(_ command: String, input: Data? = nil, timeout: TimeInterval = 25) async throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = baseArguments + [host, command]
        let stdout = Pipe(), stderr = Pipe(), stdin = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = stdin

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do { try process.run() } catch {
                        continuation.resume(throwing: error)
                        return
                    }
                    if let input { stdin.fileHandleForWriting.write(input) }
                    try? stdin.fileHandleForWriting.close()

                    // The timer only touches the process itself, so no state is shared between threads.
                    let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                    // Drain stderr on another thread so a full pipe can't deadlock us.
                    let errBox = DataBox()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global().async {
                        errBox.data = stderr.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                    group.wait()
                    process.waitUntilExit()
                    killer.cancel()

                    if process.terminationReason == .uncaughtSignal {
                        continuation.resume(throwing: SSHError.timedOut)   // killed: timeout or cancel
                    } else if process.terminationStatus == 0 {
                        continuation.resume(returning: outData)
                    } else {
                        continuation.resume(throwing: SSHError.failed(
                            status: process.terminationStatus,
                            stderr: String(decoding: errBox.data, as: UTF8.self)))
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    func runString(_ command: String, timeout: TimeInterval = 25) async throws -> String {
        String(decoding: try await run(command, timeout: timeout), as: UTF8.self)
    }
}

/// Holds stderr read on a helper thread; `DispatchGroup.wait()` orders the write before the read.
private final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// Single-quotes a value for a remote shell command line.
func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
