import Foundation
import IOKit

struct TemperatureReading {
    let label: String
    let celsius: Double
}

/// Detect the available float probes once per SMC connection, independent of the chip name.
/// Known temperature keys: https://github.com/dkorunic/iSMC/blob/master/src/temp.txt
struct TemperatureProbes {
    private let groups: [(label: String, keys: [String])]

    init(supports: (String) -> Bool) {
        func keys(_ prefix: String, _ suffixes: String) -> Set<String> {
            Set(suffixes.split(separator: " ").map { prefix + $0 }.filter(supports))
        }

        var cpu = keys("Tp", """
            00 04 08 0C 0G 0K 0O 0R 0S 0U 0W 0X 0a 0d 0e 0g 0i 0j 0m 0p 0q 0u 0y
            12 16 1A 1E 1H 1I 1M 1Q 1U 1g 1i 1k 1m 1o 1q 1s 1v 1y
            20 21 24 27 28 2A 2C 2D 2G 2K 2O 2S 2W 2a 3a 4a 5a 7a 8a 9a
            """)
        cpu.formUnion(keys("Te", "04 08 0C 0G 0K 0R 0a 3a"))
        var gpu = keys("Tg", """
            00 04 08 0C 0G 0K 0O 0R 0S 0U 0W 0X 0a 0d 0e 0g 0i 0j 0m 0p 0q 0u 0y
            12 16 1A 1E 1I 1M 1Q 1U 1Y 1c 1g 1k 1o 1s 1x 21 29 2D 2H 2P 2T 2W 2X
            2b 2e 2f 2j 2n 2r 33 3B 3F 3J 3R 3V 3Y 3Z 3d 3h 3l 3p 3t 3x 43
            4D 4G 4P 4S 4V 4Y 4b 4e 4h 4k 50 53 5C 5F 5I 5L 5O 5R 5Y 5b 5h 5q
            5t 63 66 69 6C 6F 6I 6L 6O 6e 6h 6q 6t 6w 70 73 76 7C 7F 7L
            """)

        // Some standalone keys are offset or peak copies on paired layouts.
        // Prefer the primary probe when both exist (e.g. Tg0i and Tg0j on M3).
        for (primary, copy) in [("Tp0S", "Tp0U"), ("Tp0W", "Tp0X"), ("Tp0e", "Tp0g"),
                                ("Tp0i", "Tp0j"), ("Tp1H", "Tp1I")] where cpu.contains(primary) {
            cpu.remove(copy)
        }
        for (primary, copy) in [("Tg0R", "Tg0S"), ("Tg0W", "Tg0X"), ("Tg0d", "Tg0e"),
                                ("Tg0i", "Tg0j"), ("Tg2W", "Tg2X"), ("Tg2e", "Tg2f"),
                                ("Tg3Y", "Tg3Z")] where gpu.contains(primary) {
            gpu.remove(copy)
        }

        // Low Tm keys alone can be memory temperatures. Only include them with
        // the extended CPU cluster bank, whose keys do not overlap memory probes.
        let cluster = keys("Tm", "1E 1I 1M 1Q 1U 1Y 1c 1g 1k 1o 1s 1x 21 25 29 2D 2H 2L 2P 2j 2n")
        if !cluster.isEmpty {
            cpu.formUnion(cluster)
            cpu.formUnion(keys("Tm", "00 04 08 0C 0G 0K 0O 0R 0U 0X 0a 0d 0g 0j 0m 0p 0u"))
        }

        groups = [("CPU", cpu.sorted()), ("GPU", gpu.sorted()),
                  ("电池", ["TB0T"].filter(supports)), ("SSD", ["TH0x"].filter(supports))]
    }

    func sample(read: (String) -> Double?, batteryFallback: () -> Double?) -> [TemperatureReading] {
        groups.compactMap { label, keys in
            // Keep supported keys even if a core is asleep. Never reuse a previous reading.
            let peak = keys.compactMap(read).filter { (1...125).contains($0) }.max()
            guard let value = peak ?? (label == "电池" ? batteryFallback() : nil) else { return nil }
            return TemperatureReading(label: label, celsius: value)
        }
    }
}

/// Use on one sampling queue. Probe names and the AppleSMC interface are private.
final class TemperatureReader {
    private var connection: io_connect_t = IO_OBJECT_NULL
    private var probes: TemperatureProbes?

    deinit { disconnect() }

    func sample() -> [TemperatureReading] {
        if connection == IO_OBJECT_NULL { connect() }

        return probes?.sample(read: readTemperature, batteryFallback: batteryFallback) ?? []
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

        probes = TemperatureProbes { name in
            guard let info = query(Self.fourCC(name), command: .info) else { return false }
            return info.size == 4 && info.type == Self.fourCC("flt ")
        }
    }

    private func disconnect() {
        if connection != IO_OBJECT_NULL { IOServiceClose(connection) }
        connection = IO_OBJECT_NULL
    }

    private static func fourCC(_ name: String) -> UInt32 {
        name.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func readTemperature(_ name: String) -> Double? {
        guard let data = query(Self.fourCC(name), command: .read) else { return nil }
        return Double(Float(bitPattern: data.payload.0))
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
