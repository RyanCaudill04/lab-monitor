import Foundation
import Observation

/// Copies files from this Mac into ~/media on the Pi, and hands torrents to Transmission.
/// Uploads stream `tar` through `ssh`; the bytes passing through give the progress bar.
@MainActor
@Observable
final class MediaUploader {
    private let monitor: Monitor
    /// Bytes sent and the total, while an upload runs.
    private(set) var progress: (sent: Int64, total: Int64)?
    private(set) var bytesPerSecond: Double?
    @ObservationIgnored private var processes: [Process] = []
    @ObservationIgnored private var cancelled = false

    var isUploading: Bool { progress != nil }

    init(monitor: Monitor) {
        self.monitor = monitor
        // Writing to an ssh that has gone away must be an error, not the end of the app.
        signal(SIGPIPE, SIG_IGN)
    }

    /// Uploads `items` (files or folders) into the library. Throws with the Pi's message on failure.
    func upload(_ items: [URL], to library: MediaLibrary) async throws {
        let total = MediaTransfer.totalSize(items)
        progress = (0, total)
        bytesPerSecond = nil
        cancelled = false
        defer { progress = nil; bytesPerSecond = nil; processes = [] }

        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = MediaTransfer.tarArguments(items)
        tar.environment = ["COPYFILE_DISABLE": "1"]   // no ._ AppleDouble files
        let ssh = Process()
        ssh.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        ssh.arguments = monitor.ssh.arguments(for: MediaTransfer.uploadCommand(library))

        let tarOut = Pipe(), tarErr = Pipe(), sshIn = Pipe(), sshErr = Pipe()
        tar.standardOutput = tarOut
        tar.standardError = tarErr
        ssh.standardInput = sshIn
        ssh.standardOutput = FileHandle.nullDevice
        ssh.standardError = sshErr
        try ssh.run()
        try tar.run()
        processes = [tar, ssh]

        let report: @Sendable (Int64, Double) -> Void = { [weak self] sent, rate in
            Task { @MainActor in
                guard let self, self.progress != nil else { return }
                self.progress = (min(sent, total), total)
                self.bytesPerSecond = rate
            }
        }

        let errors: (tar: String, ssh: String) = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                // Drain stderr on their own threads so a chatty process can't block.
                let group = DispatchGroup()
                var tarMessage = Data(), sshMessage = Data()
                group.enter(); DispatchQueue.global().async { tarMessage = tarErr.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter(); DispatchQueue.global().async { sshMessage = sshErr.fileHandleForReading.readDataToEndOfFile(); group.leave() }

                let reader = tarOut.fileHandleForReading, writer = sshIn.fileHandleForWriting
                let start = Date()
                var sent: Int64 = 0, lastReport = Date.distantPast
                while true {
                    let chunk = reader.availableData
                    if chunk.isEmpty { break }
                    do { try writer.write(contentsOf: chunk) } catch { break }   // ssh ended early
                    sent += Int64(chunk.count)
                    if Date().timeIntervalSince(lastReport) > 0.25 {
                        lastReport = Date()
                        report(sent, Double(sent) / max(Date().timeIntervalSince(start), 0.001))
                    }
                }
                try? writer.close()
                if tar.isRunning { tar.terminate() }
                tar.waitUntilExit()
                ssh.waitUntilExit()
                group.wait()
                done.resume(returning: (String(decoding: tarMessage, as: UTF8.self), String(decoding: sshMessage, as: UTF8.self)))
            }
        }

        if cancelled { throw UploadError.cancelled }
        guard tar.terminationStatus == 0, ssh.terminationStatus == 0 else {
            let message = [errors.ssh, errors.tar].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            throw UploadError.failed(redactSecrets(message ?? "The upload stopped (ssh exited with \(ssh.terminationStatus))."))
        }
    }

    /// Stops the upload. The Pi removes the partial copy, so the library is untouched.
    func cancel() {
        cancelled = true
        for p in processes where p.isRunning { p.terminate() }
    }

    /// Adds a torrent to Transmission, saving into the library when done. Returns its name.
    func addTorrent(_ source: MediaTransfer.TorrentSource, to library: MediaLibrary, rpcPort: Int) async throws -> String {
        let body = MediaTransfer.torrentRequest(source, library: library)
        let answer = try await monitor.ssh.run(MediaTransfer.torrentCommand(rpcPort: rpcPort), input: body, timeout: 30)
        return try MediaTransfer.torrentResult(answer).get()
    }

    enum UploadError: LocalizedError {
        case cancelled, failed(String)
        var errorDescription: String? {
            switch self {
            case .cancelled: return "Upload cancelled. Nothing was added."
            case .failed(let m): return m
            }
        }
    }
}
