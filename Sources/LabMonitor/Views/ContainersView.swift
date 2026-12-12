import SwiftUI

struct ContainersView: View {
    @Environment(Monitor.self) private var monitor
    @State private var search = ""
    @State private var selected: Container.ID?
    @State private var busy: String?
    /// nil = grouped by Compose project; otherwise one list ranked by this usage measure.
    @State private var sort: UsageMetric?

    var body: some View {
        if let s = monitor.snapshot {
            let groups = grouped(s)
            let running = s.containers.filter(\.isRunning).count
            VStack(spacing: 0) {
            PageHeader(title: "Containers", subtitle: "\(running) running, \(s.containers.count - running) inactive\(monitor.settings.hideStoppedContainers ? " (hidden)" : "")") {
                DropPicker(options: [(UsageMetric?.none, "By project")]
                           + UsageMetric.allCases.map { (UsageMetric?.some($0), "By \($0.rawValue.lowercased())") },
                           selection: $sort)
                SearchField(text: $search).frame(width: 180)
            }
            HStack(alignment: .top, spacing: Theme.gap) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups, id: \.project) { group in
                            Text(group.project).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
                            ForEach(group.containers) { c in
                                Button { selected = c.id } label: {
                                    ContainerRow(container: c, metric: sort ?? .cpu, busy: busy == c.name)
                                }
                                .buttonStyle(RowButtonStyle(selected: selected == c.id))
                                .accessibilityAddTraits(selected == c.id ? .isSelected : [])
                            }
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.never)
                .well(padding: 0)
                .frame(width: 460)
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(.downArrow) { step(1, in: groups) }
                .onKeyPress(.upArrow) { step(-1, in: groups) }
                .onAppear {
                    // Open on the first container instead of an empty half-window.
                    if selected == nil { selected = s.containers.sorted { $0.name < $1.name }.first(where: \.isRunning)?.id }
                }

                Group {
                    if let id = selected, let c = s.containers.first(where: { $0.id == id }) {
                        ContainerDetail(container: c, actions: AnyView(HStack(spacing: 8) { actions(for: c) }))
                    } else {
                        EmptyState("Select a container", symbol: "shippingbox")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, Theme.margin)
            }
        }
    }

    @ViewBuilder
    private func actions(for c: Container) -> some View {
        if c.isRunning {
            Button("Restart") { confirm(.restart, c.name) }.buttonStyle(.smallQuietAction)
            Button("Stop") { confirm(.stop, c.name) }.buttonStyle(.smallQuietAction)
        } else {
            Button("Start") { confirm(.start, c.name) }.buttonStyle(.smallAction)
        }
    }

    private func confirm(_ action: Monitor.ContainerAction, _ name: String) {
        Dialogs.shared.confirm("\(action.rawValue.capitalized) \(name)?", confirmMessage(action, name),
                               action: "\(action.rawValue.capitalized) \(name)", destructive: action == .stop) {
            run(action, name)
        }
    }

    /// Arrow keys move the selection through the list as shown.
    private func step(_ delta: Int, in groups: [(project: String, containers: [Container])]) -> KeyPress.Result {
        let ids = groups.flatMap(\.containers).map(\.id)
        guard !ids.isEmpty else { return .ignored }
        let index = selected.flatMap { ids.firstIndex(of: $0) } ?? (delta > 0 ? -1 : ids.count)
        selected = ids[min(max(index + delta, 0), ids.count - 1)]
        return .handled
    }

    /// Project groups, or a single list ranked by the chosen usage measure.
    private func grouped(_ s: Snapshot) -> [(project: String, containers: [Container])] {
        if let sort {
            let rates = monitor.containerRates
            let ranked = s.containers.filter(matches)
                .map { UsageEntry(container: $0, rates: rates[$0.name]) }
                .ranked(by: sort)
                .map(\.container)
            return ranked.isEmpty ? [] : [("By \(sort.rawValue.lowercased())", ranked)]
        }
        return s.containersByProject
            .map { (project: $0.project, containers: $0.containers.filter(matches)) }
            .filter { !$0.containers.isEmpty }
    }

    private func matches(_ c: Container) -> Bool {
        if monitor.settings.hideStoppedContainers && !c.isRunning { return false }
        return search.isEmpty || c.name.localizedCaseInsensitiveContains(search) || c.image.localizedCaseInsensitiveContains(search)
    }

