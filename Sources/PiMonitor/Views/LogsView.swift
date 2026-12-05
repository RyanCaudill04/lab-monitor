import SwiftUI

struct LogsView: View {
    @Environment(Monitor.self) private var monitor
    @State private var source: LogSource?
    @State private var lines = 200
    @State private var text = ""
    @State private var filter = ""
    @State private var follow = false
    @State private var loading = false
    @State private var error: String?

    private var sources: [LogSource] {
        var out = (monitor.snapshot?.containers ?? []).map(\.name).sorted().map(LogSource.container)
        if monitor.snapshot?.tunnels.contains(where: { $0.kind == "systemd" }) == true {
            out.append(.journal("cloudflared"))
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Logs", subtitle: source.map { "Showing \($0.label)" } ?? "Pick a container to read its output")
            HStack(spacing: 12) {
                Picker("Source", selection: $source) {
                    Text("Choose…").tag(LogSource?.none)
                    ForEach(sources) { Text($0.label).tag(LogSource?.some($0)) }
                }
                .frame(width: 280)
                Picker("Lines", selection: $lines) {
                    ForEach([100, 200, 500, 2000], id: \.self) { Text("\($0)").tag($0) }
                }
                .frame(width: 130)
                TextField("Filter lines", text: $filter).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                Toggle("Follow", isOn: $follow).help("Reload every 5 seconds")
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    .disabled(source == nil)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, 14)
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    Text(displayed)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(12)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .onChange(of: text) { proxy.scrollTo("bottom") }
            }
            .well(padding: 4)
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, Theme.margin)
        }
        .task(id: "\(source?.id ?? "")|\(lines)") { await load() }
        .task(id: follow) {
            while follow && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await load()
            }
        }
    }

    private var displayed: String {
        if let error { return "Error: \(error)" }
        if source == nil { return "Pick a container (or the cloudflared systemd service) above." }
        guard !filter.isEmpty else { return text }
        return text.split(separator: "\n").filter { $0.localizedCaseInsensitiveContains(filter) }.joined(separator: "\n")
    }

    private func load() async {
        guard let source else { return }
        loading = true
        do {
            text = try await monitor.logs(for: source, lines: lines)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
