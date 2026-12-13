import SwiftUI
import Charts

struct ContainersView: View {
    @Environment(Monitor.self) private var monitor
    @State private var search = ""
    @State private var selected: Container.ID?
    @State private var busy: String?
    /// nil = grouped by Compose project; otherwise one list ranked by this usage measure.
    @State private var sort: UsageMetric?
    /// Compose projects folded shut in the list.
    @State private var collapsed: Set<String> = []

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
                            groupHeader(group)
                            if isOpen(group.project) {
                            ForEach(group.containers) { c in
                                Button { selected = c.id } label: {
                                    ContainerRow(container: c, metric: sort ?? .cpu, busy: busy == c.name)
                                }
                                .buttonStyle(RowButtonStyle(selected: selected == c.id))
                                .accessibilityAddTraits(selected == c.id ? .isSelected : [])
                            }
                            }
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.never)
                .well(padding: 0)
                .frame(width: 400)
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

    /// Project name, how many are up, and the group's worst status. Clicking folds it.
    /// Ranked lists have one synthetic group, so their header is plain text.
    @ViewBuilder
    private func groupHeader(_ group: (project: String, containers: [Container])) -> some View {
        let running = group.containers.filter(\.isRunning).count
        let worst = group.containers.map { monitor.level(of: $0) }.max() ?? .off
        let label = HStack(spacing: 6) {
            if sort == nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(isOpen(group.project) ? 90 : 0))
            }
            Text(group.project).font(.system(size: 12, weight: .medium))
            Text("\(running)/\(group.containers.count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
            Spacer(minLength: 0)
            if sort == nil { StatusDot(level: worst, size: 7) }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
        .contentShape(Rectangle())

        if sort == nil {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    if collapsed.contains(group.project) { collapsed.remove(group.project) } else { collapsed.insert(group.project) }
                }
            } label: { label }
            .buttonStyle(.pressable)
            .accessibilityValue(isOpen(group.project) ? "Expanded" : "Collapsed")
        } else {
            label
        }
    }

    /// Searching or ranking shows every match, whatever is folded.
    private func isOpen(_ project: String) -> Bool {
        sort != nil || !search.isEmpty || !collapsed.contains(project)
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
        let ids = groups.filter { isOpen($0.project) }.flatMap(\.containers).map(\.id)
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
                Sparkline(samples: samples).frame(width: 52, height: 18)
            }
            Text(container.isRunning ? metric.format(entry.value(metric)) : "—")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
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
    enum Tab: String, CaseIterable { case overview = "Overview", logs = "Logs", config = "Config" }

    @Environment(Monitor.self) private var monitor
    var container: Container
    var actions: AnyView
    /// Kept across selections, so flipping through containers stays on the same tab.
    @AppStorage("containerDetailTab") private var tab: Tab = .overview
    @State private var logs: [LogLine] = []
    @State private var logLines = 200
    @State private var loadingLogs = false
    @State private var logError: String?

    private var rate: ContainerRates? { monitor.containerRates[container.name] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                header
                if !container.isRunning, let app = monitor.stoppedContainers[container.name] {
                    Label("\(app) is inactive because you stopped it from Lab Monitor, so its alerts are off until you start it again.", systemImage: "pause.circle")
                        .font(Theme.label).foregroundStyle(.secondary)
                }
                if container.tokenInArgs {
                    Card {
                        Label("This container was started with `--token` on its command line, so the Cloudflare tunnel token is readable with `docker inspect`. It's stopped, so removing it loses nothing.", systemImage: "key.fill")
                            .foregroundStyle(Theme.critical)
                        FixCommand(command: "docker rm \(container.name)")
                    }
                }
                PillPicker(options: Tab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                switch tab {
                case .overview: overview
                case .logs: logsTab
                case .config: config
                }
            }
        }
        .scrollIndicators(.hidden)
        .task(id: "\(container.id)-\(tab)-\(logLines)") {
            if tab == .logs { await loadLogs() }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                StatusDot(level: monitor.level(of: container), size: 10)
                Text(container.name).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                if let h = container.health, h != "healthy" { Badge(text: h, color: Theme.warning) }
                Spacer()
                actions
            }
            Text(summary).font(Theme.label).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    private var summary: String {
        var parts: [String] = []
        if container.isRunning {
            parts.append("Up \(Fmt.ago(container.started).replacingOccurrences(of: " ago", with: ""))")
        } else {
            parts.append("\(container.state.capitalized) \(Fmt.ago(container.finished))")
            if container.exitCode != 0 { parts.append("exit code \(container.exitCode)") }
        }
        parts.append(Fmt.count(container.restarts, "restart"))
        if let project = container.projectName { parts.append(project) }
        return parts.joined(separator: " · ")
    }

    // MARK: Overview

    @ViewBuilder private var overview: some View {
        if container.isRunning {
            HStack(alignment: .top, spacing: Theme.gap) {
                ContainerChart(container: container, metric: .cpu, tint: Theme.series1)
                ContainerChart(container: container, metric: .memory, tint: Theme.series2)
            }
        }
        Card {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    Stat(label: "Network in / out", value: rate?.netRx == nil ? "Shared with the Pi" : "\(Fmt.rate(rate?.netRx)) / \(Fmt.rate(rate?.netTx))")
                    Stat(label: "Disk read / write", value: "\(Fmt.bytes(rate.map { Int64($0.diskRead) }))/s / \(Fmt.bytes(rate.map { Int64($0.diskWrite) }))/s")
                }
                GridRow {
                    Stat(label: "Processes", value: Fmt.int(container.usage?.pids))
                    Stat(label: "Ports", value: container.ports.isEmpty ? "—" : container.ports.joined(separator: ", "))
                }
            }
        }
    }

    // MARK: Logs

    private var logsTab: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    DropPicker(options: [100, 200, 500].map { ($0, "Last \($0) lines") }, selection: $logLines)
                    Spacer()
                    if loadingLogs { Spinner(size: 12) }
                    Button { Task { await loadLogs() } } label: { Label("Reload", systemImage: "arrow.clockwise") }
                        .buttonStyle(.smallQuietAction)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Hairline()
                if let logError {
                    EmptyState("Couldn't load logs", symbol: "exclamationmark.triangle", message: logError)
                        .frame(minHeight: 160)
                } else if logs.isEmpty {
                    EmptyState(loadingLogs ? "Loading…" : "No output yet", symbol: "text.magnifyingglass",
                               message: loadingLogs ? nil : "This container hasn't logged anything.")
                        .frame(minHeight: 160)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(logs) { LogRow(line: $0) }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func loadLogs() async {
        loadingLogs = true
        do {
            logs = LogLine.parse(try await monitor.logs(for: .container(container.name), lines: logLines))
            logError = nil
        } catch {
            logError = error.localizedDescription
        }
        loadingLogs = false
    }

    // MARK: Config

    private var config: some View {
        Card {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    Stat(label: "State", value: container.state.capitalized, detail: container.health?.capitalized)
                    Stat(label: "Restart policy", value: container.policy.isEmpty ? "—" : container.policy)
                }
                GridRow {
                    Stat(label: "Compose project", value: container.projectName ?? "Started by hand", detail: container.service)
                    Stat(label: "Started", value: container.started.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                }
                GridRow {
                    Stat(label: "Network", value: container.network, detail: container.ips.joined(separator: ", "))
                    Stat(label: "Ports", value: container.ports.isEmpty ? "—" : container.ports.joined(separator: ", "),
                         detail: container.webPort.map { "web on \($0)" })
                }
                GridRow {
                    Stat(label: "Main process", value: container.pid.map(String.init) ?? "—")
                    Stat(label: "Memory source", value: container.usage?.memExact == true ? "Memory cgroup" : container.isRunning ? "Process sum (approx.)" : "—")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Image").font(Theme.label).foregroundStyle(.secondary)
                Text(container.image).font(Theme.mono).textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("ID").font(Theme.label).foregroundStyle(.secondary)
                Text(container.id).font(Theme.mono).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

/// One usage measure for one container over the chart window, with the value now on top.
struct ContainerChart: View {
    @Environment(Monitor.self) private var monitor
    var container: Container
    var metric: UsageMetric
    var tint: Color

    private var samples: [Sample] { monitor.history[metric.historyKey(container.name)] }
    private var now: Double? {
        UsageEntry(container: container, rates: monitor.containerRates[container.name]).value(metric)
    }

    var body: some View {
        Card(metric.rawValue, subtitle: metric == .cpu ? "of the whole Pi" : nil,
             trailing: AnyView(Text(metric.format(now)).font(.system(size: 15, weight: .semibold)).monospacedDigit())) {
            if samples.count < 2 {
                Text("Collecting. The chart fills in over the next few readings.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                Chart(samples) {
                    AreaMark(x: .value("Time", $0.date), yStart: .value("Base", 0), yEnd: .value(metric.rawValue, $0.value))
                        .foregroundStyle(tint.opacity(0.12))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", $0.date), y: .value(metric.rawValue, $0.value))
                        .foregroundStyle(tint)
                        .benchLine()
                }
                .benchTimeAxes { metric.format($0) }
                .frame(height: 110)
            }
        }
    }
}
