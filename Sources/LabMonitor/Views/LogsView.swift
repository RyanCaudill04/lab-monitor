import SwiftUI

struct LogsView: View {
    @Environment(Monitor.self) private var monitor
    @State private var source: LogSource?
    @State private var lineCount = 200
    @State private var lines: [LogLine] = []
    @State private var filter = ""
    @State private var minLevel = LogLine.Level.plain
    @State private var follow = true
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Logs", subtitle: subtitle) {
                TextField("Filter", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
            }
            HStack(alignment: .top, spacing: Theme.gap) {
                sourceList.frame(width: 250)
                VStack(alignment: .leading, spacing: 0) {
                    controls
                    Divider().opacity(0.5)
                    output
                }
                .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, Theme.margin)
        }
        .onAppear { if source == nil { source = defaultSource } }
        .task(id: "\(source?.id ?? "")|\(lineCount)") { await load() }
        .task(id: "\(follow)|\(source?.id ?? "")") {
            while follow && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await load()
            }
        }
    }

    // MARK: Sources, grouped like the Containers screen

    private var groups: [(String, [LogSource])] {
        var out = (monitor.snapshot?.containersByProject ?? [])
            .map { ($0.project, $0.containers.map { LogSource.container($0.name) }) }
        if monitor.snapshot?.tunnels.contains(where: { $0.kind == "systemd" }) == true {
            out.append(("Installed on the Pi", [.journal("cloudflared")]))
        }
        return out
    }

    private var defaultSource: LogSource? {
        let routerName = monitor.snapshot?.router?.container
        return groups.flatMap(\.1).first { $0.label == routerName } ?? groups.first?.1.first
    }

    private var sourceList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(groups, id: \.0) { group, items in
                    Text(group).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
                    ForEach(items) { s in
                        Button { source = s } label: {
                            HStack(spacing: 8) {
                                StatusDot(level: level(of: s), size: 7)
                                Text(s.label.replacingOccurrences(of: " (systemd)", with: "")).lineLimit(1)
                            }
                        }
                        .buttonStyle(SidebarRowStyle(selected: source == s))
                    }
                }
            }
            .padding(6)
        }
        .well(padding: 0)
    }

    private func level(of s: LogSource) -> Level {
        switch s {
        case .container(let name): return monitor.snapshot?.container(name)?.level ?? .off
        case .journal: return monitor.snapshot?.tunnels.first { $0.kind == "systemd" }?.level ?? .off
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $minLevel) {
                Text("All").tag(LogLine.Level.plain)
                Text("Warnings").tag(LogLine.Level.warning)
                Text("Errors").tag(LogLine.Level.error)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Picker("Lines", selection: $lineCount) {
                ForEach([100, 200, 500, 2000], id: \.self) { Text("Last \($0) lines").tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Spacer()
            if loading { ProgressView().controlSize(.small) }
            Toggle("Follow", isOn: $follow)
                .toggleStyle(.switch).controlSize(.small)
                .help("Reload every 5 seconds")
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(visible.map(\.message).joined(separator: "\n"), forType: .string)
            }
            .disabled(visible.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Output

    private var visible: [LogLine] {
        lines.filter { $0.level >= minLevel && (filter.isEmpty || $0.message.localizedCaseInsensitiveContains(filter)) }
    }

    @ViewBuilder private var output: some View {
        if let error {
            ContentUnavailableView {
                Label("Couldn't load logs", systemImage: "exclamationmark.triangle")
            } description: { Text(error) }
        } else if visible.isEmpty {
            ContentUnavailableView {
                Label(lines.isEmpty ? "No output yet" : "Nothing matches", systemImage: "text.magnifyingglass")
            } description: {
                Text(lines.isEmpty ? "This source hasn't logged anything." : "Try a different filter or show all levels.")
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible) { LogRow(line: $0) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.vertical, 6)
                }
                .onAppear { proxy.scrollTo("end") }
                .onChange(of: lines.count) { proxy.scrollTo("end") }
            }
        }
    }

    private var subtitle: String {
        guard let source else { return "Pick a source" }
        let warnings = lines.filter { $0.level == .warning }.count
        let errors = lines.filter { $0.level == .error }.count
        var parts = ["\(source.label.replacingOccurrences(of: " (systemd)", with: "")), last \(lines.count) lines"]
        if errors > 0 { parts.append(Fmt.count(errors, "error")) }
        if warnings > 0 { parts.append(Fmt.count(warnings, "warning")) }
        return parts.joined(separator: ", ")
    }

    private func load() async {
        guard let source else { return }
        loading = true
        do {
            lines = LogLine.parse(try await monitor.logs(for: source, lines: lineCount))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// One log line: time, level (only when it matters), message.
private struct LogRow: View {
    var line: LogLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(line.time.map { Fmt.time.string(from: $0) } ?? "")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 62, alignment: .leading)
            levelTag.frame(width: 16)
            Text(line.message)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(line.level == .debug ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(tint)
    }

    @ViewBuilder private var levelTag: some View {
        switch line.level {
        case .error:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(Theme.critical).accessibilityLabel("Error")
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).accessibilityLabel("Warning")
        default:
            Color.clear
        }
    }

    private var tint: Color {
        switch line.level {
        case .error: return Theme.critical.opacity(0.07)
        case .warning: return Theme.warning.opacity(0.07)
        default: return .clear
        }
    }
}
