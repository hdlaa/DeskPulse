import Foundation
import IOKit

struct TemperatureReading {
    let label: String
    let celsius: Double
}

/// Use on one sampling queue. Probe names and the AppleSMC interface are private.
final class TemperatureReader {
    private var connection: io_connect_t = IO_OBJECT_NULL
    private var probes: [(label: String, keys: [UInt32])] = []

    deinit { disconnect() }

    func sample() -> [TemperatureReading] {
        if connection == IO_OBJECT_NULL { connect() }

        var readings: [TemperatureReading] = []
        for group in probes {
            // Report the hottest valid probe in this sample, never a previous value.
            let peak = group.keys.compactMap(readTemperature).max()
            let value = peak ?? (group.label == "电池" ? batteryFallback() : nil)
            if let value {
                readings.append(TemperatureReading(label: group.label, celsius: value))
            }
        }
        return readings
    }

    private func connect() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        if service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            var port: io_connect_t = IO_OBJECT_NULL
            if IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS {
                connection = port
            }
        }

        // Validate each candidate once. Avoid scanning thousands of unrelated SMC keys.
        probes = Self.candidates().map { label, names in
            (label, names.map(Self.fourCC).filter { key in
                guard let info = query(key, command: .info) else { return false }
                return info.size == 4 && info.type == Self.fourCC("flt ")
            })
        }
    }

    private func disconnect() {
        if connection != IO_OBJECT_NULL { IOServiceClose(connection) }
        connection = IO_OBJECT_NULL
    }

    private static func candidates() -> [(String, [String])] {
        var cpu: [String] = []
        var gpu: [String] = []
        var brand = [CChar](repeating: 0, count: 128)
        var size = brand.count
        if sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0) == 0,
           ["Apple M5 Pro", "Apple M5 Max"].contains(String(cString: brand)) {
            // Observed on Mac17,9. Tm is CPU here but has other meanings on older chips.
            // Sensor identification: https://github.com/dkorunic/iSMC/blob/master/src/temp.txt
            func keys(_ prefix: String, _ suffixes: String) -> [String] {
                suffixes.split(separator: " ").map { prefix + $0 }
            }
            cpu = keys("Tp", "00 04 08 0C 0G 0K 0O 0R 0U 0X 0a 0d 0g 0j 0m 0p 0u 0y 1E 1I 1Q 1U 1g")
                + keys("Tm", "00 04 08 0C 0G 0K 0O 0R 0U 0X 0a 0d 0g 0j 0m 0p 0u 1E 1I")
                + keys("Tm", "1M 1Q 1U 1Y 1c 1g 1k 1o 1s 1x 21 25 29 2D 2H 2L 2P 2j 2n")
            gpu = keys("Tg", "08 0C 0O 0R 0U 0X 0a 0d 0g 0j 12 16 1I 1M 1Q 1U 1Y 1c 1k 1o 1x")
                + keys("Tg", "29 2D 2P 2T 2X 2b 2f 2j 2n 2r 3B 3F 3R 3V 3Z 3d 3h 3l 3t 3x 43")
        }
        return [("CPU", cpu), ("GPU", gpu), ("电池", ["TB0T"]), ("SSD", ["TH0x"])]
    }

    private static func fourCC(_ name: String) -> UInt32 {
        name.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func readTemperature(_ key: UInt32) -> Double? {
        guard let data = query(key, command: .read) else { return nil }
        let value = Double(Float(bitPattern: data.payload.0))
        return (1...125).contains(value) ? value : nil
    }

    private func batteryFallback() -> Double? {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(battery) }
        guard let number = IORegistryEntryCreateCFProperty(
            battery, "Temperature" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? NSNumber else { return nil }
        let celsius = number.doubleValue / 10 - 273.15 // tenths of kelvin
        return (1...100).contains(celsius) ? celsius : nil
    }

    private enum Command: UInt8 { case info = 9, read = 5 }

    // AppleSMC selector 2 exchanges an 80-byte packet. Only key info and reads are used.
    private struct Packet {
        var key: UInt32 = 0
        var versionAndLimits: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0, 0)
        var size: UInt32 = 0
        var type: UInt32 = 0
        var attributesAndPadding: UInt32 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var padding: UInt8 = 0
        var index: UInt32 = 0
        var payload: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0, 0, 0, 0)
    }

    private func query(_ key: UInt32, command: Command) -> Packet? {
        guard connection != IO_OBJECT_NULL, MemoryLayout<Packet>.size == 80 else { return nil }
        var input = Packet()
        input.key = key
        input.size = command == .read ? 4 : 0
        input.command = command.rawValue
        var output = Packet()
        var count = MemoryLayout<Packet>.size
        let result = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<Packet>.size, &output, &count)
        guard result == KERN_SUCCESS else {
            disconnect() // Recover on the next sample, e.g. after wake.
            return nil
        }
        guard count == MemoryLayout<Packet>.size, output.result == 0 else { return nil }
        return output
    }
}
