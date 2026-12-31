import CoreGraphics
import Foundation
import Testing
@testable import DeskPulseKit

struct Checks {
    @Test func batteryStatesAndIcons() {
        let levels = [(0, 0), (12, 0), (13, 25), (37, 25), (38, 50),
                      (62, 50), (63, 75), (87, 75), (88, 100), (100, 100)]
        for (percent, icon) in levels {
            let sample = BatterySample(percentage: percent, onExternalPower: false,
                                       isCharging: false, isCharged: false)
            #expect(sample.statusText == "电池供电")
            #expect(sample.symbol == "battery.\(icon)percent", "Battery at \(percent)%")
        }
        let states = [(43, true, false, "充电中", "battery.100percent.bolt"),
                      (98, false, true, "已充满", "powerplug.fill"),
                      (80, false, false, "已接电源，未充电", "powerplug.fill")]
        for (percent, charging, charged, text, icon) in states {
            let sample = BatterySample(percentage: percent, onExternalPower: true,
                                       isCharging: charging, isCharged: charged)
            #expect(sample.statusText == text)
            #expect(sample.symbol == icon)
        }
    }

    @Test func speedFormatting() {
        let cases: [(Double?, String, String)] = [
            (nil, "—", ""), (-1, "—", ""), (.nan, "—", ""), (.infinity, "—", ""),
            (0, "0", "B/s"), (999.4, "999", "B/s"), (999.5, "1.00", "KB/s"),
            (1_234, "1.23", "KB/s"), (12_340, "12.3", "KB/s"), (123_456, "123", "KB/s"),
            (999_500, "1.00", "MB/s"), (2e9, "2.00", "GB/s"), (3e12, "3.00", "TB/s")
        ]
        for (input, value, unit) in cases {
            let text = SpeedText(input)
            #expect(text.value == value)
            #expect(text.unit == unit)
        }
    }

    @Test func networkCounterDeltas() {
        let old: NetworkReader.Counters = ["en0": (1, 5_000_000_000, 100), "en1": (2, 80, 50)]
        let new: NetworkReader.Counters = ["en0": (1, 5_000_000_400, 150), "en1": (2, 180, 60)]
        let rate = NetworkReader.rate(from: old, to: new, seconds: 2)
        #expect(rate?.downBytesPerSecond == 250)
        #expect(rate?.upBytesPerSecond == 30)

        // Reset one direction, replace another interface and add a new one.
        let reset: NetworkReader.Counters = ["en0": (1, 9, 125), "en1": (8, 900, 900), "en2": (9, 900, 900)]
        let result = NetworkReader.rate(from: old, to: reset, seconds: 0.5)
        #expect(result?.downBytesPerSecond == 0)
        #expect(result?.upBytesPerSecond == 50)
        for interval in [-1.0, 0, 15.01, 3600] {
            let sample = NetworkReader.rate(from: old, to: new, seconds: interval)
            #expect(sample == nil, "Invalid sampling interval \(interval)")
        }
    }

    @Test func rollingHistoryAndReset() {
        var snapshot = Snapshot()
        for i in 1...35 {
            snapshot.append(NetworkSample(downBytesPerSecond: Double(i), upBytesPerSecond: Double(i * 2)))
        }
        let rates = snapshot.rates.map(\.downBytesPerSecond)
        let expected = (6...35).map(Double.init)
        #expect(rates == expected)
        #expect(snapshot.current?.upBytesPerSecond == 70)
        snapshot.append(nil)
        #expect(snapshot.rates.isEmpty)
        #expect(snapshot.current == nil)
    }

