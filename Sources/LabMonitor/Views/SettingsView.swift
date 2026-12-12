import SwiftUI

/// Settings, in the app's own style: General and Alerts on a pill switcher, each a column of wells.
struct SettingsView: View {
    enum Tab: Hashable { case general, alerts }
    @State private var tab = Tab.general

    var body: some View {
        VStack(spacing: 0) {
            PillPicker(options: [(Tab.general, "General"), (.alerts, "Alerts")], selection: $tab)
                .padding(.top, 14).padding(.bottom, 4)
            switch tab {
            case .general: GeneralSettings()
            case .alerts: AlertSettings()
            }
        }
        .frame(width: 540)
        .background(Theme.panel)
        .font(Theme.body)
        .tint(Theme.accent)
    }
}

/// A titled well of settings rows.
private struct SettingsSection<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(Theme.panelTitle).padding(.leading, 4) }
            VStack(alignment: .leading, spacing: 14) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .well(padding: 16)
        }
    }
}

/// Grey help text under a setting.
private struct Hint: View {
    var text: String
    var color: Color = .secondary
    init(_ text: String, color: Color = .secondary) { self.text = text; self.color = color }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// Label on the left, control on the right.
private struct SettingRow<Control: View>: View {
    var label: String
    @ViewBuilder var control: Control
    var body: some View {
        HStack {
            Text(label)
            Spacer(minLength: 12)
            control
        }
    }
}

private struct GeneralSettings: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @State private var urlsText = ""
    @State private var foldersText = ""
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                SettingsSection("Connection") {
                    Field(label: "SSH host", hint: "A Host alias from ~/.ssh/config. Lab Monitor uses your normal ssh and key.") {
                        InputField(placeholder: "raspberrypi", text: $settings.sshHost, monospaced: true)
                    }
                    SettingRow(label: "Check the Pi") {
                        DropPicker(options: AppSettings.intervals, selection: $settings.interval)
                    }
                    HStack(spacing: 8) {
                        Button("Test connection") { test() }.buttonStyle(.smallQuietAction).disabled(testing)
                        Button("Reconnect") { monitor.restart() }.buttonStyle(.smallQuietAction)
                        if testing { Spinner(size: 12) }
                        if let testResult { Text(testResult).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }
                SettingsSection("Charts") {
                    SettingRow(label: "Show") {
                        DropPicker(options: AppSettings.chartWindows.map { ($0.seconds, $0.label) }, selection: $settings.chartWindow)
                    }
                    .onChange(of: settings.chartWindow) { Task { await monitor.loadPiHistory(force: true) } }
                    Hint("The Pi records a reading every minute and keeps 30 days, even while this app is closed.")
                    if let problem = monitor.recorderProblem {
                        Hint("Couldn't load history from the Pi: \(problem)", color: Theme.critical)
                    }
                }
                SettingsSection("On the Pi") {
                    HStack(alignment: .top, spacing: 12) {
                        Field(label: "Router container") {
                            InputField(placeholder: "pi-router", text: $settings.routerContainer, monospaced: true)
                        }
                        Field(label: "Ping target") {
                            InputField(placeholder: "1.1.1.1", text: $settings.pingTarget, monospaced: true)
                        }
                    }
                    Hint("Services are described on the Pi in ~/.config/lab-monitor/services.toml. Compose projects that aren't listed there show up automatically.")
                }
                SettingsSection("Containers") {
                    Toggle("Hide inactive containers", isOn: $settings.hideStoppedContainers).toggleStyle(.labSwitch)
                    Hint("The Containers list shows only running ones. Inactive containers still raise alerts unless you stopped their app from Lab Monitor.")
                }
                SettingsSection("Public endpoints") {
                    Field(label: "URLs", hint: "One URL per line, checked from this Mac through Cloudflare every minute.") {
                        CodeField(text: $urlsText, placeholder: "https://example.com", height: 80)
                    }
                    .onChange(of: urlsText) { settings.publicURLs = lines(urlsText) }
                }
                SettingsSection("Storage") {
                    Field(label: "Folders that can move",
                          hint: "Folders on the Pi whose contents can move between drives, one per line (e.g. ~/media/Movies). On another drive, the same folder sits under its mount point, e.g. /mnt/data/media/Movies.") {
                        CodeField(text: $foldersText, placeholder: "~/media/Movies", height: 70)
                    }
                    .onChange(of: foldersText) { settings.movableFolders = lines(foldersText) }
                }
            }
            .padding(Theme.margin - 4)
        }
        .frame(height: 680)
        .onAppear {
            urlsText = settings.publicURLs.joined(separator: "\n")
            foldersText = settings.movableFolders.joined(separator: "\n")
        }
    }

    private func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func test() {
        testResult = nil
        testing = true
        Task {
            do {
                let out = try await SSHClient(host: settings.sshHost).runString("hostname && uptime -p", timeout: 10)
                testResult = "OK: " + out.replacingOccurrences(of: "\n", with: " · ")
            } catch {
                testResult = error.localizedDescription
            }
            testing = false
        }
    }
}

/// Every check, grouped like the Alerts page: turn it off, or change its threshold.
struct AlertSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                SettingsSection {
                    Toggle("macOS notifications for warnings and critical alerts", isOn: $settings.notificationsEnabled)
                        .toggleStyle(.labSwitch)
                    Button("Restore Defaults") { settings.alerts = AlertConfig() }
                        .buttonStyle(.smallQuietAction)
                        .disabled(settings.alerts == AlertConfig())
                }
                ForEach(Alert.Category.allCases, id: \.self) { category in
                    let rules = AlertRule.allCases.filter { $0.category == category }
                    if !rules.isEmpty {
                        SettingsSection(category.rawValue) {
                            ForEach(rules) { AlertRuleRow(rule: $0, config: $settings.alerts) }
                        }
                    }
                }
            }
            .padding(Theme.margin - 4)
        }
        .frame(width: 540, height: 600)
        .background(Theme.panel)
        .font(Theme.body)
    }
}

private struct AlertRuleRow: View {
    let rule: AlertRule
    @Binding var config: AlertConfig

    var body: some View {
        let on = Binding(get: { config.isOn(rule) }, set: { on in
            if on { config.disabled.remove(rule.rawValue) } else { config.disabled.insert(rule.rawValue) }
        })
        VStack(alignment: .leading, spacing: 8) {
            Toggle(rule.title, isOn: on).toggleStyle(.labSwitch)
            if let t = rule.threshold, on.wrappedValue {
                let value = Binding(get: { config.value(rule) }, set: { config.thresholds[rule.rawValue] = $0 == t.defaultValue ? nil : $0 })
                ValueStepper(text: t.text(value.wrappedValue), value: value, range: t.range, step: t.step)
                    .font(Theme.label).foregroundStyle(.secondary)
                    .padding(.leading, 16)
            }
        }
    }
}
