import SwiftUI

@MainActor
final class AIUsage: ObservableObject {
    let grok = GrokWeb()
    let desktop = GrokWindow()
    @Published private(set) var codex: CodexQuota?
    @Published private(set) var checking = false
    private var attempted: Date?
    private var timer: Timer?
    private let enabled: Bool
    private let readCodex: @Sendable () -> CodexQuota?

    init(enabled: Bool = true, readCodex: @escaping @Sendable () -> CodexQuota? = { CodexQuota.read() }) {
        self.enabled = enabled
        self.readCodex = readCodex
    }

    // Query on first reveal, then at most once per five minutes while the card is open.
    func setVisible(_ visible: Bool) {
        timer?.invalidate()
        timer = nil
        guard enabled, visible else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh(force: Bool = false) {
        guard enabled, !checking else { return }
        if !desktop.active && desktop.reading == nil { grok.refresh(force: force) }
        let reset = codex?.windows.contains { ($0.reset ?? .distantFuture) <= Date() } ?? false
        if !force, !reset, let attempted, Date().timeIntervalSince(attempted) < 300 { return }
        attempted = Date()
        checking = true
        // Make even a fast manual refresh perceptible. Start the request immediately.
        let earliestFinish = DispatchTime.now() + (force ? 0.45 : 0)
        DispatchQueue.global(qos: .utility).async { [readCodex] in
            let result = readCodex()
            DispatchQueue.main.asyncAfter(deadline: earliestFinish) { [weak self] in
                self?.codex = result
                self?.checking = false
            }
        }
    }
}

private extension CodexQuota.Window {
    var period: String {
        guard let minutes else { return "额度" }
        if minutes == 10080 { return "周" }
        if minutes % 1440 == 0 { return "\(minutes / 1440) 天" }
        if minutes % 60 == 0 { return "\(minutes / 60) 小时" }
        return "\(minutes) 分钟"
    }

