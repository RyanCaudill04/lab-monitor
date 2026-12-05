import SwiftUI

/// The services on the Pi, from ~/.config/lab-monitor/services.toml plus any
/// Compose project not listed there. One generic card each; services with a
/// [service.minecraft] table also get the Minecraft panel.
struct ServicesView: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        if let s = monitor.snapshot {
            Page(title: "Services", subtitle: subtitle(s)) {
                let issues = monitor.alerts(in: .services)
                if !issues.isEmpty {
                    Card("Needs attention") {
                        VStack(alignment: .leading, spacing: 6) { ForEach(issues) { AlertRow(alert: $0) } }
                    }
                }
                ForEach(s.services) { ServiceCard(service: $0, snapshot: s) }
                if s.services.isEmpty {
                    ContentUnavailableView("No services yet", systemImage: "square.stack.3d.up",
                                           description: Text("Docker Compose projects appear here automatically."))
                        .well()
                }
            }
        }
    }

    private func subtitle(_ s: Snapshot) -> String {
        let cfg = s.servicesConfig
        if let error = cfg.error { return "services.toml couldn't be read: \(error)" }
        let listed = s.services.filter { !$0.isDiscovered }.count
        let discovered = s.services.count - listed
        return cfg.found ? "\(listed) from services.toml" + (discovered > 0 ? ", \(discovered) discovered" : "")
                         : "All discovered. Add \(cfg.path) to name them and add health checks."
    }
}

struct ServiceCard: View {
    @Environment(Monitor.self) private var monitor
    var service: Service
    var snapshot: Snapshot

    var body: some View {
        let tunnel = snapshot.tunnel(for: service)
        Card {
            HStack(spacing: 12) {
                IconTile(symbol: service.minecraft != nil ? "gamecontroller.fill" : "square.stack.3d.up.fill", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(service.name).font(.system(size: 17, weight: .semibold))
                        if service.isDiscovered { Badge(text: "Discovered") }
                    }
                    Text(service.summary(in: snapshot)).font(Theme.label).foregroundStyle(.secondary)
                }
                Spacer()
                StatusDot(level: service.level(in: snapshot), size: 10)
            }

            if let mc = service.minecraft { MinecraftPanel(mc: mc) }

            if !service.checks.isEmpty || tunnel != nil || service.updater != nil {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(service.checks) { c in
                        StatusRow(level: c.ok ? .ok : .bad, name: c.name,
                                  value: c.ok ? Fmt.ms(c.latencyMs) : (c.status.map { "HTTP \($0)" } ?? "Not responding"))
                    }
                    if let t = tunnel {
                        StatusRow(level: t.level, name: "Tunnel \(t.name)",
                                  value: t.isConnected ? "\(t.metrics?.readyConnections ?? 0) of 4 connected" : "Not connected")
                    }
                    if let u = service.updater {
                        StatusRow(level: (u.date.map { Date().timeIntervalSince($0) < 900 } ?? false) ? .ok : .warn,
                                  name: "Auto-updater", value: "checked \(Fmt.ago(u.date))")
                    }
                }
            }

            HStack(spacing: 8) {
                ForEach(service.containerList(in: snapshot)) { Pill(text: $0.name, level: $0.level) }
            }
        }
    }
}

/// Extras for a Minecraft server behind lazymc: sleep state, players, backups.
private struct MinecraftPanel: View {
    var mc: Minecraft

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: mc.serverState == "awake" ? "sun.max.fill" : "moon.zzz.fill")
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(stateDetail).font(Theme.label).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Players", value: "\(mc.playersOnline ?? 0) of \(mc.playersMax ?? 0)",
                         detail: (mc.players ?? []).isEmpty ? nil : mc.players!.joined(separator: ", "))
                    Stat(label: "Version", value: mc.version ?? "—")
                    Stat(label: "Latest backup", value: Fmt.ago(mc.latestBackup?.date), detail: mc.latestBackup.map { Fmt.bytes($0.bytes) })
                    Stat(label: "All backups", value: "\(mc.backupCount)", detail: Fmt.bytes(mc.backupTotalBytes))
                }
            }
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var stateDetail: String {
        if !mc.online { return "Not answering: \(mc.error ?? "lazymc didn't respond")" }
        switch mc.serverState {
        case "sleeping": return "Sleeping. lazymc paused the server; the first player to join wakes it."
        case "awake": return "Awake and running."
        default: return "Stopped. lazymc starts it when someone joins."
        }
    }
}
