import Foundation
import Testing
@testable import DeskPulseKit

struct EnergyChecks {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let unit: UInt64 = 3_600_000_000 // one mWh

    private func task(_ pid: pid_t, _ bundle: String?, _ mWh: UInt64, parent: pid_t = 1) -> ProcessUsage {
        let path = bundle.map { "/Applications/" + $0 + ".app/Contents/MacOS/Tool" }
        return ProcessUsage(pid: pid, parent: parent, name: "Tool", path: path, cpuPercent: nil,
                            physicalBytes: 0, energyDeltaNJ: mWh * unit)
    }

    private func rows(_ ranking: Ranking) throws -> [RankedApp] {
        guard case .measured(let values) = ranking else {
            throw CocoaError(.coderValueNotFound)
        }
        return values
    }

    @Test func mergedAppsAndBatteryIntervals() throws {
        var tasks = [task(2, "Browser", 1), task(3, "Browser.app/Contents/Helper", 2),
                     task(4, nil, 3, parent: 3), task(5, "Notes", 4), task(6, nil, 99)]
        let tracker = EnergyTracker(directory: nil) { tasks }
        func poll(_ second: Double, _ battery: Bool) -> EnergyReport? {
            tracker.update(onBattery: battery, now: start.addingTimeInterval(second), uptime: second)
        }
        let initial = try #require(poll(0, true))
        if case .collecting = initial.all {} else { Issue.record("No lifetime totals on first poll") }
        #expect(poll(5, true) == nil)
        let first = try #require(poll(10, true))
        let rows1 = try rows(first.all)
        #expect(rows1.map(\.name) == ["Browser", "Notes"])
        #expect(rows1.map(\.value) == [6, 4])
        tasks = [task(5, "Notes", 1)]
        _ = try #require(poll(17, false))
        tasks = [task(5, "Notes", 10)]
        let second = try #require(poll(77, false))
        let total = try rows(second.all)
        let battery = try rows(second.battery)
        #expect(total.map(\.value) == [15, 6])
        #expect(battery.map(\.value) == [6, 5])
        #expect(second.seconds == 77 && second.batterySeconds == 17)
        #expect(Metric.battery.format(0.004) == "<0.01 mWh")
        #expect(Metric.battery.format(1250) == "1.25 Wh")
    }

    @Test func rollingWindowAndRestart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tasks = [task(3, "A", 2)]
        let tracker = EnergyTracker(directory: directory) { tasks }
        _ = tracker.update(onBattery: true, now: start, uptime: 0)
        let first = try #require(tracker.update(onBattery: true, now: start.addingTimeInterval(10), uptime: 10))
        #expect(!first.saveFailed)
        let next = EnergyTracker(directory: directory) { tasks }
        let day = start.addingTimeInterval(86400)
        let partial = try #require(next.update(onBattery: false, now: day.addingTimeInterval(5), uptime: 1))
        #expect(partial.seconds == 5)
        let rows1 = try rows(partial.battery)
        #expect(rows1.first?.value == 1)
        let later = try #require(next.update(onBattery: false, now: day.addingTimeInterval(65), uptime: 61))
        #expect(later.seconds == 60 && later.batterySeconds == 0)
        let empty = try rows(later.battery)
        #expect(empty.isEmpty)
        let last = try rows(later.all)
        #expect(last.first?.value == 2)
    }

    @Test func gapsAndRankingAfterAccumulation() throws {
        var tasks = (2...7).map { task($0, "App\($0)", $0 == 7 ? 2 : 3) }
        let tracker = EnergyTracker(directory: nil) { tasks }
        _ = tracker.update(onBattery: true, now: start, uptime: 0)
        _ = tracker.update(onBattery: true, now: start.addingTimeInterval(10), uptime: 10)
        let wake = try #require(tracker.update(onBattery: true, now: start.addingTimeInterval(80), uptime: 11))
        #expect(wake.seconds == 10)
        tasks = [task(7, "App7", 2)]
        let result = try #require(tracker.update(onBattery: true, now: start.addingTimeInterval(140), uptime: 71))
        let winners = try rows(result.all)
        #expect(winners.count == 5)
        #expect(winners.first?.name == "App7" && winners.first?.value == 4)
    }
}
