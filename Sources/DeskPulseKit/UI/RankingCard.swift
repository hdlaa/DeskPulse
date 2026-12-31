import SwiftUI

extension Metric {
    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "cube"
        case .memory: return "memorychip"
        }
    }

    var tint: Color {
        switch self {
        case .cpu: return .blue
        case .gpu: return .purple
        case .memory: return .orange
        }
    }

    var note: String {
        switch self {
        case .cpu: return "按整机 100% 计算 · 仅含可读取进程"
        case .gpu: return "每秒累计 GPU 用时 · 并行任务可重叠"
        case .memory: return "按物理内存占用 · 仅含可读取进程"
        }
    }
}

struct RankingCard: View {
    static let size = CGSize(width: 262, height: 235)
    @ObservedObject var dashboard: Dashboard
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
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: metric.symbol).foregroundStyle(color)
                Text(metric.rawValue + (metric == .gpu ? " 用时排行" : " 占用排行"))
                Spacer()
            }
            .font(.system(size: 14, weight: .semibold))
            Divider()
            Group {
                switch dashboard.snapshot.rankings[metric] ?? .collecting {
                case .collecting:
                    Text("正在采样…")
                case .unavailable:
                    Text("系统未提供可读取的数据")
                case .measured(let rows) where rows.isEmpty:
                    Text("当前没有活跃进程")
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
                            .frame(height: 29)
                            .accessibilityElement(children: .combine)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 145, maxHeight: 145)
            Text(metric.note)
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.72))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .frame(width: Self.size.width, height: Self.size.height)
        .modifier(LiquidSurface(radius: 23))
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
