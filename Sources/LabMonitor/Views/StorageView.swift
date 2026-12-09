import SwiftUI

/// Every drive on the Pi, how full each partition is and what's using the space, and the
/// folders from Settings › Storage, whose contents move between drives.
struct StorageView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppManager.self) private var apps

    var body: some View {
        if let s = monitor.snapshot {
            let storage = s.storage
            Page(title: "Storage", subtitle: subtitle(storage)) {
                let issues = monitor.alerts(in: .system).filter { $0.rule == .disk || $0.rule == .driveMissing }
                if !issues.isEmpty {
                    Card("Needs attention") { VStack(alignment: .leading, spacing: 6) { ForEach(issues) { AlertRow(alert: $0) } } }
                }
                // The drive the Pi runs from first.
                ForEach(storage.drives.sorted { $0.holds("/") && !$1.holds("/") }) { drive in
                    DriveCard(drive: drive, usage: storage.usage)
                }
                MovableCard(storage: storage)
            }
        }
    }

    private func subtitle(_ storage: Storage) -> String {
        let drives = Fmt.count(storage.drives.count, "drive")
        guard let usage = storage.usage else { return "\(drives). Measuring folder sizes…" }
        return "\(drives). Folder sizes measured \(Fmt.ago(usage.date))."
    }
}

/// One drive: its partitions, then the biggest things on it.
private struct DriveCard: View {
    var drive: Storage.Drive
    var usage: Storage.Usage?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                IconTile(symbol: drive.symbol, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(drive.kind).font(Theme.panelTitle)
                    Text([drive.model, Fmt.bytes(drive.size), drive.path].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.label).foregroundStyle(.secondary)
                }
                Spacer()
                if drive.holds("/") { Pill(text: "System drive", level: .ok) }
            }
            ForEach(drive.partitions) { PartitionRow(partition: $0) }
            if drive.partitions.isEmpty {
                Text("No partitions. Set it up with pi/setup-storage-drive.sh.").font(Theme.label).foregroundStyle(.secondary)
            }
            let rows = spaceRows
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("What's using space").font(.system(size: 13, weight: .semibold))
                    ForEach(rows, id: \.name) { row in
                        HStack(spacing: 10) {
                            Text(row.name).lineLimit(1)
                            if let note = row.note { Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer(minLength: 8)
                            Text(Fmt.bytes(row.bytes)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(Theme.label)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .well()
    }

    /// The biggest folders on this drive (and Docker's data on the system drive), then the rest.
    private var spaceRows: [(name: String, note: String?, bytes: Int64)] {
        guard let usage else { return [] }
        var rows: [(name: String, note: String?, bytes: Int64)] = usage.places
            .filter { drive.holds($0.mount) && $0.bytes > 0 }
            .map { ($0.name, nil, $0.bytes) }
        if drive.holds("/") {
            rows += usage.docker.filter { $0.bytes > 0 }.map {
                ("Docker \($0.type.lowercased())", $0.reclaimable > 0 ? "\(Fmt.bytes($0.reclaimable)) unused" : nil, $0.bytes)
            }
        }
        rows = Array(rows.sorted { $0.bytes > $1.bytes }.prefix(8))   // the rest counts as everything else
        let used = drive.partitions.compactMap(\.used).reduce(0, +)
        let rest = used - rows.map(\.bytes).reduce(0, +)
        if !rows.isEmpty, rest > 0 {
            rows.append((drive.holds("/") ? "System and everything else" : "Everything else", nil, rest))
        }
        return rows
    }
}

private struct PartitionRow: View {
    var partition: Storage.Partition

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(partition.mountpoint ?? partition.label ?? partition.name).font(.system(size: 14, weight: .medium))
                Text([partition.label, partition.fstype, partition.name].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                if let used = partition.used, let free = partition.fsAvail {
                    Text("\(Fmt.bytes(used)) used · \(Fmt.bytes(free)) free").font(Theme.label).foregroundStyle(.secondary).monospacedDigit()
                } else {
                    Text("Not mounted · \(Fmt.bytes(partition.size))").font(Theme.label).foregroundStyle(.secondary)
                }
            }
            if let fraction = partition.usedFraction {
                Meter(fraction: fraction, tint: fraction > 0.9 ? Theme.critical : Theme.series1)
            }
        }
    }
}

/// The contents of each movable folder, wherever they are, with a button that moves an item
/// to the same folder on another drive.
private struct MovableCard: View {
    @Environment(AppManager.self) private var apps
    var storage: Storage

    var body: some View {
        Card("Folders that can move", subtitle: "Move things between drives, e.g. what you use less to a bigger, slower drive.") {
            if storage.movable.isEmpty {
                Text("Choose folders in Settings › General › Storage, e.g. ~/media/Movies. Each item inside can then move to the same folder on another drive.")
                    .font(Theme.label).foregroundStyle(.secondary)
            } else if storage.movable.allSatisfy({ $0.locations.count < 2 }) {
                Text("Only one drive holds data. Mount another drive to move things to it.")
                    .font(Theme.label).foregroundStyle(.secondary)
            }
            ForEach(storage.movable) { folder in
                let items = (storage.usage?.items ?? []).filter { $0.folder == folder.name }
                VStack(alignment: .leading, spacing: 0) {
                    Text(folder.name).font(.system(size: 13, weight: .semibold)).monospaced()
                    if items.isEmpty {
                        Text(storage.usage == nil ? "Measuring…" : "Empty on every drive.")
                            .font(Theme.label).foregroundStyle(.secondary).padding(.top, 6)
                    }
                    ForEach(items) { item in
                        row(item, folder: folder)
                        if item.id != items.last?.id { Hairline() }
                    }
                }
            }
        }
    }

    private func row(_ item: Storage.Item, folder: Storage.MovableFolder) -> some View {
        let here = storage.drive(holding: item.mount)
        let targets = folder.locations.filter { $0.mount != item.mount }
        let busy = apps.isBusy(item.path)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1)
                Text(driveName(here, item.mount)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(Fmt.bytes(item.bytes)).foregroundStyle(.secondary).monospacedDigit()
            if let busy {
                Spinner(size: 12)
                Text(busy).font(.caption).foregroundStyle(.secondary)
            } else if targets.count == 1, let target = targets.first {
                Button("Move to \(driveName(storage.drive(holding: target.mount), target.mount))") {
                    Task { await apps.move(item, to: target) }
                }
                .buttonStyle(.smallQuietAction)
            } else if !targets.isEmpty {
                DropMenu(items: targets.map { target in
                    MenuItem(driveName(storage.drive(holding: target.mount), target.mount), symbol: "internaldrive") {
                        Task { await apps.move(item, to: target) }
                    }
                }) {
                    HStack(spacing: 4) {
                        Text("Move to")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                }
                .buttonStyle(.smallQuietAction)
            }
        }
        .font(Theme.label)
        .padding(.vertical, 8)
    }

    /// "SD card (/mnt/data)", or just the mount point if the drive isn't known.
    private func driveName(_ drive: Storage.Drive?, _ mount: String) -> String {
        guard let drive else { return mount }
        return "\(drive.kind) (\(mount))"
    }
}
