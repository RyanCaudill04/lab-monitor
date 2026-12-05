import Foundation

/// What a container can be ranked by. Shared by the Usage screen and the Containers list.
enum UsageMetric: String, CaseIterable, Identifiable {
    case cpu = "CPU", memory = "Memory", disk = "Disk", network = "Network"

    var id: String { rawValue }

    func historyKey(_ container: String) -> String {
        switch self {
        case .cpu: return Metric.containerCPU(container)
        case .memory: return Metric.containerMem(container)
        case .disk: return Metric.containerDisk(container)
        case .network: return Metric.containerNet(container)
        }
    }

    func format(_ value: Double?) -> String {
        guard let value else { return "—" }
        switch self {
        // Idle containers sit well under 1%, so show enough digits to tell them apart.
        case .cpu: return String(format: value < 1 ? "%.2f%%" : value < 10 ? "%.1f%%" : "%.0f%%", value)
        case .memory: return Fmt.bytes(Int64(value))
        case .disk, .network: return Fmt.byteRate(value)
        }
    }
}

/// One running container with its latest usage.
struct UsageEntry: Identifiable {
    let container: Container
    let rates: ContainerRates?
    var id: String { container.id }

    /// nil when it can't be measured (e.g. network for host-network containers).
    func value(_ metric: UsageMetric) -> Double? {
        switch metric {
        case .cpu: return rates?.cpuPct
        case .memory: return container.usage?.memBytes.map(Double.init)
        case .disk: return rates.map { $0.diskRead + $0.diskWrite }
        case .network: return rates?.netTotal
        }
    }

    var memoryIsApproximate: Bool { container.usage?.memExact == false }
}

extension Array where Element == UsageEntry {
    /// Highest first; containers that can't be measured go last, alphabetically.
    func ranked(by metric: UsageMetric) -> [UsageEntry] {
        sorted { a, b in
            switch (a.value(metric), b.value(metric)) {
            case let (x?, y?): return x == y ? a.container.name < b.container.name : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.container.name < b.container.name
            }
        }
    }
}
