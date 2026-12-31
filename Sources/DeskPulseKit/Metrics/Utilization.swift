import Foundation
import IOKit

struct UtilizationSample {
    let cpuPercent: Double?
    let gpuPercent: Double?
    let memoryUsed: UInt64?
    let memoryTotal: UInt64

    var memoryPercent: Double? {
        guard let memoryUsed, memoryTotal > 0 else { return nil }
        return 100 * Double(memoryUsed) / Double(memoryTotal)
    }
}

/// Call on a single sampling queue so consecutive CPU snapshots stay in order.
final class UtilizationReader {
    private let host = mach_host_self()
    private let physicalMemory = ProcessInfo.processInfo.physicalMemory
    private var previousCPU: host_cpu_load_info_data_t?
    private var accelerator: io_service_t = IO_OBJECT_NULL

    deinit {
        mach_port_deallocate(mach_task_self_, host)
        if accelerator != IO_OBJECT_NULL { IOObjectRelease(accelerator) }
    }

    func sample() -> UtilizationSample {
        UtilizationSample(
            cpuPercent: readCPU(),
            gpuPercent: readGPU(),
            memoryUsed: readMemory(),
            memoryTotal: physicalMemory
        )
    }

    private func readCPU() -> Double? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        defer { previousCPU = info }
        guard let previous = previousCPU else { return nil }

        // Mach reports cumulative 32-bit ticks across all cores. Allow wraparound.
        let (user, system, idle, nice) = info.cpu_ticks
        let (oldUser, oldSystem, oldIdle, oldNice) = previous.cpu_ticks
        let busy = Double(user &- oldUser) + Double(system &- oldSystem) + Double(nice &- oldNice)
        let total = busy + Double(idle &- oldIdle)
        return total > 0 ? 100 * busy / total : nil
    }

    private func readMemory() -> UInt64? {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vm) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        // Estimate App Memory + Wired Memory + Compressed, excluding file cache.
        let app = vm.internal_page_count - min(vm.purgeable_count, vm.internal_page_count)
        let usedPages = UInt64(app) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return min(usedPages * UInt64(vm_kernel_page_size), physicalMemory)
    }

    private func readGPU() -> Double? {
        if accelerator == IO_OBJECT_NULL {
            accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        }
        guard accelerator != IO_OBJECT_NULL else { return nil }
        guard let stats = IORegistryEntryCreateCFProperty(
            accelerator, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? [String: Any] else {
            // Reacquire the service on the next sample if the driver was restarted.
            IOObjectRelease(accelerator)
            accelerator = IO_OBJECT_NULL
            return nil
        }
        guard let value = stats["Device Utilization %"] as? NSNumber,
              (0...100).contains(value.doubleValue) else { return nil }
        return value.doubleValue
    }
}
