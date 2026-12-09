import Foundation

/// The Pi's drives and what's using them, from the collector's `storage` section.
struct Storage: Decodable {
    let drives: [Drive]
    /// The folders from Settings › Storage whose contents can move, and where each is on every drive.
    let movable: [MovableFolder]
    /// Measured in the background every few minutes; nil until the first measurement.
    let usage: Usage?
    /// Mount points /etc/fstab lists that aren't mounted right now.
    let unmounted: [String]

    struct Drive: Decodable, Identifiable {
        let name: String
        let path: String
        let size: Int64
        let model: String?
        let transport: String?
        let removable: Bool
        let partitions: [Partition]
        var id: String { path }

        var kind: String {
            switch transport {
            case "nvme": return "SSD"
            case "mmc": return "SD card"
            case "usb": return "USB drive"
            default: return "Drive"
            }
        }
        var symbol: String {
            switch transport {
            case "mmc": return "sdcard.fill"
            case "usb": return "externaldrive.fill"
            default: return "internaldrive.fill"
            }
        }
        var mounts: [String] { partitions.compactMap(\.mountpoint) }
        func holds(_ mount: String) -> Bool { mounts.contains(mount) }
    }

    struct Partition: Decodable, Identifiable {
        let name: String
        let path: String
        let size: Int64
        let fstype: String?
        let label: String?
        let mountpoint: String?
        let fsSize: Int64?
        /// Used and free as `df` shows them. ext4 keeps about 5% for root, so they add up to less than fsSize.
        let fsUsed: Int64?
        let fsAvail: Int64?
        var id: String { path }
        var used: Int64? { fsUsed }
        /// How full it is for you, like df's Use%: used / (used + free).
        var usedFraction: Double? {
            guard let used = fsUsed, let free = fsAvail, used + free > 0 else { return nil }
            return Double(used) / Double(used + free)
        }
    }

    struct MovableFolder: Decodable, Identifiable {
        /// As written in Settings, e.g. "~/media/Movies".
        let name: String
        /// One per data drive, e.g. ~/media/Movies on "/" and /mnt/data/media/Movies on "/mnt/data".
        let locations: [Location]
        var id: String { name }

        struct Location: Decodable, Hashable {
            let mount: String
            let path: String
            let exists: Bool
        }
    }

    struct Usage: Decodable {
        let t: Double
        let places: [Place]
        let items: [Item]
        let docker: [DockerUsage]
        var date: Date { Date(timeIntervalSince1970: t) }
    }

    struct Place: Decodable, Identifiable {
        let name: String
        let path: String
        let mount: String
        let bytes: Int64
        var id: String { path }
    }

    /// Something inside a movable folder: a file, or a folder like one film.
    struct Item: Decodable, Identifiable {
        let folder: String
        let name: String
        let path: String
        let mount: String
        let bytes: Int64
        var id: String { path }
    }

    struct DockerUsage: Decodable {
        let type: String
        let bytes: Int64
        let reclaimable: Int64
    }

    func drive(holding mount: String) -> Drive? { drives.first { $0.holds(mount) } }
}
