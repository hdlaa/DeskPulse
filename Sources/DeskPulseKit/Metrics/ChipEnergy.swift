import Foundation

/// Optional system telemetry. Resolve private IOReport symbols at runtime so missing
/// support only removes the corresponding hardware rows, not the whole widget.
final class ChipEnergy {
    private typealias Channels = @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias Subscribe = @convention(c) (CFTypeRef?, CFMutableDictionary,
        UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    private typealias Sample = @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Label = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Reading = @convention(c) (CFDictionary, Int32) -> Int64

    private static let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL)
    private let channels: CFMutableDictionary
    private let subscription: CFTypeRef
    private let sample: Sample
    private let delta: Delta
    private let name: Label
    private let unit: Label
    private let value: Reading
    private var previous: CFDictionary?

    init?() {
        guard let library = Self.library else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let address = dlsym(library, name) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        guard let copyChannels = symbol("IOReportCopyChannelsInGroup", Channels.self),
              let subscribe = symbol("IOReportCreateSubscription", Subscribe.self),
              let sample = symbol("IOReportCreateSamples", Sample.self),
              let delta = symbol("IOReportCreateSamplesDelta", Delta.self),
              let name = symbol("IOReportChannelGetChannelName", Label.self),
              let unit = symbol("IOReportChannelGetUnitLabel", Label.self),
              let value = symbol("IOReportSimpleGetIntegerValue", Reading.self),
              let source = copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let channels = CFDictionaryCreateMutableCopy(nil, 0, source) else { return nil }
        var subscribed: Unmanaged<CFMutableDictionary>?
        let token = subscribe(nil, channels, &subscribed, 0, nil)?.takeRetainedValue()
        subscribed?.release()
        guard let token else { return nil }
        self.channels = channels
        self.subscription = token
        self.sample = sample
        self.delta = delta
        self.name = name
        self.unit = unit
        self.value = value
    }

    /// Read cumulative counters at both ends of the interval. No waiting or subprocess.
    func measure() -> [HardwarePart: Double] {
        let current = sample(subscription, channels, nil)?.takeRetainedValue()
        defer { previous = current }
        guard let previous, let current, let changes = delta(previous, current, nil)?.takeRetainedValue(),
              let entries = (changes as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return [:] }
        var readings: [String: Double] = [:]
        for entry in entries {
            let item = entry as CFDictionary
            guard let channel = name(item)?.takeUnretainedValue() as String?,
                  Self.part(channel) != nil,
                  let label = unit(item)?.takeUnretainedValue() as String?,
                  let mWh = Self.mWh(value(item, 0), unit: label) else { continue }
            readings[channel] = mWh
        }
        return Self.components(readings)
    }

    static func mWh(_ value: Int64, unit: String) -> Double? {
        guard value >= 0 else { return nil }
        switch unit {
        case "nJ": return Double(value) / 3_600_000_000
        case "uJ", "µJ", "μJ": return Double(value) / 3_600_000
        case "mJ": return Double(value) / 3_600
        case "J": return Double(value) / 3.6
        default: return nil
        }
    }

    // Read one aggregate per component, never add the individual cores, SRAM,
    // GPU time counters or application attribution to their parent total.
    private static func part(_ name: String) -> HardwarePart? {
        switch name {
        case "CPU Energy": return .cpu
        case "GPU Energy": return .gpu
        case "ANE": return .neural
        case "DRAM": return .memory
        case "DISP": return .display
        default:
            if name.hasPrefix("DIE_"), name.hasSuffix("_CPU Energy") { return .cpu }
            if name.hasPrefix("DIE_"), name.hasSuffix("_GPU Energy") { return .gpu }
            for (prefix, part) in [("ANE", HardwarePart.neural), ("DRAM", .memory)] where name.hasPrefix(prefix) {
                let suffix = name.dropFirst(prefix.count)
                if suffix.contains(where: \.isNumber) && suffix.allSatisfy({ $0.isNumber || $0 == "_" }) {
                    return part
                }
            }
            return nil
        }
    }

    static func components(_ entries: [String: Double]) -> [HardwarePart: Double] {
        var totals: [HardwarePart: Double] = [:]
        for (key, reading) in entries {
            guard let part = part(key) else { continue }
            totals[part, default: 0] += reading
        }
        for key in ["CPU Energy", "GPU Energy", "ANE", "DRAM"] {
            if let reading = entries[key], let part = part(key) { totals[part] = reading }
        }
        return totals
    }
}
