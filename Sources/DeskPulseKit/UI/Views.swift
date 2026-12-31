import SwiftUI

extension Color {
    /// Keep small values legible on the glass while preserving the hue of their bar.
    func metricText(in scheme: ColorScheme) -> Color {
        mix(with: .primary, by: scheme == .light ? 0.34 : 0.45)
    }
}

/// Keep the glass independent of the labels. Only the material is translucent.
private struct GlassBackdrop: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .clear
        glass.cornerRadius = radius
        return glass
    }
    func updateNSView(_ view: NSGlassEffectView, context: Context) {}
}

struct LiquidSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    GlassBackdrop(radius: radius)
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(0.25), .white.opacity(0.08), .white.opacity(0.17)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [
                    .white.opacity(0.88), .white.opacity(0.17), .white.opacity(0.10),
                    .white.opacity(0.58)
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                .allowsHitTesting(false)
            }
            .environment(\.appearsActive, true)
    }
}

private enum Direction {
    case down, up
    var title: String { self == .down ? "下载" : "上传" }
    var icon: String { self == .down ? "arrow.down" : "arrow.up" }
    var rate: KeyPath<NetworkSample, Double> {
        self == .down ? \.downBytesPerSecond : \.upBytesPerSecond
    }

    func tint(_ scheme: ColorScheme, multicolor: Bool) -> Color {
        guard multicolor else { return .primary }
        switch (self, scheme) {
        case (.down, .light): return Color(red: 0.01, green: 0.51, blue: 0.38)
        case (.down, _): return Color(red: 0.29, green: 0.91, blue: 0.72)
        case (.up, .light): return Color(red: 0.08, green: 0.39, blue: 0.89)
        case (.up, _): return Color(red: 0.40, green: 0.73, blue: 1)
        }
    }
}

struct SpeedPill: View {
    static let size = CGSize(width: 178, height: 34)
    @ObservedObject var dashboard: Dashboard
    @Environment(\.colorScheme) private var scheme
    @AppStorage("Multicolor") private var multicolor = true

    var body: some View {
        HStack(spacing: 0) {
            speed(.down)
            Divider().frame(height: 14)
            speed(.up)
        }
        .padding(.horizontal, 4)
        .frame(width: Self.size.width, height: Self.size.height)
        .modifier(LiquidSurface(radius: Self.size.height / 2))
        .accessibilityHint("悬停查看详情，单击固定，拖动可移动")
    }

    private func speed(_ direction: Direction) -> some View {
        let text = SpeedText(dashboard.snapshot.current?[keyPath: direction.rate])
        let color = direction.tint(scheme, multicolor: multicolor)
        return HStack(spacing: 4) {
            Image(systemName: direction.icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 17, height: 17)
                .background(color.opacity(0.13), in: Circle())
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(text.value).font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(text.unit).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.78))
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(width: 55, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(direction.title) \(text.value) \(text.unit)")
    }
}

struct DetailCard: View {
    static let size = CGSize(width: 304, height: 532)
    @ObservedObject var dashboard: Dashboard
    let usage: AIUsage
    @AppStorage("Multicolor") private var multicolor = true
    let togglePin: () -> Void
    let more: () -> Void
    var rowFrame: (Metric, CGRect) -> Void = { _, _ in }

    var body: some View {
        let data = dashboard.snapshot
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "macbook")
                    .font(.system(size: 17, weight: .medium))
                Text(dashboard.chip)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                RoundButton(icon: dashboard.pinned ? "pin.fill" : "pin",
                            title: dashboard.pinned ? "取消固定" : "固定详情",
                            selected: dashboard.pinned, action: togglePin)
                RoundButton(icon: "ellipsis", title: "更多操作", action: more)
            }
            .frame(height: 26)

            HStack(spacing: 12) {
                Throughput(direction: .down, rates: data.rates)
                Divider().frame(height: 68)
                Throughput(direction: .up, rates: data.rates)
            }
            .padding(.horizontal, 12)
            .frame(height: 94)
            .background(.white.opacity(0.21), in: RoundedRectangle(cornerRadius: 17))
            .overlay {
                RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.42), lineWidth: 0.75)
            }
            .padding(.top, 14)
            .help("最近 30 秒的上下行速度，图表分别自动缩放")

            VStack(spacing: 0) {
                resource(.cpu, percent: data.usage?.cpuPercent)
                resource(.gpu, percent: data.usage?.gpuPercent)
                resource(.memory, percent: data.usage?.memoryPercent, subtitle: data.memoryText)
                GaugeRow(title: "电池", icon: data.battery?.symbol ?? "battery.0percent",
                         percent: data.battery?.percentage.map(Double.init),
                         color: multicolor ? .green : .primary,
                         subtitle: data.battery?.statusText ?? "无电池信息")
                    .padding(.vertical, 6)
            }
            .padding(.horizontal, 3)
            .padding(.top, 10)

            Divider().padding(.top, 8).padding(.bottom, 14)
            TemperatureStrip(readings: data.temperatures)
            Divider().padding(.top, 12).padding(.bottom, 9)
            AIUsageStrip(usage: usage, grok: usage.grok, desktop: usage.desktop)
        }
        .padding(.horizontal, 18)
        .frame(width: Self.size.width, height: Self.size.height)
        .coordinateSpace(name: "details")
        .modifier(LiquidSurface(radius: 28))
    }

    private func resource(_ metric: Metric, percent: Double?, subtitle: String? = nil) -> some View {
        let color = multicolor ? metric.tint : Color.primary
        return GaugeRow(title: metric.rawValue, icon: metric.symbol, percent: percent,
                        color: color, subtitle: subtitle)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 11)
                    .fill(color.opacity(dashboard.selected == metric ? 0.16 : 0))
                    .padding(.horizontal, -8)
            }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named("details"))
            } action: { rect in
                rowFrame(metric, rect)
            }
    }
}

