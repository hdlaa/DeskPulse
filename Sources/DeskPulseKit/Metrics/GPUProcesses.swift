import Foundation
import IOKit

struct GPUProcessUsage {
    let name: String
    /// GPU execution time divided by elapsed time, in percent. Queues can overlap.
    let percent: Double
}

/// Sample serially. Apple GPU clients are children of the accelerator in IOService.
final class GPUProcessReader {
    private struct Client {
        let pid: pid_t
        let name: String
        let times: [UInt64]
    }

    private var previous: [UInt64: Client] = [:]
    private var lastSample: UInt64?

    /// nil if counters are inaccessible, an empty result while acquiring a baseline.
    func sample() -> [pid_t: GPUProcessUsage]? {
        let now = DispatchTime.now().uptimeNanoseconds
        guard let clients = snapshot() else {
            previous.removeAll()
            lastSample = nil
            return nil
        }
        defer {
            previous = clients
            lastSample = now
        }
        guard let lastSample, now > lastSample else { return [:] }
        let elapsed = Double(now - lastSample)
        var usage: [pid_t: GPUProcessUsage] = [:]
        nextClient: for (id, client) in clients {
            // A single PID can own several clients. Do not subtract across a client
            // replacement, changed queue layout, or counter reset.
            guard let old = previous[id], old.pid == client.pid,
                  old.times.count == client.times.count else { continue }
            var delta = 0.0
            for (newTime, oldTime) in zip(client.times, old.times) {
                guard newTime >= oldTime else { continue nextClient }
                delta += Double(newTime - oldTime)
            }
            let percent = (usage[client.pid]?.percent ?? 0) + delta / elapsed * 100
            usage[client.pid] = GPUProcessUsage(name: client.name, percent: percent)
        }
        return usage
    }

    private func snapshot() -> [UInt64: Client]? {
        let accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard accelerator != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(accelerator) }
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var clients: [UInt64: Client] = [:]
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let fields = properties?.takeRetainedValue() as? [String: Any],
                  let usage = fields["AppUsage"] as? [[String: Any]], !usage.isEmpty,
                  let creator = fields["IOUserClientCreator"] as? String,
                  creator.hasPrefix("pid "), let comma = creator.firstIndex(of: ","),
                  let pid = pid_t(creator.dropFirst(4).prefix(upTo: comma)), pid > 0 else { continue }

            // AGX reports accumulated GPU time in nanoseconds for each Metal or GL/CL queue.
            let times = usage.compactMap { ($0["accumulatedGPUTime"] as? NSNumber)?.uint64Value }
            var id: UInt64 = 0
            guard times.count == usage.count,
                  IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else { continue }
            let name = creator[creator.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            clients[id] = Client(pid: pid, name: name, times: times)
        }
        guard IOIteratorIsValid(iterator) != 0, !clients.isEmpty else { return nil }
        return clients
    }
}
