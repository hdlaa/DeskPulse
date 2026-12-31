import Testing
@testable import DeskPulseKit

struct TemperatureChecks {
    @Test func primaryProbesAndPeaks() {
        // M3 exposes offset and peak copies alongside primary readings.
        let values: [String: Double] = [
            "Tp0S": 53, "Tp0U": 75, "Tp0i": 55, "Tp0j": 65, "Te0K": 54,
            "Tg0W": 49, "Tg0X": 55, "Tg0i": 51, "Tg0j": 57,
            "TB0T": 32, "TH0x": 39, "Tm00": 86
        ]
        let probes = TemperatureProbes { values[$0] != nil }
        let readings = probes.sample(read: { values[$0] }, batteryFallback: { 24 })
        #expect(readings.map(\.label) == ["CPU", "GPU", "电池", "SSD"])
        #expect(readings.map(\.celsius) == [55, 51, 32, 39])
    }

    @Test func standaloneAndExtendedProbes() {
        // Standalone keys and the extended CPU bank remain usable on M5 Pro/Max.
        let values: [String: Double] = ["Tp0U": 53, "Tm00": 70, "Tm1M": 62, "Tg0j": 58]
        let probes = TemperatureProbes { values[$0] != nil }
        let readings = probes.sample(read: { values[$0] }, batteryFallback: { nil })
        #expect(readings.map(\.label) == ["CPU", "GPU"])
        #expect(readings.map(\.celsius) == [70, 58])
    }

    @Test func readingsDisappearAndRecoverIndependently() {
        let probes = TemperatureProbes { ["Te04", "Tp00", "Tg0C", "TH0x"].contains($0) }
        var values: [String: Double] = ["Te04": 44, "Tp00": .nan, "Tg0C": 0, "TH0x": 126]
        func sample() -> [TemperatureReading] {
            probes.sample(read: { values[$0] }, batteryFallback: { nil })
        }
        #expect(sample().map(\.label) == ["CPU"])
        values = ["Te04": .infinity, "Tp00": -1, "Tg0C": 58]
        #expect(sample().map(\.label) == ["GPU"])
        values = [:]
        #expect(sample().isEmpty)
        values = ["Tp00": 53, "Tg0C": 52]
        #expect(sample().map(\.celsius) == [53, 52])
    }

    @Test func batteryWithoutSMC() {
        let probes = TemperatureProbes { _ in false }
        let readings = probes.sample(read: { _ in Issue.record("Unexpected SMC read"); return nil },
                                     batteryFallback: { 31 })
        #expect(readings.map(\.label) == ["电池"])
        #expect(readings.first?.celsius == 31)
    }
}
