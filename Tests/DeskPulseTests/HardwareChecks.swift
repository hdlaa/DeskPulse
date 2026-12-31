import Foundation
import Testing
@testable import DeskPulseKit

private final class StubHardware: HardwareSampling {
    func tick(uptime: TimeInterval) {}
    func checkpoint(seconds: TimeInterval) -> HardwareInterval {
        HardwareInterval(mWh: [.system: seconds, .cpu: seconds * 0.2, .gpu: seconds * 0.1],
                         screenSeconds: seconds / 2)
    }
}

struct HardwareChecks {
    @Test func convertEnergyUnitsAndIgnoreDuplicates() {
        #expect(ChipEnergy.mWh(3_600, unit: "mJ") == 1)
        #expect(ChipEnergy.mWh(3_600_000, unit: "µJ") == 1)
        #expect(ChipEnergy.mWh(3_600_000_000, unit: "nJ") == 1)
        #expect(ChipEnergy.mWh(-1, unit: "J") == nil)
        #expect(ChipEnergy.mWh(10, unit: "W") == nil)
        let values = ChipEnergy.components([
            "CPU Energy": 5, "DIE_0_CPU Energy": 2, "DIE_1_CPU Energy": 3,
            "PCPU": 4, "GPU": 2, "GPU Energy": 2, "GPU SRAM": 1, "DRAM": 1,
            "ANE0": 0.25, "ANE1": 0.5, "DISP": 0.125, "DCS": 1
        ])
        #expect(values == [.cpu: 5, .gpu: 2, .memory: 1, .neural: 0.75, .display: 0.125])
        #expect(ChipEnergy.components(["DIE_0_CPU Energy": 2, "DIE_1_CPU Energy": 3])[.cpu] == 5)
        #expect(Metric.battery.format(0) == "0 mWh")
    }

    @Test func integratePowerWithoutCarryingMissingData() {
        var meter = PowerWindow()
        meter.observe(.init(time: 10, watts: 9, backlightWatts: 1.8, screenOn: true))
        meter.observe(.init(time: 12, watts: 9, backlightWatts: 0, screenOn: false))
        meter.observe(.init(time: 14, watts: 9, backlightWatts: 0, screenOn: false))
        let first = meter.finish()
        #expect(first.mWh[.system] == 10)
        #expect(first.mWh[.backlight] == 0.5)
        #expect(first.screenSeconds == 2)
        meter.observe(.init(time: 15, watts: nil, backlightWatts: nil, screenOn: false))
        let second = meter.finish()
        #expect(second.mWh.isEmpty && second.screenSeconds == 0)
        meter.observe(.init(time: 75, watts: 9, backlightWatts: 1, screenOn: true))
        let gap = meter.finish()
        #expect(gap.mWh.isEmpty && gap.screenSeconds == nil)
    }

    @Test func onlyDeriveRemainderWithComparableReadings() {
        var totals = HardwareTotals()
        totals.add(.init(mWh: [.system: 10, .cpu: 4, .backlight: 3]), seconds: 5, fraction: 0.5)
        #expect(totals.breakdown.map(\.mWh) == [2, 1.5, 1.5])
        #expect(totals.breakdown.last?.part == .other)
        totals.add(.init(mWh: [.system: 10, .cpu: 3]), seconds: 10, fraction: 1)
        #expect(totals.breakdown.allSatisfy { $0.part != .other })
        var mismatch = HardwareTotals()
        mismatch.add(.init(mWh: [.system: 3, .cpu: 4]), seconds: 10, fraction: 1)
        #expect(mismatch.breakdown.map(\.part) == [.cpu])
    }

    @Test func hardwareWindowSurvivesRestartAndSourceChanges() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let tracker = EnergyTracker(directory: directory, hardware: StubHardware()) { [] }
        _ = tracker.update(onBattery: true, now: start, uptime: 0)
        _ = tracker.update(onBattery: false, now: start.addingTimeInterval(10), uptime: 10)
        let next = try #require(tracker.update(onBattery: false, now: start.addingTimeInterval(70), uptime: 70))
        #expect(next.seconds == 0 && next.hardware.seconds == 70)
        #expect(next.hardware.mWh[.system] == 70 && next.batteryHardware.mWh[.system] == 10)
        #expect(next.hardware.screenSeconds == 35)
        let restored = EnergyTracker(directory: directory, hardware: StubHardware()) { [] }
        let day = try #require(restored.update(onBattery: false, now: start.addingTimeInterval(86405), uptime: 0))
        #expect(day.hardware.seconds == 65 && day.batteryHardware.seconds == 5)
        #expect(day.hardware.screenSeconds == 32.5)
        #expect(day.hardware.mWh[.cpu] == 13)
    }

    @Test func upgradeRetainsAppHistoryWithoutInventingHardwareHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let old: [String: Any] = ["end": start, "seconds": 60.0, "battery": true,
                                  "nanojoules": ["/Applications/Test.app": 3_600_000_000]]
        let data = try PropertyListSerialization.data(fromPropertyList: [old], format: .binary, options: 0)
        try data.write(to: directory.appendingPathComponent("hour-500000.plist"))
        let tracker = EnergyTracker(directory: directory, hardware: StubHardware()) { [] }
        let initial = try #require(tracker.update(onBattery: false, now: start, uptime: 0))
        #expect(initial.seconds == 60 && initial.hardware.seconds == 0)
        let result = try #require(tracker.update(onBattery: false, now: start.addingTimeInterval(10), uptime: 10))
        #expect(result.hardware.seconds == 10 && result.batteryHardware.seconds == 0)
        guard case .measured(let apps) = result.battery else { Issue.record("App history lost"); return }
        #expect(apps.first?.value == 1)
    }
}
