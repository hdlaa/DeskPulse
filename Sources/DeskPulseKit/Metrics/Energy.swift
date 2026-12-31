import Foundation

struct EnergyReport {
    var all: Ranking = .collecting
    var battery: Ranking = .collecting
    var seconds: TimeInterval = 0
    var batterySeconds: TimeInterval = 0
    var hardware = HardwareTotals()
    var batteryHardware = HardwareTotals()
    var saveFailed = false
}

/// Use a dedicated baseline so that opening the live rankings cannot reset the 24-hour totals.
/// All access, including disk I/O, runs on Monitor's serial background queue.
final class EnergyTracker {
    static let directory = URL.applicationSupportDirectory
        .appending(path: "DeskPulse/Energy", directoryHint: .isDirectory)

    private struct Interval: Codable {
        let end: Date
        let seconds: TimeInterval
        let battery: Bool
        let nanojoules: [String: UInt64]?
        // Optional so that pre-upgrade application history remains readable.
        let hardware: HardwareInterval?
    }

    private let directory: URL?
    private let hardware: HardwareSampling?
    private let read: () -> [ProcessUsage]
    private var previous: (date: Date, uptime: TimeInterval, battery: Bool?)?
    private var history: [Interval] = []
    private var saveFailed = false
    private var unavailable = false
    private var lastHour: Int?

    init(directory: URL?, hardware: HardwareSampling? = nil,
         read: @escaping () -> [ProcessUsage] = ProcessReader().sample) {
        self.directory = directory
        self.hardware = hardware
        self.read = read
    }

    // Use the existing one-second battery poll to split intervals on a power-source change.
    // Otherwise sample once a minute, with one short interval on first use.
    func update(onBattery: Bool?, now: Date = Date(),
                uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> EnergyReport? {
        hardware?.tick(uptime: uptime)
        let elapsed = now.timeIntervalSince(previous?.date ?? now)
        let firstSample = history.isEmpty || (hardware != nil && history.last?.hardware == nil)
        if let previous, elapsed >= 0, elapsed < (firstSample ? 10 : 60),
           previous.battery == onBattery, abs(elapsed - (uptime - previous.uptime)) < 2 {
            return nil
        }
        // Reset both baselines together, even after sleep or a wall-clock jump.
        let components = hardware?.checkpoint(seconds: elapsed)
        let processes = read()
        if previous == nil { load(at: now) }
        defer { previous = (now, uptime, onBattery) }

        let cutoff = now.addingTimeInterval(-86400)
        history.removeAll { $0.end <= cutoff || $0.end > now }
        if let previous, elapsed > 0, elapsed <= 90, abs(elapsed - (uptime - previous.uptime)) < 2 {
            // XNU recount reports CPU energy only. A process lifetime before our first
            // sample, a long gap, or time asleep must never be counted as new usage.
            unavailable = !processes.contains { $0.energyDeltaNJ != nil }
            var deltas: [String: UInt64] = [:]
            if !unavailable {
                let owners = RankingReader.owners(of: processes)
                for process in processes {
                    guard let delta = process.energyDeltaNJ, delta > 0,
                          let bundle = owners[process.pid]?.bundle else { continue }
                    deltas[bundle, default: 0] += delta
                }
            }
            if !unavailable || components != nil {
                history.append(Interval(end: now, seconds: elapsed, battery: previous.battery == true,
                                        nanojoules: unavailable ? nil : deltas, hardware: components))
                save(at: now)
            }
        }
        return report(at: now)
    }

    private func report(at now: Date) -> EnergyReport {
        var result = EnergyReport()
        result.saveFailed = saveFailed
        guard !history.isEmpty else {
            if unavailable {
                result.all = .unavailable
                result.battery = .unavailable
            }
            return result
        }
        var all: [String: Double] = [:]
        var battery: [String: Double] = [:]
        let cutoff = now.addingTimeInterval(-86400)
        for interval in history {
            // Prorate the oldest interval when the cutoff falls inside a sample.
            let duration = min(interval.seconds, interval.end.timeIntervalSince(cutoff))
            guard duration > 0 else { continue }
            let fraction = duration / interval.seconds
            if let sample = interval.hardware {
                result.hardware.add(sample, seconds: duration, fraction: fraction)
                if interval.battery {
                    result.batteryHardware.add(sample, seconds: duration, fraction: fraction)
                }
            }
            guard let nanojoules = interval.nanojoules else { continue }
            result.seconds += duration
            if interval.battery { result.batterySeconds += duration }
            for (bundle, energy) in nanojoules {
                let mWh = (Double(energy) / 3_600_000_000) * fraction
                all[bundle, default: 0] += mWh
                if interval.battery { battery[bundle, default: 0] += mWh }
            }
        }
        func top(_ values: [String: Double]) -> Ranking {
            let rows = values.sorted {
                $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }.prefix(5).map { path, value in
                RankedApp(name: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
                          bundle: path, value: value)
            }
            return .measured(rows)
        }
        result.all = result.seconds > 0 ? top(all) : .unavailable
        result.battery = result.seconds > 0 ? top(battery) : .unavailable
        return result
    }

    // Store only per-app deltas. Rewrite one hour, not a full day, on each sample.
    private func hour(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / 3600) }

    private func load(at now: Date) {
        guard let directory else { return }
        let decoder = PropertyListDecoder()
        for index in (hour(now) - 24)...hour(now) {
            let file = directory.appendingPathComponent("hour-\(index).plist")
            guard let data = try? Data(contentsOf: file),
                  let intervals = try? decoder.decode([Interval].self, from: data) else { continue }
            history += intervals.filter { $0.seconds > 0 && $0.seconds <= 90 && hour($0.end) == index }
        }
    }

    private func save(at now: Date) {
        guard let directory else { return }
        let index = hour(now)
        do {
            let files = FileManager.default
            if lastHour != index {
                try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                          attributes: [.posixPermissions: 0o700])
                for file in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                    let name = file.deletingPathExtension().lastPathComponent
                    guard file.pathExtension == "plist", name.hasPrefix("hour-"),
                          let old = Int(name.dropFirst(5)), old < index - 24,
                          try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                    try files.removeItem(at: file)
                }
                lastHour = index
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(history.filter { hour($0.end) == index })
            try data.write(to: directory.appendingPathComponent("hour-\(index).plist"), options: .atomic)
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }
}
