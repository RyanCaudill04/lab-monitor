import SwiftUI

/// Installing an app. A custom app starts with a choice of type (Container, Git repo, Other);
/// each type then gets its own short form. A preset skips straight to its form, filled in.
/// Install shows a spinner until the Pi is done; if a step fails, its output appears here.
struct InstallSheet: View {
    @Environment(AppManager.self) private var apps
    @Environment(\.dismiss) private var dismiss
    /// nil while choosing a type.
    @State private var draft: AppDraft?
    @State private var installing = false
    @State private var failure: String?
    @State private var showCommands = false
    private let isPreset: Bool
    /// Folders already used by installed apps.
    let taken: Set<String>

    init(preset: AppDraft?, taken: Set<String>) {
        _draft = State(initialValue: preset)
        isPreset = preset != nil
        self.taken = taken
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if draft == nil {
                        typePicker
                    } else {
                        form
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
                .disabled(installing)
            }
            if draft != nil { footer }
        }
        .frame(width: 580, height: 680)
        .background(Theme.panel)
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            if draft != nil && !isPreset {
                Button { draft = nil; failure = nil } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(WellButtonStyle()).disabled(installing)
                .help("Choose a different type")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 22, design: .serif))
                Text(subtitle).font(Theme.label).foregroundStyle(.secondary)
            }
            Spacer()
            if draft == nil {
                Button("Cancel") { dismiss() }.buttonStyle(.quietAction).keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
    }

    private var title: String {
        guard let draft else { return "Add an app" }
        if isPreset { return "Install \(draft.name)" }
        switch draft.kind {
        case .container: return "New container"
        case .git: return "New app from a Git repo"
        case .other: return "New app"
        }
    }

    private var subtitle: String {
        guard let draft else { return "What kind of app is it?" }
        return draft.summary.isEmpty ? draft.kind.blurb : draft.summary
    }

    private var footer: some View {
        let problem = draft?.problem(taken: taken)
        return HStack(spacing: 10) {
            if installing {
                ProgressView().controlSize(.small)
                Text("Installing… this can take a few minutes").font(Theme.label).foregroundStyle(.secondary)
            } else if let problem {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text(problem).font(Theme.label).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Cancel") { dismiss() }.buttonStyle(.quietAction).keyboardShortcut(.cancelAction).disabled(installing)
            Button("Install", action: install).buttonStyle(.action).keyboardShortcut(.defaultAction)
                .disabled(problem != nil || installing)
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    // MARK: Step 1: type

    private var typePicker: some View {
        VStack(spacing: 10) {
            ForEach(AppDraft.Kind.allCases) { kind in
                ChoiceCard(symbol: kind.symbol, title: kind.title, detail: kind.blurb) { draft = AppDraft(kind: kind) }
            }
        }
    }

    // MARK: Step 2: the form

    @ViewBuilder private var form: some View {
        if let binding = Binding($draft) {
            let d = binding.wrappedValue
            HStack(alignment: .top, spacing: 12) {
                Field(label: "Name") {
                    InputField(placeholder: "My App", text: binding.name)
                }
                Field(label: "Folder on the Pi") {
                    InputField(placeholder: "my-app", text: binding.id, prefix: "~/lab-apps/", monospaced: true)
                }
            }
            .onChange(of: d.name) { old, new in
                // The folder follows the name until you change it yourself.
                if draft?.id == AppRecipe.slug(old) { draft?.id = AppRecipe.slug(new) }
            }

            switch d.kind {
            case .container: containerFields(binding)
            case .git: gitFields(binding)
            case .other: otherFields(binding)
            }

            if let failure {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Install didn't finish", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.critical)
                    ScrollView {
                        Text(failure).font(Theme.mono).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                }
                .well(padding: 14)
            }
        }
    }

    @ViewBuilder private func containerFields(_ d: Binding<AppDraft>) -> some View {
        PillPicker(options: [(false, "Image"), (true, "Compose file")], selection: d.useComposeFile)
        if d.wrappedValue.useComposeFile {
            Field(label: "Web port on the Pi", hint: "The port your compose file publishes. Bind it to 127.0.0.1 (\"127.0.0.1:8080:80\") so it's only reachable through Lab Monitor.") {
                InputField(placeholder: "Optional, e.g. 8080", text: d.webPort).frame(width: 200)
            }
            Field(label: "compose.yaml") {
                CodeField(text: d.composeFile, placeholder: "services:\n  app:\n    image: …", height: 260)
            }
        } else {
            Field(label: "Image", hint: "From Docker Hub or another registry.") {
                InputField(placeholder: "louislam/uptime-kuma:1", text: d.image, monospaced: true)
            }
            HStack(alignment: .top, spacing: 12) {
                Field(label: "Web port on the Pi", hint: "Opened at localhost:<port> through SSH.") {
                    InputField(placeholder: "Optional, e.g. 3001", text: d.webPort)
                }
                Field(label: "Port inside the container", hint: "Leave empty if it's the same.") {
                    InputField(placeholder: "Same", text: d.containerPort)
                }
            }
            Field(label: "Folders to keep", hint: "One per line: folder on the Pi, then the path inside the container.") {
                CodeField(text: d.volumes, placeholder: "./data:/app/data", height: 70)
            }
            Field(label: "Environment", hint: "One per line.") {
                CodeField(text: d.environment, placeholder: "TZ=Europe/London", height: 70)
            }
        }
    }

    @ViewBuilder private func gitFields(_ d: Binding<AppDraft>) -> some View {
        Field(label: "Repository URL", hint: "Cloned into the folder. The repo needs a compose file at its top level for the default commands.") {
            InputField(placeholder: "https://github.com/owner/repo", text: d.url, monospaced: true)
        }
        Field(label: "Web port on the Pi", hint: "The port its compose file publishes, opened at localhost:<port> through SSH.") {
            InputField(placeholder: "Optional, e.g. 8080", text: d.webPort).frame(width: 200)
        }
        commands(d, all: false)
    }

    @ViewBuilder private func otherFields(_ d: Binding<AppDraft>) -> some View {
        Field(label: "Download URL", hint: "Optional. A git repo is cloned, a .tar.gz or .zip unpacked, anything else saved as is.") {
            InputField(placeholder: "https://…", text: d.url, monospaced: true)
        }
        Field(label: "Web port on the Pi", hint: "Opened at localhost:<port> through SSH. Bind it to 127.0.0.1 on the Pi.") {
            InputField(placeholder: "Optional, e.g. 8080", text: d.webPort).frame(width: 200)
        }
        Field(label: "Setup commands", hint: "Run once with sh in the app's folder, as your user. They stop at the first failing command.") {
            CodeField(text: d.setup, placeholder: "./install.sh", height: 120)
        }
        commands(d, all: true)
    }

    /// The management commands, folded away. Git repos come with sensible ones filled in.
    @ViewBuilder private func commands(_ d: Binding<AppDraft>, all: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { withAnimation(.easeOut(duration: 0.15)) { showCommands.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(showCommands ? 90 : 0))
                    Text(all ? "Update, uninstall, start and stop" : "Commands").font(.system(size: 13, weight: .medium))
                    Spacer()
                    if !all && !showCommands { Text("Build and run its compose file").font(.caption).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showCommands {
                if !all {
                    Field(label: "Setup") { CodeField(text: d.setup, height: 60) }
                }
                Field(label: "Update") { CodeField(text: d.update, height: 60) }
                Field(label: "Uninstall", hint: "Runs before the folder is removed.") { CodeField(text: d.uninstall, height: 44) }
                if all {
                    HStack(alignment: .top, spacing: 12) {
                        Field(label: "Start") { CodeField(text: d.start, height: 44) }
                        Field(label: "Stop") { CodeField(text: d.stop, height: 44) }
                    }
                }
            }
        }
        .well(padding: 14)
    }

    // MARK: Install

    private func install() {
        guard let draft else { return }
        installing = true
        failure = nil
        Task {
            do {
                try await apps.install(draft.recipe(), note: draft.firstRun)
                dismiss()
            } catch {
                failure = redactSecrets(error.localizedDescription)
            }
            installing = false
        }
    }
}
