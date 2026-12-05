import SwiftUI

struct ContainersView: View {
    @Environment(Monitor.self) private var monitor
    @State private var search = ""
    @State private var selected: Container.ID?
    @State private var pending: (action: Monitor.ContainerAction, name: String)?
    @State private var actionError: String?
    @State private var busy: String?

    var body: some View {
        if let s = monitor.snapshot {
            let groups = s.containersByProject
                .map { (project: $0.project, containers: $0.containers.filter(matches)) }
                .filter { !$0.containers.isEmpty }
            let running = s.containers.filter(\.isRunning).count
            VStack(spacing: 0) {
            PageHeader(title: "Containers", subtitle: "\(running) running, \(s.containers.count - running) stopped") {
                TextField("Filter", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
            }
            HStack(alignment: .top, spacing: Theme.gap) {
                List(selection: $selected) {
                    ForEach(groups, id: \.project) { group in
                        Section(group.project) {
                            ForEach(group.containers) { c in
                                ContainerRow(container: c, cpuSamples: monitor.history[Metric.containerCPU(c.name)], busy: busy == c.name)
                                    .tag(c.id)
                                    .contextMenu { actions(for: c) }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .well(padding: 6)
                .frame(width: 460)
                .onAppear {
                    // Open on the first container instead of an empty half-window.
                    if selected == nil { selected = s.containers.sorted { $0.name < $1.name }.first(where: \.isRunning)?.id }
                }

                Group {
                    if let id = selected, let c = s.containers.first(where: { $0.id == id }) {
                        ContainerDetail(container: c, actions: AnyView(HStack { actions(for: c) }))
                    } else {
                        ContentUnavailableView("Select a container", systemImage: "shippingbox")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, Theme.margin)
            }
            .confirmationDialog(confirmTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                if let p = pending {
                    Button("\(p.action.rawValue.capitalized) \(p.name)", role: p.action == .stop ? .destructive : nil) {
                        run(p.action, p.name)
                    }
                }
            } message: {
                Text(confirmMessage)
            }
            .alert("Docker command failed", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
                Button("OK") {}
            } message: { Text(actionError ?? "") }
        }
    }

    @ViewBuilder
    private func actions(for c: Container) -> some View {
        if c.isRunning {
            Button("Restart") { pending = (.restart, c.name) }
            Button("Stop") { pending = (.stop, c.name) }
        } else {
            Button("Start") { pending = (.start, c.name) }
        }
    }

    private var confirmTitle: String {
        guard let p = pending else { return "" }
        return "\(p.action.rawValue.capitalized) \(p.name)?"
    }

    private func matches(_ c: Container) -> Bool {
        search.isEmpty || c.name.localizedCaseInsensitiveContains(search) || c.image.localizedCaseInsensitiveContains(search)
    }

    private var confirmMessage: String {
        guard let p = pending else { return "" }
        if p.name == monitor.snapshot?.router?.container {
            return "This is the Pi router. Devices on its network lose internet until it's running again."
        }
        if p.name.contains("cloudflared") {
            return "Sites behind this tunnel go offline while it's down."
        }
        if let svc = monitor.snapshot?.services.first(where: { $0.containers.contains(p.name) }) {
            return svc.minecraft != nil ? "Part of \(svc.name). Players will be disconnected."
                                        : "Part of \(svc.name). It may be unavailable while this is \(p.action == .stop ? "stopped" : "restarting")."
        }
        return "Runs `docker \(p.action.rawValue) \(p.name)` on the Pi."
    }

    private func run(_ action: Monitor.ContainerAction, _ name: String) {
        busy = name
        Task {
            do { try await monitor.perform(action, on: name) } catch { actionError = error.localizedDescription }
            busy = nil
        }
    }
}

struct ContainerRow: View {
    var container: Container
    var cpuSamples: [Sample]
    var busy: Bool

    var body: some View {
        HStack(spacing: 10) {
            if busy { ProgressView().controlSize(.small) } else { StatusDot(level: container.level) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(container.name).font(.body.weight(.medium))
                    if let h = container.health, h != "healthy" { Badge(text: h, color: Theme.warning) }
                    if container.tokenInArgs { Badge(text: "Token exposed", color: Theme.critical) }
                }
                Text(statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if cpuSamples.count > 2 {
                Sparkline(samples: cpuSamples, domain: 0...max(5, (cpuSamples.map(\.value).max() ?? 0) * 1.2)).frame(width: 64, height: 18)
            }
            Text(container.stats.map { String(format: "%.1f%%", $0.cpuPct) } ?? "—")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }

    private var statusLine: String {
        if container.isRunning {
            return "Up \(Fmt.ago(container.started).replacingOccurrences(of: " ago", with: "")), \(container.image)"
        }
        return "\(container.state.capitalized) \(Fmt.ago(container.finished)), \(container.image)"
    }
}

struct ContainerDetail: View {
    @Environment(Monitor.self) private var monitor
    var container: Container
    var actions: AnyView
    @State private var logs = ""
    @State private var loadingLogs = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    StatusDot(level: container.level, size: 10)
                    Text(container.name).font(.system(size: 20, weight: .semibold))
                    Spacer()
                    actions
                }
                Card {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Stat(label: "State", value: container.state.capitalized, detail: container.health?.capitalized)
                            Stat(label: "Restarts", value: "\(container.restarts)", detail: "policy: \(container.policy)")
                        }
                        GridRow {
                            Stat(label: "CPU", value: container.stats.map { String(format: "%.2f%%", $0.cpuPct) } ?? "—")
                            Stat(label: "Memory", value: memoryText,
                                 detail: monitor.snapshot?.host.memoryCgroup == false ? "cgroup off" : nil)
                        }
                        GridRow {
                            Stat(label: "Net in / out", value: "\(Fmt.bytes(container.stats?.netRx)) / \(Fmt.bytes(container.stats?.netTx))")
                            Stat(label: "Disk read / write", value: "\(Fmt.bytes(container.stats?.blockRead)) / \(Fmt.bytes(container.stats?.blockWrite))")
                        }
                        GridRow {
                            Stat(label: "Network", value: container.network, detail: container.ips.joined(separator: ", "))
                            Stat(label: "Ports", value: container.ports.isEmpty ? "—" : container.ports.joined(separator: ", "))
                        }
                        GridRow {
                            Stat(label: "Started", value: container.started.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                            Stat(label: "Processes", value: Fmt.int(container.stats?.pids))
                        }
                    }
                    Text(container.image).font(Theme.mono).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if container.tokenInArgs {
                    Card {
                        Label("This container was started with `--token` on its command line, so the Cloudflare tunnel token is readable with `docker inspect`. It's stopped, so removing it loses nothing.", systemImage: "key.fill")
                            .foregroundStyle(Theme.critical)
                        FixCommand(command: "docker rm \(container.name)")
                    }
                }
                Card("Latest log lines", trailing: AnyView(Button {
                    Task { await loadLogs() }
                } label: { Label("Reload", systemImage: "arrow.clockwise") }.controlSize(.small))) {
                    if loadingLogs { ProgressView() }
                    Text(logs.isEmpty ? "This container hasn't logged anything." : logs)
                        .font(.system(size: 11, design: .monospaced))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .scrollIndicators(.hidden)
        .task(id: container.id) { await loadLogs() }
    }

    private var memoryText: String {
        guard let s = container.stats, let used = s.memUsed, used > 0 else { return "n/a" }
        return "\(Fmt.bytes(used)) / \(Fmt.bytes(s.memLimit))"
    }

    private func loadLogs() async {
        loadingLogs = true
        logs = (try? await monitor.logs(for: .container(container.name), lines: 60)) ?? "Couldn't load logs."
        loadingLogs = false
    }
}
