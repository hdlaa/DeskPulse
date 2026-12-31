import Foundation

struct ProcessUsage {
    let pid: pid_t
    let parent: pid_t
    let name: String
    let path: String?
    let cpuPercent: Double?  // 100% is one fully occupied core.
    let physicalBytes: UInt64
    var energyDeltaNJ: UInt64? = nil
}

/// Sample on one serial queue. Discard exited processes at the end of each scan.
final class ProcessReader {
    private struct Record {
        let start: UInt64
        let executable: UUID
        let path: String?
        let name: String
        let cpuTicks: UInt64
        let energyNJ: UInt64
        let sampledAt: UInt64
    }

    private var lastScan: UInt64?
    private var previous: [pid_t: Record] = [:]
    private var pids = [pid_t](repeating: 0, count: 1024)
    private var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    private let maxInterval: UInt64 = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return 15_000_000_000 * UInt64(timebase.denom) / UInt64(timebase.numer)
    }()

    func sample() -> [ProcessUsage] {
        let scanStart = mach_absolute_time()
        defer { lastScan = scanStart }
        var count = 0
        repeat {
            let bytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
            count = Int(proc_listallpids(&pids, bytes))
            guard count > 0 else { previous.removeAll(); return [] }
            if count < pids.count { break }
            pids = [pid_t](repeating: 0, count: pids.count * 2)
        } while true

        var next: [pid_t: Record] = [:]
        var samples: [ProcessUsage] = []
        next.reserveCapacity(previous.count)
        samples.reserveCapacity(previous.count)
        for pid in pids.prefix(count) where pid > 0 {
            guard let info = usage(pid), info.ri_proc_start_abstime > 0,
                  info.ri_proc_exit_abstime == 0 else { continue }
            let now = mach_continuous_time()
            var bsd = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: bsd))
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size,
                  bsd.pbi_pid == pid, bsd.pbi_status != SZOMB else { continue }

            let start = info.ri_proc_start_abstime
            let executable = UUID(uuid: info.ri_uuid)
            let cpuTicks = info.ri_user_time + info.ri_system_time
            let path: String?
            let name: String
            var percent: Double?
            var energyDelta: UInt64?
            // Start time protects against PID reuse. exec() can also change the binary in place.
            if let old = previous[pid], old.start == start, old.executable == executable {
                if info.ri_energy_nj > 0, info.ri_energy_nj >= old.energyNJ {
                    energyDelta = info.ri_energy_nj - old.energyNJ
                }
                path = old.path
                name = old.name
                let elapsed = now &- old.sampledAt
                if elapsed > 0, elapsed <= maxInterval, cpuTicks >= old.cpuTicks {
                    // Both rusage and the continuous clock use Mach ticks, not nanoseconds.
                    percent = 100 * Double(cpuTicks - old.cpuTicks) / Double(elapsed)
                }
            } else {
                // A new task can contribute its lifetime only when it started inside this interval.
                if let lastScan, start > lastScan, info.ri_energy_nj > 0 {
                    energyDelta = info.ri_energy_nj
                }
                let length = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
                path = length > 0 ? String(cString: pathBuffer) : nil
                name = path?.split(separator: "/").last.map(String.init)
                    ?? Self.text(bsd.pbi_name) ?? Self.text(bsd.pbi_comm) ?? "PID \(pid)"
            }
            next[pid] = Record(start: start, executable: executable, path: path, name: name,
                               cpuTicks: cpuTicks, energyNJ: info.ri_energy_nj, sampledAt: now)
            samples.append(ProcessUsage(pid: pid, parent: pid_t(bsd.pbi_ppid), name: name,
                                        path: path, cpuPercent: percent, physicalBytes: info.ri_phys_footprint,
                                        energyDeltaNJ: energyDelta))
        }
        previous = next
        return samples
    }

    private func usage(_ pid: pid_t) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let capacity = MemoryLayout<rusage_info_v6>.size / MemoryLayout<rusage_info_t?>.stride
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: capacity) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        return result == 0 ? info : nil
    }

    private static func text<T>(_ field: T) -> String? {
        withUnsafeBytes(of: field) {
            let chars = $0.prefix { $0 != 0 }
            return chars.isEmpty ? nil : String(decoding: chars, as: UTF8.self)
        }
    }
}
