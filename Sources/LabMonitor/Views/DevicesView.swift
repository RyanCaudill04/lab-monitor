import SwiftUI

/// Everything plugged into the Pi router, one card per device.
/// New devices appear here automatically when they get a DHCP lease.
struct DevicesView: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        if let r = monitor.snapshot?.router {
            let online = r.leases.filter(\.isReachable).count
            Page(title: "Devices", subtitle: "\(r.leases.count) on the Pi's network, \(online) online") {
                if r.leases.isEmpty {
                    ContentUnavailableView {
                        Label("No devices yet", systemImage: "cable.connector")
                    } description: {
                        Text("Plug something into the Pi's Ethernet port and it will show up here.")
                    }
                    .well()
                }
                ForEach(r.leases) { DeviceCard(lease: $0, router: r, onlyDevice: r.leases.count == 1) }
            }
        }
    }
}

struct DeviceCard: View {
    @Environment(Monitor.self) private var monitor
    var lease: Lease
    var router: Router
    var onlyDevice: Bool
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let name = monitor.settings.name(for: lease)
        let flows = router.flows(from: lease.ip)
        let lookups = router.lookups(from: lease.ip)

        Card {
            HStack(spacing: 14) {
                IconTile(symbol: Vendor.symbol(for: name), size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 18, weight: .semibold))
                    HStack(spacing: 6) {
                        StatusDot(level: lease.isReachable ? .ok : .off, size: 7)
                        Text(lease.isReachable ? "Online" : "Idle").foregroundStyle(.secondary)
                    }
                    .font(Theme.label)
                }
                Spacer()
                Button("Rename") { newName = name; renaming = true }
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Address", value: lease.ip)
                    Stat(label: "Hardware address", value: lease.mac)
                    Stat(label: "Lease renews", value: Fmt.until(lease.expiry))
                    Stat(label: "Open connections", value: "\(flows.count)")
                }
            }

            if onlyDevice {
                VStack(alignment: .leading, spacing: 4) {
                    Sparkline(samples: monitor.history[Metric.lanDown]).frame(height: 40)
                    Text("Download \(Fmt.rate(monitor.history.last(Metric.lanDown))), upload \(Fmt.rate(monitor.history.last(Metric.lanUp))). It's the only device, so this is all LAN traffic.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: Theme.gap) {
                column("Talking to", empty: "No open connections", isEmpty: flows.isEmpty) {
                    ForEach(flows.prefix(6)) { f in
                        HStack {
                            Text(f.destination).font(Theme.mono).lineLimit(1)
                            Spacer()
                            Text(f.service).foregroundStyle(.secondary)
                        }
                    }
                }
                column("Looked up recently", empty: "No DNS lookups in the last 30 minutes", isEmpty: lookups.isEmpty) {
                    ForEach(topDomains(lookups), id: \.self) { d in
                        Text(d).font(Theme.mono).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
        .alert("Rename device", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let trimmed = newName.trimmingCharacters(in: .whitespaces)
                monitor.settings.deviceNames[lease.mac] = trimmed.isEmpty ? nil : trimmed
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Shown everywhere in Lab Monitor for \(lease.mac).")
        }
    }

    private func column<C: View>(_ title: String, empty: String, isEmpty: Bool, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            if isEmpty { Text(empty).foregroundStyle(.secondary).font(Theme.label) }
            content().font(Theme.label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func topDomains(_ qs: [DNSQuery]) -> [String] {
        Dictionary(grouping: qs, by: \.name)
            .sorted { $0.value.count > $1.value.count }
            .prefix(6).map(\.key)
    }
}
