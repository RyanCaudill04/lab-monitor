import SwiftUI

struct SettingsView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @State private var urlsText = ""
    @State private var testResult: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Connection") {
                TextField("SSH host", text: $settings.sshHost, prompt: Text("raspberrypi"))
                Text("A Host alias from ~/.ssh/config. Lab Monitor uses your normal ssh and key.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Poll every", selection: $settings.interval) {
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                    Text("15 seconds").tag(15.0)
                    Text("1 minute").tag(60.0)
                }
                HStack {
                    Button("Test connection") { test() }
                    Button("Reconnect") { monitor.restart() }
                    if let testResult { Text(testResult).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Section("On the Pi") {
                TextField("Router container", text: $settings.routerContainer, prompt: Text("pi-router"))
                TextField("Ping target", text: $settings.pingTarget, prompt: Text("1.1.1.1"))
                Text("Services are described on the Pi in ~/.config/lab-monitor/services.toml. Compose projects that aren't listed there show up automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Public endpoints") {
                TextEditor(text: $urlsText)
                    .font(.body.monospaced())
                    .frame(height: 80)
                    .onChange(of: urlsText) {
                        settings.publicURLs = urlsText.split(whereSeparator: \.isNewline)
                            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    }
                Text("One URL per line, checked from this Mac through Cloudflare every minute.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Alerts") {
                Toggle("macOS notifications for warnings and critical alerts", isOn: $settings.notificationsEnabled)
                Stepper("Temperature warning at \(Int(settings.tempWarnC)) °C", value: $settings.tempWarnC, in: 55...85, step: 5)
                Stepper("Traffic spike at \(Int(settings.spikeMultiplier))× the 30-minute baseline", value: $settings.spikeMultiplier, in: 2...20)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .onAppear { urlsText = settings.publicURLs.joined(separator: "\n") }
    }

    private func test() {
        testResult = "Testing…"
        Task {
            do {
                let out = try await SSHClient(host: settings.sshHost).runString("hostname && uptime -p", timeout: 10)
                testResult = "OK: " + out.replacingOccurrences(of: "\n", with: " · ")
            } catch {
                testResult = error.localizedDescription
            }
        }
    }
}
