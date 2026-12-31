import SwiftUI

extension Metric {
    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "cube"
        case .memory: return "memorychip"
        case .battery: return "bolt.fill"
        }
    }

    var tint: Color {
        switch self {
        case .cpu: return .blue
        case .gpu: return .purple
        case .memory: return .orange
        case .battery: return .green
        }
    }

    var note: String {
        switch self {
        case .cpu: return "按整机 100% 计算 · 仅含可读取进程"
        case .gpu: return "每秒累计 GPU 用时 · 并行任务可重叠"
        case .memory: return "按物理内存占用 · 仅含可读取进程"
        case .battery: return "应用 CPU 能耗"
        }
    }
}

struct RankingCard: View {
    static let size = CGSize(width: 262, height: 235)
    static func size(for metric: Metric?) -> CGSize {
        metric == .battery ? CGSize(width: 304, height: 332) : size
    }

    @ObservedObject var dashboard: Dashboard
    @AppStorage("EnergyHardwareTab") private var hardwareTab = true
    @AppStorage("EnergyBatteryOnly") private var batteryOnly = false
    @Environment(\.colorScheme) private var scheme
    @AppStorage("Multicolor") private var multicolor = true
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 36
        return cache
    }()

    var body: some View {
        let metric = dashboard.selected ?? .cpu
        let color = multicolor ? metric.tint : Color.primary
        let energy = dashboard.snapshot.energy
        let totals = batteryOnly ? energy.batteryHardware : energy.hardware
        let isHardware = metric == .battery && hardwareTab
        let size = Self.size(for: metric)
        let ranking = metric == .battery
            ? (batteryOnly ? energy.battery : energy.all)
            : (dashboard.snapshot.rankings[metric] ?? .collecting)
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: metric.symbol).foregroundStyle(color)
                if metric == .battery {
                    Text("近 24 小时累计").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    HStack(spacing: 1) {
                        scope("全部", onlyBattery: false, color: color)
                        scope("仅电池", onlyBattery: true, color: color)
                    }
                    .padding(2)
                    .background(.primary.opacity(0.07), in: Capsule())
                } else {
                    Text(metric.rawValue + (metric == .gpu ? " 用时排行" : " 占用排行"))
                    Spacer()
                }
            }
            .font(.system(size: 14, weight: .semibold))
            if metric == .battery {
                HStack(spacing: 0) {
                    tab("应用耗电", hardware: false, color: color)
                    tab("硬件耗电", hardware: true, color: color)
                }
            } else {
                Divider()
            }
            Group {
                if isHardware {
                    if totals.seconds > 0 {
                        HardwareBreakdown(totals: totals, multicolor: multicolor)
                    } else {
                        Text(batteryOnly && energy.hardware.seconds > 0 ? "暂无电池供电记录" : "正在记录首批硬件能耗…")
                    }
                } else {
                    appRows(ranking, metric: metric, color: color, energy: energy)
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .frame(maxWidth: .infinity)
            .frame(height: metric == .battery ? 209 : 145)
            Text(metric == .battery ? energyNote(energy, hardware: isHardware ? totals : nil) : metric.note)
                .lineLimit(1).minimumScaleFactor(0.85)
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.72))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .frame(width: size.width, height: size.height)
        // A clear panel can sit on top of either a white window or a dark wallpaper.
        .background {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .fill(scheme == .dark ? Color.black.opacity(0.65) : Color.white.opacity(0.42))
        }
        .modifier(LiquidSurface(radius: 23))
    }

    private func tab(_ name: String, hardware: Bool, color: Color) -> some View {
        let selected = hardwareTab == hardware
        return Button { hardwareTab = hardware } label: {
            VStack(spacing: 6) {
                Text(name).font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                Capsule().fill(selected ? color : .primary.opacity(0.1)).frame(height: 2)
            }
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func appRows(_ ranking: Ranking, metric: Metric, color: Color, energy: EnergyReport) -> some View {
        switch ranking {
        case .collecting:
            Text(metric == .battery ? "正在记录首批应用能耗…" : "正在采样…")
        case .unavailable:
            Text("系统未提供可读取的数据")
        case .measured(let rows) where rows.isEmpty:
            if metric == .battery {
                Text(batteryOnly && energy.batterySeconds == 0
                     ? "暂无电池供电记录" : "暂无可归属到应用的能耗")
            } else {
                Text("当前没有活跃进程")
            }
        case .measured(let rows):
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, app in
                    HStack(spacing: 7) {
                        Text("\(index + 1)").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary).frame(width: 9)
                        icon(app).resizable().scaledToFit().frame(width: 21, height: 21)
                            .grayscale(multicolor ? 0 : 1)
                        Text(displayName(app))
                            .lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        Text(metric.format(app.value))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit().fixedSize()
                            .foregroundStyle(color.metricText(in: scheme))
                    }
                    .frame(height: metric == .battery ? 40 : 29)
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func scope(_ title: String, onlyBattery: Bool, color: Color) -> some View {
        let selected = batteryOnly == onlyBattery
        return Button { batteryOnly = onlyBattery } label: {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 8).frame(height: 20)
                .background(selected ? color.opacity(0.22) : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(onlyBattery ? "只统计电池供电时的能耗" : "包括电池和接入电源时的能耗")
    }

    private func energyNote(_ report: EnergyReport, hardware: HardwareTotals?) -> String {
        if report.saveFailed { return "本地保存失败，仅显示当前可用的数据" }
        let title = hardware == nil ? "应用 CPU 能耗" : "硬件估算"
        let seconds = hardware?.seconds ?? (batteryOnly ? report.batterySeconds : report.seconds)
        guard seconds > 0 else { return title }
        let partial = hardware?.coverage.values.contains { $0 < seconds } == true
        return title + " · 已记录 " + HardwareTotals.duration(seconds) + (partial ? " · 部分缺测" : "")
    }

    private func displayName(_ app: RankedApp) -> String {
        guard let path = app.bundle else { return app.name }
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private func icon(_ app: RankedApp) -> Image {
        guard let path = app.bundle else {
            return Image(systemName: app.name == "WindowServer" ? "macwindow" : "gearshape")
        }
        if let cached = Self.icons.object(forKey: path as NSString) {
            return Image(nsImage: cached)
        }
        let image = NSWorkspace.shared.icon(forFile: path)
        Self.icons.setObject(image, forKey: path as NSString)
        return Image(nsImage: image)
    }
}
