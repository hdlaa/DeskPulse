import SwiftUI

extension HardwarePart {
    var title: String {
        switch self {
        case .system: return "整机"
        case .backlight: return "屏幕背光"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "内存"
        case .neural: return "神经网络引擎"
        case .display: return "显示控制器"
        case .other: return "其他估算"
        }
    }

    var color: Color {
        switch self {
        case .system: return .green
        case .backlight: return .orange
        case .cpu: return .blue
        case .gpu: return .purple
        case .memory: return .teal
        case .neural: return .pink
        case .display: return .indigo
        case .other: return .secondary
        }
    }
}

extension HardwareTotals {
    static func duration(_ seconds: TimeInterval) -> String {
        let time = max(0, Int(seconds.rounded()))
        if time < 60 { return "\(time) 秒" }
        if time < 3600 { return "\(time / 60) 分钟" }
        let minutes = time / 60 % 60
        return "\(time / 3600) 小时" + (minutes > 0 ? " \(minutes) 分钟" : "")
    }
}

struct HardwareBreakdown: View {
    let totals: HardwareTotals
    let multicolor: Bool

    var body: some View {
        let rows = totals.breakdown
        let peak = max(totals.mWh[.system] ?? 0, rows.first?.mWh ?? 0)
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                summary("整机耗电", value: totals.mWh[.system].map(Metric.battery.format))
                    .help(coverage(.system))
                Divider().frame(height: 30)
                summary("亮屏时长", value: totals.screenSeconds.map(HardwareTotals.duration))
                    .help("至少一块显示器亮起的时长，多屏同时亮起只计算一次")
            }
            .frame(height: 40)
            Divider()
            if rows.isEmpty {
                Text("暂无可用的硬件分项").foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(rows, id: \.part) { row in
                        HStack(spacing: 8) {
                            Text(row.part.title)
                                .frame(width: 75, alignment: .leading)
                            GeometryReader { proxy in
                                let fraction = peak > 0 ? min(row.mWh / peak, 1) : 0
                                Capsule().fill(.primary.opacity(0.10))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(multicolor ? row.part.color : .primary)
                                            .frame(width: proxy.size.width * fraction)
                                    }
                            }
                            .frame(height: 6)
                            Text(Metric.battery.format(row.mWh))
                                .monospacedDigit().fontWeight(.medium)
                                .frame(width: 83, alignment: .trailing)
                        }
                        .font(.system(size: 12))
                        .frame(height: 21)
                        .accessibilityElement(children: .combine)
                        .help(coverage(row.part))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private func summary(_ title: String, value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value ?? "—").font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func coverage(_ part: HardwarePart) -> String {
        if part == .other { return "整机读数减去可测分项，包含未拆分的用电和采样误差" }
        guard let seconds = totals.coverage[part] else { return "当前系统未提供此读数" }
        let description = part == .backlight ? "内建屏幕背光" : part.title
        return description + " · 已记录 " + HardwareTotals.duration(seconds)
    }
}