    @Test func pillFitsPhysicalEdgesAndAvoidsCamera() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let camera = CGRect(x: 665, y: 950, width: 185, height: 32)
        func settle(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            Placement.restingPill(CGRect(x: x, y: y, width: 178, height: 34),
                                  in: screen, avoiding: camera).origin
        }
        #expect(settle(427, 510) == CGPoint(x: 427, y: 510))
        #expect(settle(1334, 120) == CGPoint(x: 1334, y: 120)) // over a right-hand Dock
        #expect(settle(-80, -20) == .zero)
        #expect(settle(1450, 974) == CGPoint(x: 1334, y: 948))
        #expect(settle(590, 948) == CGPoint(x: 590, y: 916))
        #expect(settle(490, 948) == CGPoint(x: 487, y: 948))
        #expect(settle(849, 948) == CGPoint(x: 850, y: 948))
        let second = CGRect(x: -1440, y: -180, width: 1440, height: 900)
        let crossing = CGRect(x: -45, y: 715, width: 178, height: 34)
        #expect(Placement.restingPill(crossing, in: second, avoiding: nil).origin == CGPoint(x: -178, y: 686))
        #expect(Placement.restingPill(crossing, in: screen, avoiding: camera).origin == CGPoint(x: 0, y: 715))
    }

    @Test func reboundHasExactEndpointsAndSmallOvershoot() {
        func position(_ t: CGFloat) -> CGPoint {
            Placement.reboundOrigin(from: CGPoint(x: -100, y: 80), to: CGPoint(x: 0, y: 80), progress: t)
        }
        #expect(position(0) == CGPoint(x: -100, y: 80))
        #expect(position(0.25).x > -100 && position(0.25).x < 0)
        #expect(position(0.7).x > 0 && position(0.7).x < 4)
        #expect(position(1) == CGPoint(x: 0, y: 80))
        #expect(position(1.5) == position(1))
    }

    @Test func panelsStayOnScreenWithoutOverlapping() {
        let cardSize = CGSize(width: 304, height: 532)
        for area in [CGRect(x: 0, y: 35, width: 1440, height: 840),
                     CGRect(x: 10, y: 10, width: 980, height: 548),
                     CGRect(x: -1280, y: -780, width: 1260, height: 760)] {
            for x in [area.minX - 40, area.midX - 89, area.maxX] {
                for y in [area.minY - 40, area.midY - 17, area.maxY] {
                    let pill = Placement.fit(CGRect(x: x, y: y, width: 178, height: 34), in: area)
                    let card = Placement.card(of: cardSize, nextTo: pill, in: area)
                    #expect(area.contains(pill))
                    #expect(area.contains(card))
                    #expect(card.size == cardSize)
                    #expect(!card.intersects(pill))
                    let list = Placement.rankings(of: CGSize(width: 262, height: 235), beside: card, avoiding: pill, in: area)
                    #expect(area.contains(list))
                    #expect(!list.intersects(card))
                    #expect(!list.intersects(pill))
                }
            }
        }
    }

    @Test func rankingsAggregateChildrenAndLimitResults() {
        let base = "/Applications/Demo.app/Contents/"
        let samples = [
            ProcessUsage(pid: 2, parent: 1, name: "Demo", path: base + "MacOS/Demo",
                         cpuPercent: 75, physicalBytes: 100),
            ProcessUsage(pid: 3, parent: 2, name: "Helper", path: base + "Helper.app/Contents/MacOS/test",
                         cpuPercent: 50, physicalBytes: 70),
            ProcessUsage(pid: 4, parent: 3, name: "tool", path: "/usr/bin/tool",
                         cpuPercent: 25, physicalBytes: 30)
        ]
        let more = (5...11).map { index in
            ProcessUsage(pid: pid_t(index), parent: 1, name: "test\(index)", path: nil,
                         cpuPercent: Double(index), physicalBytes: UInt64(index))
        }
        let gpu: [pid_t: GPUProcessUsage] = [2: .init(name: "Demo", percent: 80),
                                           3: .init(name: "Helper", percent: 35),
                                           99: .init(name: "WindowServer", percent: 25)]
        let list = RankingReader.rank(processes: samples + more, gpu: gpu, cores: 10, first: false)
        guard case .measured(let cpu) = list[.cpu], case .measured(let ram) = list[.memory],
              case .measured(let video) = list[.gpu] else {
            Issue.record("Missing rankings")
            return
        }
        #expect(cpu.count == 5)
        #expect(cpu.first?.value == 15)
        #expect(cpu.first?.name == "Demo")
        #expect(ram.count == 5)
        #expect(ram.first?.value == 200)
        let videoValues = video.map(\.value)
        #expect(videoValues == [1150.0, 250.0])
        #expect(video.last?.name == "WindowServer")
        let initial = RankingReader.rank(processes: samples, gpu: nil, cores: 10, first: true)
        guard case .collecting = initial[.cpu], case .unavailable = initial[.gpu] else {
            Issue.record("Missing or initial counters should not show invented values")
            return
        }
    }
}
