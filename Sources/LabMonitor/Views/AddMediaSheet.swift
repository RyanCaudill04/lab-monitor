import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Getting media onto the Pi for Jellyfin: drop files to upload them over SSH, or add a
/// torrent (magnet link or .torrent file) for Transmission to download into the library.
struct AddMediaSheet: View {
    enum Mode: Hashable { case files, torrent }

    @Environment(MediaUploader.self) private var uploader
    @Environment(AppManager.self) private var apps
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode
    @State private var library: MediaLibrary = .movies
    @State private var items: [URL] { didSet { measure() } }
    /// Each item's size, measured once (folders can be large).
    @State private var sizes: [URL: Int64] = [:]
    @State private var magnet = ""
    @State private var torrentFile: URL?
    @State private var working = false
    @State private var failure: String?
    @State private var targeted = false
    /// Transmission's port on the Pi, if it's installed.
    let transmissionPort: Int?
    let installTransmission: () -> Void

    init(dropped: [URL] = [], transmissionPort: Int?, installTransmission: @escaping () -> Void) {
        let torrents = dropped.filter { $0.pathExtension.lowercased() == "torrent" }
        _mode = State(initialValue: !torrents.isEmpty && torrents.count == dropped.count ? .torrent : .files)
        _items = State(initialValue: dropped.filter { $0.pathExtension.lowercased() != "torrent" })
        _torrentFile = State(initialValue: torrents.first)
        self.transmissionPort = transmissionPort
        self.installTransmission = installTransmission
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add media").font(.system(size: 22, design: .serif))
                Text("Into ~/media on the Pi, where Jellyfin finds it.").font(Theme.label).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PillPicker(options: [(Mode.files, "Files"), (.torrent, "Torrent")], selection: $mode)
                    Field(label: "Library", hint: "Jellyfin sees it as \(library.containerPath). Add a library for that folder once, under Dashboard → Libraries.") {
                        PillPicker(options: MediaLibrary.allCases.map { ($0, $0.rawValue) }, selection: $library)
                    }
                    switch mode {
                    case .files: filesSection
                    case .torrent: torrentSection
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .font(Theme.label).foregroundStyle(Theme.critical)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .well(padding: 12)
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
                .disabled(working)
            }
            footer
        }
        .frame(width: 560, height: 600)
        .background(Theme.panel)
        .onAppear(perform: measure)
    }

    private func measure() {
        for url in items where sizes[url] == nil {
            Task.detached(priority: .utility) {
                let size = MediaTransfer.totalSize([url])
                await MainActor.run { sizes[url] = size }
            }
        }
    }

    // MARK: Files

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            DropZone(targeted: targeted, symbol: "arrow.down.doc", title: "Drop files or folders here",
                     detail: "Folders keep their name, so a show's season folders stay together.") {
                choose(folders: true) { items = unique(items + $0) }
            }
            .dropDestination(for: URL.self) { urls, _ in
                items = unique(items + urls.filter { $0.isFileURL })
                return true
            } isTargeted: { targeted = $0 }

            ForEach(items, id: \.self) { url in
                HStack(spacing: 10) {
                    Image(systemName: url.hasDirectoryPath ? "folder.fill" : "doc.fill").foregroundStyle(Theme.accent)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(sizes[url].map { Fmt.bytes($0) } ?? "…").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Button { items.removeAll { $0 == url } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain).help("Remove")
                }
                .font(Theme.label)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.well, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if let p = uploader.progress {
                VStack(alignment: .leading, spacing: 6) {
                    Meter(fraction: p.total > 0 ? Double(p.sent) / Double(p.total) : 0, tint: Theme.accent)
                    Text(progressLine(p)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.top, 4)
            }
        }
    }

    private func progressLine(_ p: (sent: Int64, total: Int64)) -> String {
        var parts = ["\(Fmt.bytes(p.sent)) of \(Fmt.bytes(p.total))"]
        if let rate = uploader.bytesPerSecond, rate > 0 {
            parts.append(Fmt.byteRate(rate))
            parts.append("about \(Fmt.duration(Double(max(p.total - p.sent, 0)) / rate)) left")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Torrent

    @ViewBuilder private var torrentSection: some View {
        if transmissionPort == nil {
            HStack(spacing: 14) {
                IconTile(symbol: "arrow.down.circle.fill", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Torrents need Transmission").font(.system(size: 14.5, weight: .semibold))
                    Text("It runs on the Pi and saves finished downloads into your library.").font(Theme.label).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Install…") { dismiss(); installTransmission() }.buttonStyle(.action)
            }
            .well(padding: 14)
        } else {
            Field(label: "Magnet link") {
                InputField(placeholder: "magnet:?xt=urn:btih:…", text: $magnet, monospaced: true)
            }
            DropZone(targeted: targeted, symbol: "doc.badge.arrow.up",
                     title: torrentFile?.lastPathComponent ?? "Or drop a .torrent file here",
                     detail: torrentFile == nil ? "Transmission downloads it on the Pi, then moves it into \(library.rawValue)." : "Ready to add.") {
                choose(folders: false) { torrentFile = $0.first }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let t = urls.first(where: { $0.pathExtension.lowercased() == "torrent" }) else { return false }
                torrentFile = t
                magnet = ""
                return true
            } isTargeted: { targeted = $0 }
            Text("Only download things you have the right to.").font(.caption).foregroundStyle(.tertiary)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if working && mode == .torrent {
                ProgressView().controlSize(.small)
                Text("Adding…").font(Theme.label).foregroundStyle(.secondary)
            } else if let hint {
                Text(hint).font(Theme.label).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if working && mode == .files {
                Button("Stop Upload") { uploader.cancel() }.buttonStyle(.quietAction)
            } else {
                Button("Cancel") { dismiss() }.buttonStyle(.quietAction).keyboardShortcut(.cancelAction).disabled(working)
            }
            Button(mode == .files ? "Upload" : "Add Torrent", action: go).buttonStyle(.action)
                .keyboardShortcut(.defaultAction).disabled(!ready || working)
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var ready: Bool {
        switch mode {
        case .files: return !items.isEmpty
        case .torrent: return transmissionPort != nil && (MediaTransfer.isMagnet(magnet) || torrentFile != nil)
        }
    }

    private var hint: String? {
        switch mode {
        case .files: return items.isEmpty ? nil : "\(Fmt.count(items.count, "item")), \(Fmt.bytes(items.compactMap { sizes[$0] }.reduce(0, +)))"
        case .torrent: return !magnet.isEmpty && !MediaTransfer.isMagnet(magnet) ? "A magnet link starts with magnet:?" : nil
        }
    }

    // MARK: Actions

    private func go() {
        working = true
        failure = nil
        Task {
            defer { working = false }
            do {
                switch mode {
                case .files:
                    try await uploader.upload(items, to: library)
                    apps.notice = .init(title: "Added to \(library.rawValue)",
                                        message: "\(Fmt.count(items.count, "item")) copied to ~/media/\(library.rawValue). Jellyfin picks new files up on its own, or choose Scan All Libraries.")
                case .torrent:
                    guard let port = transmissionPort else { return }
                    let source: MediaTransfer.TorrentSource = torrentFile.flatMap { try? Data(contentsOf: $0) }.map { .file($0) }
                        ?? .magnet(magnet.trimmingCharacters(in: .whitespaces))
                    let name = try await uploader.addTorrent(source, to: library, rpcPort: port)
                    apps.notice = .init(title: "Downloading \(name)",
                                        message: "Follow it on the Transmission tile. It moves into \(library.rawValue) when it finishes.")
                }
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func choose(folders: Bool, _ done: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = folders
        panel.canChooseDirectories = folders
        panel.canChooseFiles = true
        if !folders { panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data] }
        if panel.runModal() == .OK { done(panel.urls) }
    }

    private func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0.standardizedFileURL).inserted }
    }
}

/// A dashed drop target with a Choose… button. Highlights while something is dragged over it.
private struct DropZone: View {
    var targeted: Bool
    var symbol: String
    var title: String
    var detail: String
    var choose: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.accent)
            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Choose…", action: choose).buttonStyle(.quietAction).padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22).padding(.horizontal, 16)
        .background(targeted ? Theme.accentSoft : Theme.well, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(targeted ? Theme.accent : Theme.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .animation(.easeOut(duration: 0.12), value: targeted)
    }
}
