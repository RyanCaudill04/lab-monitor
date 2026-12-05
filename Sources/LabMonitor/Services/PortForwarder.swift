import AppKit
import Foundation
import Observation

/// Opens an app's web interface through an SSH tunnel: the Pi's 127.0.0.1:<port>
/// appears on this Mac as http://localhost:<port>. Apps stay unreachable from the
/// network, and browsers treat localhost as secure (Vaultwarden needs that).
@MainActor
@Observable
final class PortForwarder {
    @ObservationIgnored private var tunnels: [Int: (process: Process, localPort: Int)] = [:]
    @ObservationIgnored private var quitObserver: NSObjectProtocol?

    init() {
        // Tunnels are child ssh processes; close them when the app quits.
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.closeAll() } }
    }

    /// Makes sure a tunnel to `remotePort` is up, then opens it in the default browser.
    func open(remotePort: Int, host: String) async throws {
        let local = try await ensureTunnel(remotePort: remotePort, host: host)
        NSWorkspace.shared.open(URL(string: "http://localhost:\(local)")!)
    }

    func ensureTunnel(remotePort: Int, host: String) async throws -> Int {
        if let t = tunnels[remotePort], t.process.isRunning { return t.localPort }
        let local = Self.isFree(remotePort) ? remotePort : try Self.freePort()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = SSHClient.forwardArguments(host: host, localPort: local, remotePort: remotePort)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        tunnels[remotePort] = (process, local)

        // Wait (up to ~5 s) until the forwarded port accepts connections.
        for _ in 0..<50 {
            if !process.isRunning { break }
            if Self.accepts(local) { return local }
            try await Task.sleep(for: .milliseconds(100))
        }
        process.terminate()
        tunnels[remotePort] = nil
        throw ForwardError.notReachable(remotePort)
    }

    func closeAll() {
        for t in tunnels.values where t.process.isRunning { t.process.terminate() }
        tunnels.removeAll()
    }

    enum ForwardError: LocalizedError {
        case notReachable(Int), noFreePort
        var errorDescription: String? {
            switch self {
            case .notReachable(let p): return "Couldn't reach port \(p) on the Pi. Is the app running?"
            case .noFreePort: return "No free local port for the tunnel."
            }
        }
    }

    // MARK: Ports on this Mac

    static func isFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = loopback(port)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    static func freePort() throws -> Int {
        for p in 49152...65000 where isFree(p) { return p }
        throw ForwardError.noFreePort
    }

    static func accepts(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = loopback(port)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    private static func loopback(_ port: Int) -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return addr
    }
}
