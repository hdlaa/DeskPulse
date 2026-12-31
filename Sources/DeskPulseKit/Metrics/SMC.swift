import Foundation
import IOKit

/// One read-only AppleSMC connection for temperature and power on the metrics queue.
final class SMCReader {
    private var connection: io_connect_t = IO_OBJECT_NULL
    private var supported: [String: Bool] = [:]
    private var retryAfter: TimeInterval = 0

    deinit { disconnect() }

    func supports(_ name: String) -> Bool {
        if connection == IO_OBJECT_NULL {
            let now = ProcessInfo.processInfo.systemUptime
            guard now >= retryAfter else { return false }
            connect()
            guard connection != IO_OBJECT_NULL else {
                retryAfter = now + 10
                return false
            }
        }
        if let known = supported[name] { return known }
        let info = query(Self.fourCC(name), command: .info)
        let valid = info?.size == 4 && info?.type == Self.fourCC("flt ")
        if connection != IO_OBJECT_NULL { supported[name] = valid }
        return valid
    }

    func value(_ name: String) -> Double? {
        guard supports(name), let data = query(Self.fourCC(name), command: .read) else { return nil }
        let value = Double(Float(bitPattern: data.payload.0))
        return value.isFinite ? value : nil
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
    }

    private func disconnect() {
        if connection != IO_OBJECT_NULL { IOServiceClose(connection) }
        connection = IO_OBJECT_NULL
        supported.removeAll()
    }

    private static func fourCC(_ name: String) -> UInt32 {
        name.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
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
