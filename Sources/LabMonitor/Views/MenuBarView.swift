import SwiftUI

/// The compact panel under the menu bar icon.
struct MenuBarView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let s = monitor.snapshot {
                readouts(s.host)
                lan(s)
                section("Tunnels") {
                    ForEach(s.tunnels.filter(\.isRunning)) { t in
                        StatusRow(level: t.level, name: t.name,
                                  value: t.isConnected ? String(format: "%.0f req/min", monitor.history.last(Metric.tunnelReq(t.name)) ?? 0) : "Not connected")
                    }
                }
                section("Apps") {
                    ForEach(s.services) { StatusRow(level: $0.level(in: s, stopped: monitor.settings.stoppedApps), name: $0.name, value: $0.summary(in: s)) }
                }
                if !monitor.problems.isEmpty {
                    section("Needs attention") {
                        ForEach(monitor.problems.prefix(3)) { a in
                            Label(a.title, systemImage: a.severity.symbol)
                                .foregroundStyle(.primary, a.severity.color)
                                .lineLimit(1)
                        }
                    }
                }
            } else {
                Text(monitor.connectionSummary).foregroundStyle(.secondary).padding(.vertical, 20)
            }
            Hairline()
            HStack(spacing: 8) {
                Button("Open Lab Monitor") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.action)
                Button { monitor.refreshNow() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.icon)
                    .help("Refresh now")
                    .accessibilityLabel("Refresh now")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.smallQuietAction)
            }
        }
        .font(.callout)
        .padding(16)
        .frame(width: 340)
        .tint(Theme.accent)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable().frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(monitor.snapshot?.host.hostname ?? settings.sshHost).font(.headline)
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            SettingsLink { Image(systemName: "gearshape") }
                .buttonStyle(.icon)
                .accessibilityLabel("Settings")
        }
    }

    private var summary: String {
        let n = monitor.problems.count
        let up = monitor.snapshot.map { ", up \(Fmt.duration($0.host.uptimeS))" } ?? ""
        return (n == 0 ? "All good" : Fmt.count(n, "issue")) + up
    }

    private func readouts(_ h: PiHost) -> some View {
        HStack(spacing: 14) {
            mini("CPU", Fmt.pct(monitor.cpuPercent), (monitor.cpuPercent ?? 0) / 100, Theme.series1)
            mini("Temp", String(format: "%.0f°", h.tempC), min(h.tempC / 85, 1), h.tempC >= settings.alerts.value(.temperature) ? Theme.warning : Theme.series2)
            mini("Memory", Fmt.pct(h.memUsedFraction * 100), h.memUsedFraction, Theme.series1)
            mini("Disk", Fmt.pct(h.diskUsedFraction * 100), h.diskUsedFraction, Theme.series1)
        }
    }

    private func mini(_ label: String, _ value: String, _ fraction: Double, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
            Meter(fraction: fraction, tint: tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lan(_ s: Snapshot) -> some View {
        let leases = s.router?.leases ?? []
        let title = leases.count == 1 ? settings.name(for: leases[0]) : leases.isEmpty ? "No devices" : Fmt.count(leases.count, "device")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconTile(symbol: leases.first.map { Vendor.symbol(for: settings.name(for: $0)) } ?? "cable.connector", size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.semibold)
                    Text(leases.first.map { "\($0.isReachable ? "Online" : "Idle") at \($0.ip)" } ?? "Waiting for DHCP")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("↓ \(Fmt.rate(monitor.history.last(Metric.lanDown)))")
                    Text("↑ \(Fmt.rate(monitor.history.last(Metric.lanUp)))").foregroundStyle(.secondary)
                }
                .font(.caption).monospacedDigit()
            }
            Sparkline(samples: monitor.history[Metric.lanDown]).frame(height: 26)
            Text("Internet ping \(Fmt.ms(s.wan.internet.avgMs)), Wi‑Fi signal \(s.wifi?.signal.map { "\($0)%" } ?? "unknown")")
                .font(.caption).foregroundStyle(.secondary)
        }
        .well(padding: 10)
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}
