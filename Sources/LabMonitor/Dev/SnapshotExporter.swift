import AppKit
import SwiftUI

/// Developer tool: renders every screen to PNG with live data, then quits.
///
///   build/LabMonitor.app/Contents/MacOS/LabMonitor --snapshot ~/Desktop/labmon-shots
///
/// Rendering happens inside the app (no Screen Recording permission needed),
/// in both light and dark appearance, so design changes can be compared side by side.
@MainActor
enum SnapshotExporter {
    static var requestedDirectory: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
    }

    static func run(monitor: Monitor, settings: AppSettings, terminals: TerminalStore, apps: AppManager, to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        monitor.start()
        // Wait for enough polls that rates and charts have something to show.
        for _ in 0..<90 {
            if monitor.tracker.history[Metric.cpu].count >= 6 { break }
            try? await Task.sleep(for: .seconds(1))
        }

        let size = NSSize(width: 1280, height: 860)
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            for section in NavSection.allCases {
                let view = ContentView(initialSelection: section)
                    .environment(monitor)
                    .environment(settings)
                    .environment(terminals)
                    .environment(apps)
                    .environment(PortForwarder())
                    .environment(MediaUploader(monitor: monitor))
                    .frame(width: size.width, height: size.height)
                await render(view, size: size, appearance: appearance,
                             to: dir.appendingPathComponent("\(section.rawValue.lowercased())-\(suffix).png"))
            }
            let menu = MenuBarView().environment(monitor).environment(settings).fixedSize()
                .background(Theme.panel)   // the real menu bar panel draws its own material here
            await render(menu, size: NSSize(width: 360, height: 640), appearance: appearance,
                         to: dir.appendingPathComponent("menubar-\(suffix).png"), fitHeight: true)
            await render(SettingsView().environment(monitor).environment(settings), size: NSSize(width: 520, height: 760),
                         appearance: appearance, to: dir.appendingPathComponent("settings-general-\(suffix).png"))
            await render(AlertSettings().environment(settings), size: NSSize(width: 520, height: 600), appearance: appearance,
                         to: dir.appendingPathComponent("settings-alerts-\(suffix).png"))
            var custom = AppDraft(kind: .other)
            custom.name = "Uptime Kuma"
            custom.id = "uptime-kuma"
            for (preset, name): (AppDraft?, String) in [(AppPresets.vaultwarden, "install-preset"), (nil, "install-types"),
                                                        (AppDraft(kind: .git), "install-git"), (custom, "install-other")] {
                let sheet = InstallSheet(preset: preset, taken: []).environment(apps)
                await render(sheet, size: NSSize(width: 580, height: 680), appearance: appearance,
                             to: dir.appendingPathComponent("\(name)-\(suffix).png"))
            }
            let samples = [URL(fileURLWithPath: NSHomeDirectory() + "/Movies"), URL(fileURLWithPath: "/System/Library/Fonts/Helvetica.ttc")]
            for (dropped, port, name): ([URL], Int?, String) in [(samples, 9091, "media-files"), ([URL(fileURLWithPath: "/tmp/example.torrent")], nil, "media-torrent")] {
                let sheet = AddMediaSheet(dropped: dropped, transmissionPort: port) {}
                    .environment(apps).environment(MediaUploader(monitor: monitor))
                await render(sheet, size: NSSize(width: 560, height: 600), appearance: appearance,
                             to: dir.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
        print("Snapshots written to \(dir.path)")
        exit(0)
    }

    private static func render<V: View>(_ view: V, size: NSSize, appearance: NSAppearance.Name,
                                        to url: URL, fitHeight: Bool = false) async {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: appearance)
        var frame = NSRect(origin: .zero, size: size)
        if fitHeight { frame.size.height = max(host.fittingSize.height, 100) }
        host.frame = frame

        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        // Match the app's hidden title bar (traffic lights over the sidebar).
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))   // off screen
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(900))            // let lists/charts settle
        host.layoutSubtreeIfNeeded()

        // Render the whole window frame (title bar + toolbar), not just the content.
        let target = fitHeight ? host : (window.contentView?.superview ?? host)
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return }
        target.cacheDisplay(in: target.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