    private func confirmMessage(_ action: Monitor.ContainerAction, _ name: String) -> String {
        if name == monitor.snapshot?.router?.container {
            return "This is the Pi router. Devices on its network lose internet until it's running again."
        }
        if name.contains("cloudflared") {
            return "Sites behind this tunnel go offline while it's down."
        }
        if let svc = monitor.snapshot?.services.first(where: { $0.containers.contains(name) }) {
            return svc.minecraft != nil ? "Part of \(svc.name). Players will be disconnected."
                                        : "Part of \(svc.name). It may be unavailable while this is \(action == .stop ? "stopped" : "restarting")."
        }
        return "Runs docker \(action.rawValue) \(name) on the Pi."
    }

    private func run(_ action: Monitor.ContainerAction, _ name: String) {
        busy = name
        Task {
            do { try await monitor.perform(action, on: name) } catch { Dialogs.shared.alert("Docker command failed", error.localizedDescription) }
            busy = nil
        }
    }
}

struct ContainerRow: View {
    @Environment(Monitor.self) private var monitor
    var container: Container
    /// The usage measure shown on the right (the one the list is sorted by).
    var metric: UsageMetric
    var busy: Bool
    private var entry: UsageEntry { UsageEntry(container: container, rates: monitor.containerRates[container.name]) }
    private var samples: [Sample] { monitor.history[metric.historyKey(container.name)] }

    var body: some View {
        HStack(spacing: 10) {
            if busy { Spinner(size: 12) } else { StatusDot(level: monitor.level(of: container)) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(container.name).font(.body.weight(.medium))
                    if !container.isRunning, monitor.stoppedContainers[container.name] != nil { Badge(text: "Inactive by choice") }
                    if let h = container.health, h != "healthy" { Badge(text: h, color: Theme.warning) }
                    if container.tokenInArgs { Badge(text: "Token exposed", color: Theme.critical) }
                }
                Text(statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if samples.count > 2 {
                Sparkline(samples: samples).frame(width: 64, height: 18)
            }
            Text(container.isRunning ? metric.format(entry.value(metric)) : "—")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 78, alignment: .trailing)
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
    private var rate: ContainerRates? { monitor.containerRates[container.name] }
    var actions: AnyView
    @State private var logs = ""
    @State private var loadingLogs = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    StatusDot(level: monitor.level(of: container), size: 10)
                    Text(container.name).font(.system(size: 20, weight: .semibold))
                    Spacer()
                    actions
                }
                if !container.isRunning, let app = monitor.stoppedContainers[container.name] {
                    Label("\(app) is inactive because you stopped it from Lab Monitor, so its alerts are off until you start it again.", systemImage: "pause.circle")
                        .font(Theme.label).foregroundStyle(.secondary)
                }
                Card {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Stat(label: "State", value: container.state.capitalized, detail: container.health?.capitalized)
                            Stat(label: "Restarts", value: "\(container.restarts)", detail: "policy: \(container.policy)")
                        }
                        GridRow {
                            Stat(label: "CPU", value: rate.map { String(format: "%.2f%%", $0.cpuPct) } ?? "—", detail: "of the whole Pi")
                            Stat(label: "Memory", value: memoryText,
                                 detail: nil)
                        }
                        GridRow {
                            Stat(label: "Network in / out", value: rate?.netRx == nil ? "Shared with the Pi" : "\(Fmt.rate(rate?.netRx)) / \(Fmt.rate(rate?.netTx))")
                            Stat(label: "Disk read / write", value: "\(Fmt.bytes(rate.map { Int64($0.diskRead) }))/s / \(Fmt.bytes(rate.map { Int64($0.diskWrite) }))/s")
                        }
                        GridRow {
                            Stat(label: "Network", value: container.network, detail: container.ips.joined(separator: ", "))
                            Stat(label: "Ports", value: container.ports.isEmpty ? "—" : container.ports.joined(separator: ", "))
                        }
                        GridRow {
                            Stat(label: "Started", value: container.started.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                            Stat(label: "Processes", value: Fmt.int(container.usage?.pids))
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
                Card("Latest log lines", trailing: AnyView(HStack(spacing: 8) {
                    if loadingLogs { Spinner(size: 12) }
                    Button { Task { await loadLogs() } } label: { Label("Reload", systemImage: "arrow.clockwise") }
                        .buttonStyle(.smallQuietAction)
                })) {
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
        guard let used = container.usage?.memBytes, used > 0 else { return "—" }
        return Fmt.bytes(used) + (container.usage?.memExact == true ? "" : " (approx.)")
    }

    private func loadLogs() async {
        loadingLogs = true
        logs = (try? await monitor.logs(for: .container(container.name), lines: 60)) ?? "Couldn't load logs."
        loadingLogs = false
    }
}
