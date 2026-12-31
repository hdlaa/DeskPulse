import Foundation

enum Metric: String, CaseIterable {
    case cpu = "CPU", gpu = "GPU", memory = "内存"

    func format(_ value: Double) -> String {
        switch self {
        case .cpu: return value < 0.1 ? "<0.1%" : String(format: "%.1f%%", value)
        case .gpu: return value < 0.1 ? "<0.1 ms/s" : String(format: "%.1f ms/s", value)
        case .memory:
            return value >= 1_073_741_824
                ? String(format: "%.2f GB", value / 1_073_741_824)
                : String(format: "%.0f MB", value / 1_048_576)
        }
    }
}

struct RankedApp {
    let name: String
    let bundle: String?
    let value: Double
}

enum Ranking {
    case collecting, unavailable, measured([RankedApp])
}

/// Created when the detail panel opens. No process data is kept after it closes.
final class RankingReader {
    private let processes = ProcessReader()
    private let gpu = GPUProcessReader()
    private var firstSample = true

    func sample() -> [Metric: Ranking] {
        defer { firstSample = false }
        return Self.rank(processes: processes.sample(), gpu: gpu.sample(),
                         cores: ProcessInfo.processInfo.activeProcessorCount, first: firstSample)
    }

    private struct Owner: Hashable {
        let name: String
        let bundle: String?
    }

    static func rank(processes: [ProcessUsage], gpu: [pid_t: GPUProcessUsage]?,
                     cores: Int, first: Bool) -> [Metric: Ranking] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { _, last in last })
        var owners: [pid_t: Owner] = [:]
        var cpuByApp: [Owner: Double] = [:]
        var memoryByApp: [Owner: Double] = [:]
        var gpuByApp: [Owner: Double] = [:]

        // The outermost app also owns nested helper apps (e.g. browser renderers).
        // For binaries outside a bundle, walk a bounded parent chain to find the host.
        func owner(of process: ProcessUsage) -> Owner {
            var candidate: ProcessUsage? = process
            for _ in 0..<16 {
                guard let item = candidate, item.pid > 1 else { break }
                if let path = item.path, let end = path.range(of: ".app/Contents/") {
                    let bundle = String(path[..<end.lowerBound]) + ".app"
                    let name = bundle.split(separator: "/").last.map { String($0.dropLast(4)) }
                    return Owner(name: name ?? item.name, bundle: bundle)
                }
                candidate = byPID[item.parent]
            }
            return Owner(name: process.name, bundle: nil)
        }

        for process in processes {
            let app = owner(of: process)
            owners[process.pid] = app
            memoryByApp[app, default: 0] += Double(process.physicalBytes)
            if let cpu = process.cpuPercent {
                cpuByApp[app, default: 0] += cpu / Double(max(1, cores))
            }
        }
        for (pid, usage) in gpu ?? [:] {
            let app = owners[pid] ?? Owner(name: usage.name, bundle: nil)
            // Convert percent to GPU milliseconds per second, including overlapping queues.
            gpuByApp[app, default: 0] += usage.percent * 10
        }
        func top(_ values: [Owner: Double]) -> Ranking {
            let rows = values.filter { $0.value > 0 }.sorted {
                $0.value == $1.value ? $0.key.name < $1.key.name : $0.value > $1.value
            }.prefix(5).map { RankedApp(name: $0.key.name, bundle: $0.key.bundle, value: $0.value) }
            return .measured(rows)
        }
        return [
            .cpu: processes.isEmpty ? .unavailable : (first ? .collecting : top(cpuByApp)),
            .memory: processes.isEmpty ? .unavailable : top(memoryByApp),
            .gpu: gpu == nil ? .unavailable : (first ? .collecting : top(gpuByApp))
        ]
    }
}