private struct RoundButton: View {
    let icon: String
    let title: String
    var selected = false
    let action: () -> Void
    @State private var hover = false
    @AppStorage("Multicolor") private var multicolor = true

    var body: some View {
        let selectedTint = multicolor ? Color.accentColor : Color.primary
        let selectedIcon = multicolor ? Color.white : Color(nsColor: .windowBackgroundColor)
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? selectedIcon : Color.primary)
                .frame(width: 26, height: 26)
                .background(selected ? selectedTint : Color.white.opacity(hover ? 0.26 : 0.13),
                            in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct Throughput: View {
    let direction: Direction
    let rates: [NetworkSample]
    @Environment(\.colorScheme) private var scheme
    @AppStorage("Multicolor") private var multicolor = true

    var body: some View {
        let color = direction.tint(scheme, multicolor: multicolor)
        let text = SpeedText(rates.last?[keyPath: direction.rate])
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Image(systemName: direction.icon).fontWeight(.bold)
                Text(direction.title)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(text.value).font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(text.unit).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.78))
            }
            .lineLimit(1)
            Sparkline(values: rates.map { $0[keyPath: direction.rate] }, color: color)
                .frame(height: 24)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let peak = max(values.max() ?? 0, 1024)
            let step = (size.width - 5) / CGFloat(Snapshot.historyLength - 1)
            let points = values.enumerated().map { i, value in
                CGPoint(x: size.width - 2.5 - step * CGFloat(values.count - 1 - i),
                        y: 2.5 + (size.height - 5) * (1 - value / peak))
            }
            guard let first = points.first, let last = points.last else { return }
            var line = Path()
            line.move(to: first)
            for (from, to) in zip(points, points.dropFirst()) {
                let mid = (from.x + to.x) / 2
                line.addCurve(to: to, control1: CGPoint(x: mid, y: from.y),
                              control2: CGPoint(x: mid, y: to.y))
            }
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: first.x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.3), color.opacity(0)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)),
                         with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

private struct GaugeRow: View {
    let title: String
    let icon: String
    let percent: Double?
    let color: Color
    var subtitle: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 24)
                .foregroundStyle(color)
            VStack(spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.primary.opacity(0.78))
                    }
                    Spacer()
                    Text(percent.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(percent == nil ? Color.secondary : color.metricText(in: scheme))
                }
                .monospacedDigit()
                GeometryReader { proxy in
                    Capsule().fill(.primary.opacity(0.13))
                        .overlay(alignment: .leading) {
                            Capsule().fill(color)
                                .frame(width: proxy.size.width * (percent ?? 0) / 100)
                        }
                }
                .frame(height: 5)
            }
        }
        .frame(height: 27)
        .accessibilityElement(children: .combine)
    }
}

private struct TemperatureStrip: View {
    let readings: [TemperatureReading]?

    var body: some View {
        HStack(spacing: 0) {
            if let readings, !readings.isEmpty {
                ForEach(readings, id: \.label) { reading in
                    VStack(spacing: 3) {
                        Text(reading.label)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.78))
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(Int(reading.celsius.rounded()))")
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Text("°C").font(.system(size: 12, weight: .medium)).foregroundStyle(.primary.opacity(0.78))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .help("\(reading.label)  \(String(format: "%.1f", reading.celsius)) °C" +
                          (["CPU", "GPU"].contains(reading.label) ? "（当前最高探头读数）" : ""))
                }
            } else {
                Label(readings == nil ? "正在读取温度…" : "温度传感器不可用", systemImage: "thermometer.medium")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(height: 39)
    }
}
