import SwiftUI

/// The things your containers actually serve: Minecraft (behind lazymc),
/// the web app and its auto-updater, and the local health endpoints.
struct ServicesView: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        if let s = monitor.snapshot {
            Page(title: "Services") {
                let issues = monitor.alerts(in: .services)
                if !issues.isEmpty { Card("Needs attention") { VStack(alignment: .leading, spacing: 6) { ForEach(issues) { AlertRow(alert: $0) } } } }
                HStack(alignment: .top, spacing: 14) {
                    if let mc = s.minecraft { minecraft(mc, s) }
                    VStack(spacing: 14) {
                        aiGateway(s)
                        healthChecks(s)
                    }
                }
            }
        }
    }

    private func minecraft(_ mc: Minecraft, _ s: Snapshot) -> some View {
        Card("Minecraft", subtitle: mc.version) {
            HStack(spacing: 10) {
                Image(systemName: mc.serverState == "awake" ? "sun.max.fill" : "moon.zzz.fill")
                    .font(.title).foregroundStyle(Theme.accent)
                    .frame(width: 48, height: 48)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(stateTitle(mc)).font(.title3.bold())
                    Text(stateDetail(mc)).font(.callout).foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Players", value: "\(mc.playersOnline ?? 0) / \(mc.playersMax ?? 0)")
                    Stat(label: "Status ping", value: Fmt.ms(mc.latencyMs), detail: "port \(mc.statusPort ?? mc.port)")
                }
                GridRow {
                    Stat(label: "World", value: mc.level ?? "—", detail: "server port \(mc.port)")
                    Stat(label: "MOTD", value: mc.motd ?? "—")
                }
                GridRow {
                    Stat(label: "Latest backup", value: Fmt.ago(mc.latestBackup?.date),
                         detail: mc.latestBackup.map { Fmt.bytes($0.bytes) })
                    Stat(label: "All backups", value: "\(mc.backupCount)", detail: Fmt.bytes(mc.backupTotalBytes))
                }
            }
            if let players = mc.players, !players.isEmpty {
                Text("Online: " + players.joined(separator: ", ")).font(.callout)
            }
            HStack(spacing: 8) {
                ForEach(["mc-server", "play", "admin", "cloudflared"], id: \.self) { name in
                    if let c = s.container(name) { Pill(text: name, level: c.level) }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func stateTitle(_ mc: Minecraft) -> String {
        if !mc.online { return "Not answering" }
        switch mc.serverState {
        case "awake": return "Awake"
        case "sleeping": return "Sleeping"
        default: return "Stopped"
        }
    }

    private func stateDetail(_ mc: Minecraft) -> String {
        if !mc.online { return mc.error ?? "lazymc didn't respond" }
        switch mc.serverState {
        case "sleeping": return "lazymc has paused Paper to save power. The first player to join wakes it."
        case "awake": return "Paper is running."
        default: return "lazymc is up, Paper isn't started. It launches when someone joins."
        }
    }

    private func aiGateway(_ s: Snapshot) -> some View {
        let ctrs = s.containers.filter { $0.projectName == "webapp" }
        return Card("Web app", subtitle: "\(ctrs.filter(\.isRunning).count)/\(ctrs.count) containers") {
            if let h = s.httpChecks.first(where: { $0.container == "webapp-api-1" }) {
                HStack {
                    StatusDot(level: h.ok ? .ok : .bad)
                    Text("Router /health")
                    Spacer()
                    Text(h.ok ? Fmt.ms(h.latencyMs) : "Not responding").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let u = s.updater {
                HStack(alignment: .top) {
                    StatusDot(level: (u.date.map { Date().timeIntervalSince($0) < 900 } ?? false) ? .ok : .warn)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-updater checked \(Fmt.ago(u.date))")
                        Text(u.lastLine.trimmingCharacters(in: .whitespaces)).font(Theme.mono).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            if let t = s.tunnels.first(where: { $0.project == "webapp" }) {
                HStack {
                    StatusDot(level: t.level)
                    Text("Tunnel \(t.name)")
                    Spacer()
                    Text("\(t.metrics?.readyConnections ?? 0) of 4 connections").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                ForEach(ctrs) { Pill(text: $0.service ?? $0.name, level: $0.level) }
            }
        }
    }

    private func healthChecks(_ s: Snapshot) -> some View {
        Card("Local health checks", subtitle: "run on the Pi") {
            ForEach(s.httpChecks) { c in
                HStack {
                    StatusDot(level: c.ok ? .ok : .bad)
                    VStack(alignment: .leading) {
                        Text(c.name)
                        Text(c.url).font(Theme.mono).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(c.status.map { "HTTP \($0)" } ?? "No response").font(.callout).foregroundStyle(.secondary)
                    Text(Fmt.ms(c.latencyMs)).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                }
            }
        }
    }
}
