import CoreGraphics
import Foundation
import IOKit

enum HardwarePart: String, Codable, CaseIterable {
    case system, backlight, cpu, gpu, memory, neural, display, other
}

/// The stored values are interval energies (mWh), not instantaneous power.
struct HardwareInterval: Codable {
    var mWh: [HardwarePart: Double] = [:]
    var screenSeconds: Double?
}

struct HardwareTotals {
    private(set) var seconds: Double = 0
    private(set) var mWh: [HardwarePart: Double] = [:]
    private(set) var coverage: [HardwarePart: Double] = [:]
    private(set) var screenSeconds: Double?

    mutating func add(_ interval: HardwareInterval, seconds duration: Double, fraction: Double) {
        seconds += duration
        if let screen = interval.screenSeconds, screen.isFinite, screen >= 0 {
            screenSeconds = (screenSeconds ?? 0) + min(duration, screen * fraction)
        }
        for (part, energy) in interval.mWh where part != .other && energy >= 0 && energy.isFinite {
            mWh[part, default: 0] += energy * fraction
            coverage[part, default: 0] += duration
        }
    }

    var breakdown: [(part: HardwarePart, mWh: Double)] {
        var rows = HardwarePart.allCases.compactMap { part -> (part: HardwarePart, mWh: Double)? in
            guard part != .system, let value = mWh[part] else { return nil }
            return (part, value)
        }.sorted { $0.mWh > $1.mWh }
        // The system meter already includes the components. Only derive a remainder
        // if the samples cover the same intervals and their sum is consistent.
        if let total = mWh[.system], !rows.isEmpty, coverage.values.allSatisfy({ $0 == seconds }) {
            let remainder = total - rows.reduce(0) { $0 + $1.mWh }
            if remainder > 0 { rows.append((.other, remainder)) }
        }
        return rows
    }
}

/// Integrate the two power gauges using adjacent samples on the existing monitor timer.
struct PowerWindow {
    struct Point {
        let time: TimeInterval
        let watts: Double?
        let backlightWatts: Double?
        let screenOn: Bool?
    }

    private var last: Point?
    private var system: Double? = 0
    private var backlight: Double? = 0
    private var lit: Double? = 0

    mutating func observe(_ point: Point) {
        defer { last = point }
        guard let last else { return }
        let dt = point.time - last.time
        func integrate(_ sum: Double?, _ a: Double?, _ b: Double?) -> Double? {
            guard let sum, let a, let b, dt > 0, dt <= 5 else { return nil }
            return sum + (a + b) * 0.5 * dt / 3.6
        }
        system = integrate(system, last.watts, point.watts)
        backlight = integrate(backlight, last.backlightWatts, point.backlightWatts)
        if let on = last.screenOn, dt > 0, dt <= 5 {
            if on { lit? += dt }
        } else {
            lit = nil
        }
    }

    mutating func finish() -> HardwareInterval {
        defer { system = 0; backlight = 0; lit = 0 }
        var sample = HardwareInterval()
        sample.mWh[.system] = system
        sample.mWh[.backlight] = backlight
        sample.screenSeconds = lit
        return sample
    }
}

protocol HardwareSampling {
    func tick(uptime: TimeInterval)
    func checkpoint(seconds: TimeInterval) -> HardwareInterval
}

final class HardwareReader: HardwareSampling {
    private let smc: SMCReader
    private lazy var chip = ChipEnergy()
    private var window = PowerWindow()
    private var displays = [CGDirectDisplayID](repeating: 0, count: 16)

    init(smc: SMCReader) {
        self.smc = smc
    }

    func tick(uptime: TimeInterval) {
        var count: UInt32 = 0
        var screenOn: Bool?
        var internalOn: Bool?
        if CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success, count > 0 {
            let active = displays.prefix(Int(count)).filter { CGDisplayIsActive($0) != 0 && CGDisplayIsAsleep($0) == 0 }
            screenOn = !active.isEmpty
            internalOn = active.contains { CGDisplayIsBuiltin($0) != 0 }
        }
        // PDTR is adapter input and may include battery charging. Never count it as the system load.
        let system = smc.value("PSTR").flatMap { $0 > 0 && $0 < 2000 ? $0 : nil } ?? systemLoad()
        var backlight: Double?
        for key in ["PBLR", "PBwo", "PDBR"] {
            guard let value = smc.value(key), value >= 0, value < 100 else { continue }
            if internalOn == false { backlight = 0; break }
            if value > 0 { backlight = value; break }
        }
        window.observe(.init(time: uptime, watts: system, backlightWatts: backlight, screenOn: screenOn))
    }

    func checkpoint(seconds: TimeInterval) -> HardwareInterval {
        var interval = window.finish()
        let energy = chip?.measure() ?? [:]
        for (part, value) in energy where value.isFinite && value >= 0 && value * 3.6 <= 2000 * seconds {
            interval.mWh[part] = value
        }
        return interval
    }

    private func systemLoad() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let data = IORegistryEntryCreateCFProperty(service, "PowerTelemetryData" as CFString,
                                                         kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
              let load = data["SystemLoad"] as? NSNumber else { return nil }
        let watts = load.doubleValue / 1000
        return watts > 0 && watts < 2000 ? watts : nil
    }
}
