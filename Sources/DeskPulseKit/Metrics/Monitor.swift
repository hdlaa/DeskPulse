import Combine
import Foundation

struct SpeedText {
    let value: String
    let unit: String

    init(_ bytesPerSecond: Double?) {
        guard var speed = bytesPerSecond, speed.isFinite, speed >= 0 else {
            value = "—"
            unit = ""
            return
        }
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var index = 0
        while speed >= 999.5 && index < units.count - 1 {
            speed /= 1_000
            index += 1
        }
        let decimals = index == 0 || speed >= 99.95 ? 0 : (speed < 9.995 ? 2 : 1)
        value = String(format: "%.*f", decimals, speed)
        unit = units[index]
    }
}

struct Snapshot {
    static let historyLength = 30
    var rates: [NetworkSample] = []
    var usage: UtilizationSample?
    var battery: BatterySample?
    var rankings: [Metric: Ranking] = [:]
    var energy = EnergyReport()
    var temperatures: [TemperatureReading]?
    var current: NetworkSample? { rates.last }

    var memoryText: String? {
        guard let usage, let used = usage.memoryUsed else { return nil }
        let gib = 1_073_741_824.0
        return String(format: "%.1f / %.0f GB", Double(used) / gib, Double(usage.memoryTotal) / gib)
    }

    mutating func append(_ value: NetworkSample?) {
        guard let value else {
            rates.removeAll(keepingCapacity: true)
            return
        }
        rates.append(value)
        if rates.count > Self.historyLength { rates.removeFirst() }
    }
}

final class Dashboard: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var pinned = false
    @Published var selected: Metric?
    let chip: String = {
        var value = [CChar](repeating: 0, count: 128)
        var count = value.count
        guard sysctlbyname("machdep.cpu.brand_string", &value, &count, nil, 0) == 0 else {
            return "系统概览"
        }
        return String(cString: value)
    }()
}

/// All sensors and their previous samples live on the same serial queue.
final class Monitor {
    private let queue = DispatchQueue(label: "local.deskpulse.metrics", qos: .utility)
    private let network = NetworkReader()
    private let utilization = UtilizationReader()
    private let battery = BatteryReader()
    private var rankingReader: RankingReader?
    private let energy: EnergyTracker
    private let thermometer: TemperatureReader
    private var snapshot = Snapshot()
    private var showDetails = false
    private var lastTemperature = -Double.infinity
    private var clock: DispatchSourceTimer?
    private let dashboard: Dashboard

    init(_ dashboard: Dashboard, energyDirectory: URL?) {
        self.dashboard = dashboard
        let smc = SMCReader()
        thermometer = TemperatureReader(smc: smc)
        energy = EnergyTracker(directory: energyDirectory, hardware: HardwareReader(smc: smc))
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(50))
        timer.resume()
        clock = timer
    }

    func setDetails(_ visible: Bool) {
        queue.async { [self] in
            showDetails = visible
            if visible {
                rankingReader = RankingReader()
                snapshot.rankings = rankingReader?.sample() ?? [:]
                refreshTemperatures()
            } else {
                snapshot.temperatures = nil
                rankingReader = nil
                snapshot.rankings = [:]
            }
            publish()
        }
    }

    private func tick() {
        snapshot.append(network.sample())
        snapshot.usage = utilization.sample()
        snapshot.battery = battery.sample()
        if let report = energy.update(onBattery: snapshot.battery.map { !$0.onExternalPower }) {
            snapshot.energy = report
        }
        if let rankingReader { snapshot.rankings = rankingReader.sample() }
        if showDetails && ProcessInfo.processInfo.systemUptime - lastTemperature >= 2.8 {
            refreshTemperatures()
        }
        publish()
    }

    private func refreshTemperatures() {
        snapshot.temperatures = thermometer.sample()
        lastTemperature = ProcessInfo.processInfo.systemUptime
    }

    private func publish() {
        DispatchQueue.main.async { [dashboard, snapshot] in dashboard.snapshot = snapshot }
    }

    deinit { clock?.cancel() }
}
