import SwiftUI

enum NavSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case containers = "Containers"
    case router = "Router"
    case cloudflare = "Cloudflare"
    case services = "Services"
    case system = "System"
    case logs = "Logs"
    case alerts = "Alerts"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .containers: return "shippingbox"
        case .router: return "wifi.router"
        case .cloudflare: return "cloud"
        case .services: return "gamecontroller"
        case .system: return "cpu"
        case .logs: return "text.alignleft"
        case .alerts: return "bell"
        }
    }
}

struct ContentView: View {
    @Environment(Monitor.self) private var monitor
    @State private var selection: NavSection? = .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section(monitor.snapshot?.host.hostname ?? "raspberrypi") {
                    ForEach(NavSection.allCases) { s in
                        Label(s.rawValue, systemImage: s.symbol)
                            .badge(badge(for: s))
                            .tag(s)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            Group {
                if monitor.snapshot == nil {
                    if case .failed(let msg) = monitor.connection {
                        ContentUnavailableView("Can't reach the Pi", systemImage: "wifi.exclamationmark",
                                               description: Text(msg))
                    } else {
                        Waiting()
                    }
                } else {
                    switch selection ?? .overview {
                    case .overview: OverviewView(go: { selection = $0 })
                    case .containers: ContainersView()
                    case .router: RouterView()
                    case .cloudflare: CloudflareView()
                    case .services: ServicesView()
                    case .system: SystemView()
                    case .logs: LogsView()
                    case .alerts: AlertsView()
                    }
                }
            }
            .toolbar { MainToolbar() }
        }
    }

    private func badge(for s: NavSection) -> Int {
        switch s {
        case .alerts: return monitor.alerts.filter { $0.severity >= .warning }.count
        case .containers: return monitor.alerts(in: .containers).count
        case .router: return monitor.alerts(in: .router).count
        case .cloudflare: return monitor.alerts(in: .cloudflare).filter { $0.severity >= .warning }.count
        case .services: return monitor.alerts(in: .services).count
        default: return 0
        }
    }
}

struct SidebarFooter: View {
    @Environment(Monitor.self) private var monitor
    var body: some View {
        if let h = monitor.snapshot?.host {
            VStack(alignment: .leading, spacing: 2) {
                Text(h.model.replacingOccurrences(of: " Model B Rev 1.1", with: ""))
                Text(h.os)
                Text("Up \(Fmt.duration(h.uptimeS))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    var body: some ToolbarContent {
        ToolbarItem(placement: .status) {
            HStack(spacing: 6) {
                StatusDot(level: connectionLevel)
                Text(settings.sshHost).font(.callout.weight(.medium))
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .help(helpText)
        }
        ToolbarItem {
            Picker("Refresh", selection: Bindable(settings).interval) {
                Text("3s").tag(3.0)
                Text("5s").tag(5.0)
                Text("15s").tag(15.0)
                Text("1m").tag(60.0)
            }
            .pickerStyle(.segmented)
            .help("How often to poll the Pi")
        }
        ToolbarItem {
            Button { monitor.refreshNow() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }
    }

    private var connectionLevel: Level {
        switch monitor.connection {
        case .connected: return .ok
        case .connecting: return .warn
        case .failed: return .bad
        }
    }
    private var statusText: String {
        switch monitor.connection {
        case .connecting: return "connecting…"
        case .failed: return "unreachable"
        case .connected:
            return "updated \(Fmt.ago(monitor.lastUpdated))"
        }
    }
    private var helpText: String {
        let poll = monitor.lastPollDuration.map { String(format: "%.1f s per poll", $0) } ?? ""
        let collector = monitor.snapshot.map { "collector \($0.collectorMs) ms" } ?? ""
        return [poll, collector].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
