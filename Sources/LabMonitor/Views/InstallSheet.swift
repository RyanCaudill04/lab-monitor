import SwiftUI

/// The form for installing an app: a preset filled in, or blank for a custom app.
/// Install shows a spinner until the Pi is done; if a step fails, its output appears here.
struct InstallSheet: View {
    @Environment(AppManager.self) private var apps
    @Environment(\.dismiss) private var dismiss
    @State private var recipe: AppRecipe
    @State private var port: String
    @State private var installing = false
    @State private var failure: String?
    @State private var showMore = false
    /// Apps already installed: their folders can't be reused.
    let taken: Set<String>
    private let isPreset: Bool

    init(recipe: AppRecipe, taken: Set<String>) {
        _recipe = State(initialValue: recipe)
        _port = State(initialValue: recipe.webPort.map(String.init) ?? "")
        self.taken = taken
        isPreset = !recipe.id.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(isPreset ? "Install \(recipe.name)" : "Set up a custom app")
                .font(Theme.panelTitle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 20)
            Form {
                Section {
                    TextField("Name", text: $recipe.name, prompt: Text("My App"))
                    TextField("Folder", text: $recipe.id, prompt: Text("my-app"))
                    TextField("Download URL", text: $recipe.url, prompt: Text("Optional: git repo, .tar.gz / .zip, or a file"))
                    TextField("Web port", text: $port, prompt: Text("Optional: e.g. 8080"))
                } footer: {
                    Text(problem ?? "Downloaded to ~/lab-apps/\(recipe.id.isEmpty ? "<folder>" : recipe.id) on the Pi. Bind the web port to 127.0.0.1 so the app is only reachable through Lab Monitor.")
                        .foregroundStyle(problem == nil ? Color.secondary : Color.orange)
                }
                Section {
                    CommandEditor(text: $recipe.setup, height: 170)
                } header: {
                    Text("Setup commands")
                } footer: {
                    Text("Run once with sh in the app's folder, as your user on the Pi. They stop at the first failing command.")
                }
                Section {
                    DisclosureGroup("Update, uninstall, start and stop", isExpanded: $showMore) {
                        LabeledCommand("Update", text: $recipe.update)
                        LabeledCommand("Uninstall", text: $recipe.uninstall)
                        LabeledCommand("Start", text: $recipe.start, note: "Only for apps that aren't containers")
                        LabeledCommand("Stop", text: $recipe.stop, note: "Only for apps that aren't containers")
                    }
                }
                if let failure {
                    Section("Install didn't finish") {
                        ScrollView {
                            Text(failure).font(Theme.mono).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 180)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(installing)

            HStack {
                if installing {
                    ProgressView().controlSize(.small)
                    Text("Installing… this can take a few minutes").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(installing)
                Button("Install", action: install).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).disabled(problem != nil || installing)
            }
            .padding(16)
        }
        .frame(width: 560, height: 700)
        .onChange(of: recipe.name) { old, new in
            // The folder follows the name until you edit it yourself.
            if recipe.id == AppRecipe.slug(old) { recipe.id = AppRecipe.slug(new) }
        }
    }

    /// Why Install is disabled, if it is.
    private var problem: String? {
        if recipe.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the app a name." }
        if !AppRecipe.isValidID(recipe.id) { return "The folder name can only use lowercase letters, digits and dashes." }
        if taken.contains(recipe.id) { return "An app is already installed in ~/lab-apps/\(recipe.id)." }
        if !port.isEmpty, !(1...65535).contains(Int(port) ?? 0) { return "The web port must be a number from 1 to 65535." }
        if recipe.url.isEmpty && recipe.setup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Add a download URL, setup commands, or both."
        }
        return nil
    }

    private func install() {
        var r = recipe
        r.name = r.name.trimmingCharacters(in: .whitespaces)
        r.url = r.url.trimmingCharacters(in: .whitespaces)
        r.webPort = Int(port)
        installing = true
        failure = nil
        Task {
            do {
                try await apps.install(r)
                dismiss()
            } catch {
                failure = redactSecrets(error.localizedDescription)
            }
            installing = false
        }
    }
}

/// A small monospaced editor for shell commands.
private struct CommandEditor: View {
    @Binding var text: String
    var height: CGFloat = 60

    var body: some View {
        TextEditor(text: $text)   // scrolls inside a fixed height, so the form stays short
            .font(Theme.mono)
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .frame(height: height)
    }
}

private struct LabeledCommand: View {
    let title: String
    @Binding var text: String
    var note: String?

    init(_ title: String, text: Binding<String>, note: String? = nil) {
        self.title = title
        _text = text
        self.note = note
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            CommandEditor(text: $text).well(padding: 6)
        }
        .padding(.vertical, 4)
    }
}
