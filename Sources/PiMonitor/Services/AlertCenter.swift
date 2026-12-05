import Foundation
import UserNotifications

/// The active alerts, plus a log of when each was raised and cleared.
/// A plain value type: give it the latest alerts, it tells you what's new.
struct AlertCenter {
    private(set) var active: [Alert] = []
    private(set) var log: [AlertEvent] = []
    var logLimit = 300

    /// Replaces the active alerts and returns the ones that weren't active before.
    @discardableResult
    mutating func update(_ latest: [Alert], at now: Date = Date()) -> [Alert] {
        let oldIDs = Set(active.map(\.id)), newIDs = Set(latest.map(\.id))
        let raised = latest.filter { !oldIDs.contains($0.id) }
        let cleared = active.filter { !newIDs.contains($0.id) }
        for a in raised { log.insert(AlertEvent(date: now, alert: a, raised: true), at: 0) }
        for a in cleared { log.insert(AlertEvent(date: now, alert: a, raised: false), at: 0) }
        if log.count > logLimit { log.removeLast(log.count - logLimit) }
        active = latest
        return raised
    }

    /// Warnings and criticals: the alerts that need you (info notes excluded).
    var problems: [Alert] { active.filter { $0.severity >= .warning } }
    var worstSeverity: Alert.Severity? { active.map(\.severity).max() }
    func alerts(in category: Alert.Category) -> [Alert] { active.filter { $0.category == category } }
}

/// Posts macOS notifications for new warnings and criticals, at most once per alert per app run.
struct AlertNotifier {
    /// UNUserNotificationCenter crashes when the binary isn't inside a .app (e.g. `swift run`).
    let available = Bundle.main.bundleURL.pathExtension == "app"
    private var notified = Set<String>()

    func requestPermission() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    mutating func post(_ alert: Alert, enabled: Bool) {
        guard available, enabled, alert.severity >= .warning, notified.insert(alert.id).inserted else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.detail
        content.sound = alert.severity == .critical ? .default : nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil))
    }
}
