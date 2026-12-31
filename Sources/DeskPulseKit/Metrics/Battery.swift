import Foundation
import IOKit.ps

struct BatterySample {
    let percentage: Int?
    let onExternalPower: Bool
    let isCharging: Bool
    let isCharged: Bool

    var statusText: String {
        guard onExternalPower else { return "电池供电" }
        if isCharging { return "充电中" }
        if isCharged { return "已充满" }
        return "已接电源，未充电"
    }

    var symbol: String {
        if isCharging { return "battery.100percent.bolt" }
        if onExternalPower { return "powerplug.fill" }
        let level = Int((Double(percentage ?? 0) / 25).rounded()) * 25
        return "battery.\(level)percent"
    }
}

final class BatteryReader {
    func sample() -> BatterySample? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  data[kIOPSIsPresentKey] as? Bool != false,
                  let state = data[kIOPSPowerSourceStateKey] as? String,
                  state == kIOPSACPowerValue || state == kIOPSBatteryPowerValue
            else { continue }

            var percent: Int?
            if let current = data[kIOPSCurrentCapacityKey] as? Int, current >= 0,
               let maximum = data[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                percent = Int((100 * Double(min(current, maximum)) / Double(maximum)).rounded())
            }
            let external = state == kIOPSACPowerValue
            let charging = external && data[kIOPSIsChargingKey] as? Bool == true
            // macOS can report "charged" below 100%, or pause charging while plugged in.
            let charged = data[kIOPSIsChargedKey] as? Bool ?? (percent == 100)
            return BatterySample(percentage: percent, onExternalPower: external,
                                 isCharging: charging, isCharged: external && !charging && charged)
        }
        return nil
    }
}
