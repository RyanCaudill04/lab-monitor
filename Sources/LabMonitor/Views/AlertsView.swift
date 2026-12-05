import SwiftUI

struct AlertsView: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        Page(title: "Alerts", subtitle: "\(monitor.alerts.count) active") {
            if monitor.alerts.isEmpty {
                Card { Label("Nothing needs you right now", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good) }
            }
            ForEach(Alert.Category.allCases, id: \.self) { cat in
                let list = monitor.alerts(in: cat)
                if !list.isEmpty {
                    Card(cat.rawValue, subtitle: "\(list.count)") {
                        VStack(alignment: .leading, spacing: 6) { ForEach(list) { AlertRow(alert: $0) } }
                    }
                }
            }
            Card("History", subtitle: "since Lab Monitor opened") {
                if monitor.alertLog.isEmpty {
                    Text("Nothing yet.").foregroundStyle(.secondary)
                }
                ForEach(monitor.alertLog.prefix(100)) { e in
                    HStack(spacing: 8) {
                        Text(Fmt.time.string(from: e.date)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: e.raised ? e.alert.severity.symbol : "checkmark.circle")
                            .foregroundStyle(e.raised ? e.alert.severity.color : Theme.good)
                        Text(e.raised ? e.alert.title : "Cleared: \(e.alert.title)")
                            .foregroundStyle(e.raised ? .primary : .secondary)
                        Spacer()
                        Text(e.alert.category.rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
