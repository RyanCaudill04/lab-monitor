import SwiftUI

struct AlertsView: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        Page(title: "Alerts", subtitle: "\(monitor.alerts.count) active") {
            if monitor.alerts.isEmpty {
                Card { Label("All clear.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            ForEach(Alert.Category.allCases, id: \.self) { cat in
                let list = monitor.alerts(in: cat)
                if !list.isEmpty {
                    Card(cat.rawValue, subtitle: "\(list.count)") {
                        ForEach(list) { AlertRow(alert: $0) }
                    }
                }
            }
            Card("History", subtitle: "raised and cleared since the app started") {
                if monitor.alertLog.isEmpty {
                    Text("Nothing yet.").foregroundStyle(.secondary)
                }
                ForEach(monitor.alertLog.prefix(100)) { e in
                    HStack(spacing: 8) {
                        Text(Fmt.time.string(from: e.date)).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Image(systemName: e.raised ? e.alert.severity.symbol : "checkmark.circle")
                            .foregroundStyle(e.raised ? e.alert.severity.color : .green)
                        Text(e.raised ? e.alert.title : "Cleared: \(e.alert.title)")
                            .foregroundStyle(e.raised ? .primary : .secondary)
                        Spacer()
                        Badge(text: e.alert.category.rawValue)
                    }
                }
            }
        }
    }
}
