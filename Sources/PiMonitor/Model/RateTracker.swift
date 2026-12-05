import Foundation

/// Turns the raw counters in consecutive snapshots into percentages, rates and history.
///
/// A plain value type with no I/O: feed it snapshots, read the results.
/// Snapshots older than the last one are ignored, so a late or duplicate poll can't
/// corrupt the rates.
struct RateTracker {
    private(set) var history = History()
    /// Total and per-core CPU %, from the jiffies difference between the last two snapshots.
    private(set) var cpuPercent: Double?
    private(set) var corePercents: [Double] = []
    /// Bytes per second for each network interface.
    private(set) var rates: [String: (rx: Double, tx: Double)] = [:]
    /// Latest per-container rates, keyed by container name.
    private(set) var containerRates: [String: ContainerRates] = [:]
    private var last: Snapshot?

    /// Returns false (and changes nothing) when `s` isn't newer than the last snapshot.
    @discardableResult
    mutating func ingest(_ s: Snapshot) -> Bool {
        if let last, s.t <= last.t { return false }
        let prev = last
        last = s
        let now = s.date
        let dt = prev.map { s.t - $0.t } ?? 0

        if let prev { cpu(from: prev.host, to: s.host) }
        history.record(Metric.cpu, cpuPercent, at: now)
        for (i, p) in corePercents.enumerated() { history.record(Metric.core(i), p, at: now) }
        history.record(Metric.temp, s.host.tempC, at: now)
        history.record(Metric.mem, s.host.memUsedFraction * 100, at: now)
        history.record(Metric.wanPing, s.wan.internet.avgMs, at: now)

        if let prev, dt > 0 {
            interfaceRates(from: prev, to: s, dt: dt)
            tunnelRates(from: prev, to: s, dt: dt, at: now)
        }
        if let r = s.router {
            // From the devices' point of view: the Pi *transmits* on the LAN port = devices download.
            history.record(Metric.lanDown, rates[r.lanIf]?.tx, at: now)
            history.record(Metric.lanUp, rates[r.lanIf]?.rx, at: now)
            history.record(Metric.wanDown, rates[r.wanIf]?.rx, at: now)
            history.record(Metric.wanUp, rates[r.wanIf]?.tx, at: now)
        }
        if let prev, dt > 0 { containerRates(from: prev, to: s, dt: dt) }
        for c in s.containers {
            let r = containerRates[c.name]
            history.record(Metric.containerCPU(c.name), r?.cpuPct, at: now)
            history.record(Metric.containerMem(c.name), c.usage?.memBytes.map(Double.init), at: now)
            history.record(Metric.containerDisk(c.name), r.map { $0.diskRead + $0.diskWrite }, at: now)
            history.record(Metric.containerNet(c.name), r?.netTotal, at: now)
        }
        return true
    }

    private mutating func cpu(from a: PiHost, to b: PiHost) {
        guard a.cpuJiffies.count == b.cpuJiffies.count else { return }
        let pcts = zip(a.cpuJiffies, b.cpuJiffies).map { x, y -> Double in
            let total = Double(y[0] - x[0]), idle = Double(y[1] - x[1])
            return total > 0 ? max(0, min(100, 100 * (1 - idle / total))) : 0
        }
        cpuPercent = pcts.first
        corePercents = Array(pcts.dropFirst())
    }

    private mutating func interfaceRates(from prev: Snapshot, to s: Snapshot, dt: Double) {
        for i in s.interfaces {
            guard let p = prev.interface(i.name) else { continue }
            rates[i.name] = (Double(max(0, i.rxBytes - p.rxBytes)) / dt,
                             Double(max(0, i.txBytes - p.txBytes)) / dt)
        }
    }

    /// CPU as a share of the whole Pi (all cores = 100 %), plus disk and network bytes/s.
    private mutating func containerRates(from prev: Snapshot, to s: Snapshot, dt: Double) {
        var out: [String: ContainerRates] = [:]
        for c in s.containers {
            guard let u = c.usage, let p = prev.container(c.name)?.usage else { continue }
            func rate(_ a: Int64?, _ b: Int64?) -> Double? {
                guard let a, let b, a >= b else { return nil }   // counter reset = container restarted
                return Double(a - b) / dt
            }
            let cpu = rate(u.cpuUsec, p.cpuUsec).map { $0 / 1e6 / Double(max(s.host.cpuCount, 1)) * 100 }
            out[c.name] = ContainerRates(cpuPct: cpu ?? 0,
                                         diskRead: rate(u.ioRead, p.ioRead) ?? 0, diskWrite: rate(u.ioWrite, p.ioWrite) ?? 0,
                                         netRx: rate(u.netRx, p.netRx), netTx: rate(u.netTx, p.netTx))
        }
        containerRates = out
    }

    /// Requests per minute from cloudflared's own counters. A counter that went
    /// backwards means the tunnel restarted, so that interval is skipped.
    private mutating func tunnelRates(from prev: Snapshot, to s: Snapshot, dt: Double, at now: Date) {
        for t in s.tunnels {
            guard let m = t.metrics, let pm = prev.tunnels.first(where: { $0.name == t.name })?.metrics,
                  let total = m.totalRequests, let ptotal = pm.totalRequests, total >= ptotal else { continue }
            history.record(Metric.tunnelReq(t.name), Double(total - ptotal) / dt * 60, at: now)
            history.record(Metric.tunnel5xx(t.name), Double(max(0, m.count5xx - pm.count5xx)) / dt * 60, at: now)
        }
    }
}

struct ContainerRates {
    var cpuPct: Double
    var diskRead: Double
    var diskWrite: Double
    /// nil for host-network containers.
    var netRx: Double?
    var netTx: Double?
    var netTotal: Double? { netRx.map { $0 + (netTx ?? 0) } }
}