    var summary: String {
        let date = reset.map { $0.formatted(.dateTime.month(.defaultDigits).day().hour().minute()) + " 重置" }
        return [period + "额度", date].compactMap { $0 }.joined(separator: " · ")
    }
}

struct AIUsageStrip: View {
    @ObservedObject var usage: AIUsage
    @ObservedObject var grok: GrokWeb
    @ObservedObject var desktop: GrokWindow
    @AppStorage("Multicolor") private var multicolor = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let chatIcon = NSWorkspace.shared.icon(forFile: "/Applications/ChatGPT.app")
    private static let grokIcon = NSWorkspace.shared.icon(forFile: "/Applications/Grok Build.app")

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("AI 剩余额度").font(.system(size: 12, weight: .semibold))
                Spacer()
                if usage.checking || grok.loading {
                    refreshProgress
                        .accessibilityElement(children: .ignore)
                        .help("正在刷新 AI 额度…")
                        .accessibilityLabel("正在刷新 AI 额度")
                } else {
                    Button { usage.refresh(force: true) } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium))
                            .frame(width: 24, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("刷新 AI 额度")
                    .accessibilityLabel("刷新 AI 额度")
                }
            }
            .frame(height: 20)
            let windows = usage.codex?.windows ?? []
            HStack(spacing: 8) {
                appIcon(Self.chatIcon)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ChatGPT · Codex").font(.system(size: 12.5, weight: .medium))
                    if let first = windows.first {
                        detail(windows.count == 1 ? first.summary : "按各自周期重置")
                    } else {
                        detail(usage.checking ? "正在查询…" : "请检查 ChatGPT 登录状态")
                    }
                }
                Spacer(minLength: 0)
                if windows.isEmpty { Text("—").foregroundStyle(.secondary) }
                VStack(alignment: .trailing, spacing: 1) {
                    ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                        HStack(spacing: 4) {
                            if windows.count > 1 { detail(window.period) }
                            remaining(window.remainingPercent, color: .teal, compact: windows.count > 1)
                        }
                        .help(window.summary)
                    }
                }
            }
            .frame(height: 32)
            .help("当前 ChatGPT 账号的 Codex 可用额度")
            if desktop.reading != nil || desktop.active || (!grok.linked && grok.value == nil) {
                teamRow
            } else {
                webRow
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 118)
    }

    @ViewBuilder private var refreshProgress: some View {
        if reduceMotion {
            Text("刷新中…").font(.system(size: 11))
        } else {
            // Limit redraws to the small, visible spinner and stop with the request.
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                let cycle = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8)
                ZStack {
                    Circle().stroke(.primary.opacity(0.16), lineWidth: 1.8)
                    Circle().trim(from: 0, to: 0.72)
                        .stroke(multicolor ? Color.teal.metricText(in: scheme) : .primary,
                                style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .rotationEffect(.degrees(cycle * 450))
                }
                .frame(width: 13, height: 13)
            }
            .frame(width: 24, height: 20)
        }
    }

    private var teamRow: some View {
        Button { desktop.choose() } label: {
            VStack(spacing: 3) {
                HStack(spacing: 8) {
                    appIcon(Self.grokIcon)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Grok Build").font(.system(size: 12.5, weight: .medium))
                        detail(desktop.reading?.quota.resetText ?? "Plan & Usage")
                    }
                    Spacer(minLength: 0)
                    if let value = desktop.reading?.quota {
                        Grid(alignment: .trailing, horizontalSpacing: 5, verticalSpacing: 2) {
                            GridRow {
                                detail("SpaceX Models")
                                remaining(value.spaceXRemaining, color: .indigo, compact: true)
                            }
                            GridRow {
                                detail("Other Models")
                                remaining(value.otherRemaining, color: .indigo, compact: true)
                            }
                        }
                    }
                }
                HStack(spacing: 4) {
                    Image(systemName: desktop.current ? "checkmark.circle.fill" : "macwindow")
                        .foregroundStyle(multicolor && desktop.current ? Color.green.metricText(in: scheme) : Color.secondary)
                    if let reading = desktop.reading, !desktop.current {
                        detail((reading.fromImage ? "截图 " : "上次 ") + reading.shortTime + " ·")
                    }
                    detail(desktop.status)
                    Spacer()
                }
                .font(.system(size: 10))
                .padding(.leading, 33)
            }
            .frame(height: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("选择 Grok Build 的 Plan & Usage 窗口。两项均为剩余额度。")
    }

    private var webRow: some View {
        Button { grok.connect() } label: {
                HStack(spacing: 8) {
                    appIcon(Self.grokIcon)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Grok").font(.system(size: 12.5, weight: .medium))
                        if let quota = grok.value {
                            detail(quota.resetText ?? "共享周额度")
                        } else {
                            detail(grok.loading ? "正在查询…" : "官方用量页")
                        }
                    }
                    Spacer(minLength: 0)
                    if let quota = grok.value {
                        remaining(quota.remainingPercent, color: .indigo)
                    } else {
                        HStack(spacing: 3) {
                            Text(grok.loading ? "查看" : grok.message)
                            Image(systemName: "arrow.up.right").font(.system(size: 10))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(multicolor ? Color.blue.metricText(in: scheme) : Color.primary)
                    }
                }
                .frame(height: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开 Grok 官方用量页")
    }

    private func appIcon(_ icon: NSImage) -> some View {
        Image(nsImage: icon).resizable().scaledToFit().frame(width: 25, height: 25)
            .grayscale(multicolor ? 0 : 1).accessibilityHidden(true)
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.88)
            .foregroundStyle(.primary.opacity(0.72))
    }

    private func remaining(_ value: Double, color: Color, compact: Bool = false) -> some View {
        let text = value > 0 && value < 0.1 ? "<0.1%" : value.formatted(.number.precision(.fractionLength(0...1))) + "%"
        return Text(text)
            .font(.system(size: compact ? 12 : 15, weight: .semibold, design: .rounded))
            .monospacedDigit().fixedSize()
            .foregroundStyle(multicolor ? color.metricText(in: scheme) : .primary)
    }
}
