import SwiftUI

enum NavSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case alerts = "Alerts"
    case router = "Pi router"
    case devices = "Devices"
    case cloudflare = "Cloudflare"
    case apps = "Apps"
    case containers = "Containers"
    case usage = "Usage"
    case system = "System"
    case storage = "Storage"
    case logs = "Logs"
    case terminal = "Terminal"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .alerts: return "bell"
        case .router: return "wifi.router"
        case .devices: return "display.2"
        case .cloudflare: return "cloud"
        case .apps: return "square.grid.3x3"
        case .containers: return "shippingbox"
        case .usage: return "chart.bar.xaxis"
        case .system: return "cpu"
        case .storage: return "internaldrive"
        case .logs: return "text.alignleft"
        case .terminal: return "terminal"
        }
    }
}

/// Window layout: sidebar on the frame, one rounded canvas for content.
struct ContentView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppManager.self) private var apps
    @State private var selection: NavSection

    init(initialSelection: NavSection = .overview) {
        _selection = State(initialValue: initialSelection)
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: $selection)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
                .padding([.top, .bottom, .trailing], 8)
        }
        .background(Theme.frame)
        .ignoresSafeArea()
        .font(Theme.body)
        .tint(Theme.accent)
        .dialogHost()
        // Install results, upload results and errors from any screen.
        .onChange(of: apps.notice?.id) {
            guard let notice = apps.notice else { return }
            Dialogs.shared.alert(notice.title, notice.message, symbol: "info.circle")
            apps.notice = nil
        }
    }

    @ViewBuilder private var detail: some View {
        if monitor.snapshot == nil {
            if case .failed(let msg) = monitor.connection {
                EmptyState("Can't reach the Pi", symbol: "wifi.exclamationmark", message: msg,
                           actionTitle: "Try again") { monitor.refreshNow() }
            } else {
                Waiting()
            }
        } else {
            switch selection {
            case .overview: OverviewView(go: { selection = $0 })
            case .alerts: AlertsView()
            case .router: RouterView()
            case .devices: DevicesView()
            case .cloudflare: CloudflareView()
            case .apps: AppsView()
            case .containers: ContainersView()
            case .usage: UsageView()
            case .system: SystemView(go: { selection = $0 })
            case .storage: StorageView()
            case .logs: LogsView()
            case .terminal: TerminalScreen()
            }
        }
    }
}

struct Sidebar: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Binding var selection: NavSection

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // App identity under the traffic lights
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                    .resizable().frame(width: 30, height: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lab Monitor").font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 5) {
                        StatusDot(level: monitor.worstLevel == .off ? .warn : monitor.worstLevel, size: 6)
                        Text(statusLine).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 46)
            .padding(.bottom, 18)

            row(.overview)
            row(.alerts)
            heading("Network")
            row(.router)
            row(.devices)
            row(.cloudflare)
            heading("On the Pi")
            row(.apps)
            row(.containers)
            row(.usage)
            row(.system)
            row(.storage)
            row(.logs)
            row(.terminal)

            Spacer(minLength: 12)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(monitor.snapshot?.host.shortModel ?? settings.sshHost)
                        .font(.system(size: 12, weight: .medium))
                    Text(monitor.snapshot.map { "Up \(Fmt.duration($0.host.uptimeS))" } ?? "")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                SettingsLink { Image(systemName: "gearshape") }
                    .buttonStyle(.icon)
                    .help("Settings")
                    .accessibilityLabel("Settings")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(width: 224)
    }

    private var statusLine: String {
        switch monitor.connection {
        case .connecting: return "Connecting to \(settings.sshHost)"
        case .failed: return "Can't reach \(settings.sshHost)"
        case .connected:
            let n = monitor.problems.count
            return n == 0 ? "All good" : "\(n) need\(n == 1 ? "s" : "") attention"
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 16)
            .padding(.bottom, 4)
    }

    private func row(_ s: NavSection) -> some View {
        let (count, level) = badge(for: s)
        return Button { selection = s } label: {
            HStack(spacing: 10) {
                Image(systemName: s.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selection == s ? Theme.accent : .secondary)
                    .frame(width: 20)
                Text(s.rawValue)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(level == .bad ? .white : .secondary)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background(level == .bad ? AnyShapeStyle(Theme.critical) : AnyShapeStyle(Theme.selection), in: Capsule())
                }
            }
        }
        .buttonStyle(SidebarRowStyle(selected: selection == s))
        .accessibilityAddTraits(selection == s ? .isSelected : [])
    }

    private func badge(for s: NavSection) -> (Int, Level) {
        let cat: [Alert.Category]
        switch s {
        case .alerts: cat = Alert.Category.allCases
        case .router: cat = [.router]
        case .cloudflare: cat = [.cloudflare, .security]
        case .apps: cat = [.services]
        case .containers: cat = [.containers]
        default: return (0, .off)
        }
        let list = monitor.problems.filter { cat.contains($0.category) }
        return (list.count, list.contains { $0.severity == .critical } ? .bad : .warn)
    }
}

/// The one sidebar row style: roomy, soft hover, quiet selected state.
struct SidebarRowStyle: ButtonStyle {
    var selected: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 10)
            .frame(height: 34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected || configuration.isPressed ? Theme.selection : hovering ? Theme.hover : .clear)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
