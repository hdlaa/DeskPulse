import AppKit
import ServiceManagement
import class SwiftUI.NSHostingView
import WebKit
import Testing
@testable import DeskPulseKit

private final class TestLoginService: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var changes: [Bool] = []

    func register() throws {
        changes.append(true)
        status = .enabled
    }

    func unregister() throws {
        changes.append(false)
        status = .notRegistered
    }
}

/// Exercise the real nonactivating panels with an injected point. Does not move the user's mouse.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DESKPULSE_UI_TESTS"] == "1"))
struct HoverChecks {
    private func pause(_ ms: Int) async {
        try? await Task.sleep(for: .milliseconds(ms))
    }

    @Test func floatingPanelsAndMenu() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if !app.isRunning { app.finishLaunching() }
        var point = CGPoint(x: -10000, y: -10000)
        let service = TestLoginService()
        let widget = Widget(enableQuotas: false, loginService: service, energyDirectory: nil) { point }
        func panel(_ suffix: String) -> NSWindow {
            NSApp.windows.first { $0.title == "DeskPulse " + suffix }!
        }
        let pill = panel("网速"), card = panel("详情"), list = panel("应用排行")
        for window in [pill, card, list] {
            window.level = NSWindow.Level(rawValue: -1)
            #expect(!window.canBecomeKey)
        }
        defer {
            for window in [pill, card, list] { window.orderOut(nil) }
        }
        widget.start()
        pill.level = NSWindow.Level(rawValue: -1)
        checkLoginMenu(widget, service)
        let saved = UserDefaults.standard.object(forKey: "Multicolor")
        widget.toggleMulticolor()
        #expect(UserDefaults.standard.bool(forKey: "Multicolor") != (saved as? Bool ?? true))
        widget.toggleMulticolor()
        #expect(UserDefaults.standard.bool(forKey: "Multicolor") == (saved as? Bool ?? true))
        UserDefaults.standard.set(saved, forKey: "Multicolor")
        func hover(_ newPoint: CGPoint) {
            point = newPoint
            widget.hoverChanged()
        }
        let compact = CGPoint(x: pill.frame.midX, y: pill.frame.midY)
        let outside = CGPoint(x: -10000, y: -10000)
        hover(compact)
        await pause(400)
        #expect(pill.isVisible && card.isVisible && !list.isVisible)
        hover(outside)
        await pause(80)
        hover(CGPoint(x: card.frame.midX, y: card.frame.maxY - 40))
        await pause(760)
        #expect(card.isVisible && !list.isVisible)
        let detail = try #require(card.contentView as? NSHostingView<DetailCard>)
        let temperatures = try #require(detail.rootView.dashboard.snapshot.temperatures)
        #expect(temperatures.allSatisfy { (1...125).contains($0.celsius) })
        print("Temperature groups:", temperatures.map(\.label))
        for (index, metric) in Metric.allCases.enumerated() {
            hover(CGPoint(x: card.frame.midX, y: card.frame.maxY - CGFloat(178 + 39 * index)))
            await pause(300)
            #expect(list.isVisible && card.isVisible && !card.frame.intersects(list.frame))
            let view = try #require(list.contentView as? NSHostingView<RankingCard>)
            let model = view.rootView.dashboard
            #expect(list.frame.size == RankingCard.size(for: metric))
            #expect(model.selected == metric, "Wrong row for \(metric)")
            if metric == .battery {
                for _ in 0..<110 {
                    guard case .collecting = model.snapshot.energy.all else { break }
                    await pause(100)
                }
                if case .collecting = model.snapshot.energy.all { Issue.record("Energy sampling did not finish") }
                let hardware = model.snapshot.energy.hardware
                #expect(hardware.seconds > 0)
                #expect(hardware.mWh.values.allSatisfy { $0.isFinite && $0 >= 0 })
                print("Hardware groups:", hardware.mWh.keys.map(\.rawValue).sorted())
            }
            let ranking = metric == .battery ? model.snapshot.energy.all : model.snapshot.rankings[metric]
            if case .measured(let rows) = ranking {
                #expect(rows.count <= 5)
                #expect(rows.map(\.value) == rows.map(\.value).sorted(by: >))
                print("\(metric.rawValue): \(rows.count) entries")
            } else {
                print("\(metric.rawValue): driver data unavailable or still sampling")
            }
        }
        hover(outside)
        await pause(65)
        hover(CGPoint(x: list.frame.midX, y: list.frame.midY))
        await pause(410)
        #expect(card.isVisible && list.isVisible)
        widget.togglePin()
        hover(outside)
        await pause(510)
        #expect(card.isVisible && !list.isVisible)
        widget.togglePin()
        await pause(620)
        #expect(!card.isVisible && !list.isVisible)
        hover(compact)
        await pause(450)
        #expect(card.isVisible)
        hover(CGPoint(x: card.frame.midX, y: card.frame.maxY - 178))
        await pause(280)
        #expect(list.isVisible)
        hover(outside)
        await pause(640)
        #expect(!card.isVisible && !list.isVisible)
        pill.alphaValue = 0
        try await checkDragging(widget, pill: pill, card: card) { point = $0 }
    }

    private func checkDragging(_ widget: Widget, pill: NSWindow, card: NSWindow,
                               setPointer: (CGPoint) -> Void) async throws {
        let screen = try #require(pill.screen)
        let host = try #require(pill.contentView)
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "PillOrigin")
        defer { defaults.set(saved, forKey: "PillOrigin") }
        let bounds = screen.frame
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let upperRight = CGPoint(x: bounds.maxX - 1, y: bounds.maxY - 1)

        // Send events directly to this test panel, without moving the system pointer.
        func send(_ type: NSEvent.EventType, at point: CGPoint) throws {
            setPointer(point)
            let event = try #require(NSEvent.mouseEvent(with: type, location: pill.convertPoint(fromScreen: point),
                                                      modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: pill.windowNumber, context: nil, eventNumber: 1,
                                                      clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: host.mouseDown(with: event)
            case .leftMouseDragged: host.mouseDragged(with: event)
            case .leftMouseUp: host.mouseUp(with: event)
            default: Issue.record("Unexpected mouse event")
            }
        }
        try send(.leftMouseDown, at: CGPoint(x: pill.frame.midX, y: pill.frame.midY))
        try send(.leftMouseDragged, at: upperRight)
        #expect(pill.frame.midX == upperRight.x && pill.frame.midY == upperRight.y)
        #expect(pill.frame.maxX > bounds.maxX && pill.frame.maxY > bounds.maxY)
        try send(.leftMouseUp, at: upperRight)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(bounds.contains(pill.frame))
        } else {
            #expect(!bounds.contains(pill.frame))
        }
        setPointer(CGPoint(x: -10000, y: -10000))
        await pause(420)
        #expect(pill.frame.maxX == bounds.maxX && pill.frame.maxY == bounds.maxY)
        #expect(!card.isVisible)
        let settled = pill.frame
        widget.restorePosition()
        #expect(pill.frame == settled)
        #expect(pill.level == .statusBar || screen.visibleFrame.contains(settled))

        // Start a second drag before the first animation can settle.
        let lowerLeft = CGPoint(x: bounds.minX + 1, y: bounds.minY + 1)
        try send(.leftMouseDown, at: CGPoint(x: pill.frame.midX, y: pill.frame.midY))
        try send(.leftMouseDragged, at: lowerLeft)
        #expect(pill.frame.minX < bounds.minX && pill.frame.minY < bounds.minY)
        try send(.leftMouseUp, at: lowerLeft)
        let anchor = CGPoint(x: lowerLeft.x - pill.frame.minX, y: lowerLeft.y - pill.frame.minY)
        try send(.leftMouseDown, at: lowerLeft)
        try send(.leftMouseDragged, at: center)
        try send(.leftMouseUp, at: center)
        setPointer(CGPoint(x: -10000, y: -10000))
        await pause(380)
        #expect(pill.frame.origin == CGPoint(x: center.x - anchor.x, y: center.y - anchor.y))
        #expect(pill.level == .floating)
        #expect(screen.visibleFrame.contains(card.frame))
        #expect(!card.frame.intersects(pill.frame))

        // A pinned card follows the pill but stays out of the menu bar and Dock.
        widget.togglePin()
        let right = CGPoint(x: bounds.maxX - 1, y: bounds.midY)
        try send(.leftMouseDown, at: CGPoint(x: pill.frame.midX, y: pill.frame.midY))
        try send(.leftMouseDragged, at: right)
        #expect(card.isVisible && screen.visibleFrame.contains(card.frame))
        try send(.leftMouseUp, at: right)
        setPointer(CGPoint(x: -10000, y: -10000))
        await pause(380)
        #expect(pill.frame.maxX == bounds.maxX)
        #expect(card.isVisible && screen.visibleFrame.contains(card.frame))
        #expect(!card.frame.intersects(pill.frame))
        widget.togglePin()
    }

    private func checkLoginMenu(_ widget: Widget, _ service: TestLoginService) {
        func menu(_ state: NSControl.StateValue, approval: Bool = false) -> NSMenu {
            let menu = widget.makeMenu()
            let index = menu.indexOfItem(withTitle: "多彩显示") + 1
            guard let item = menu.item(at: index) else {
                Issue.record("Missing login item")
                return menu
            }
            #expect(item.title == "开机自动启动" && item.state == state)
            #expect((item.subtitle != nil) == approval)
            return menu
        }
        func click(_ menu: NSMenu) {
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "开机自动启动"))
        }
        let initial = menu(.off)
        #expect(service.changes.isEmpty)
        click(initial)
        click(menu(.on))
        #expect(service.status == .notRegistered && service.changes == [true, false])
        let stale = menu(.off)
        service.status = .enabled
        click(stale)
        _ = menu(.on)
        service.status = .requiresApproval
        _ = menu(.off, approval: true)
        #expect(service.changes == [true, false])
    }

    @Test func manualRefreshShowsProgressAndRecovers() async {
        for success in [true, false] {
            let usage = AIUsage { success ? CodexQuota(windows: []) : nil }
            let strip = AIUsageStrip(usage: usage, grok: usage.grok, desktop: usage.desktop)
            let host = NSHostingView(rootView: strip)
            host.frame = CGRect(x: 0, y: 0, width: 268, height: 118)
            usage.refresh(force: true)
            usage.refresh(force: true)
            host.layoutSubtreeIfNeeded()
            #expect(usage.checking)
            await pause(140)
            #expect(usage.checking)
            await pause(530)
            #expect(!usage.checking)
            #expect((usage.codex != nil) == success)
        }
    }

    @Test func offlineUsagePage() async {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let url = GrokWeb.usageURL
        #expect(GrokWeb.isUsagePage(url))
        #expect(!GrokWeb.isUsagePage(URL(string: "https://accounts.x.ai/sign-in")!))
        let fixtures: [(String, Double?, String?)] = [
            ("<h1>Weekly SuperGrok Limit</h1><p>56% used</p><p>Resets</p><p>Monday</p><p>Chat 26%</p>", 44, "resets Monday"),
            ("<h1>每周用量</h1><div>剩余 30%</div><div>周六重置</div>", 30, "周六重置"),
            ("<section><h1>Weekly usage</h1><progress value='15' max='100'></progress></section>", 85, nil),
            ("<h1>Weekly usage</h1><p>Image &amp; video</p><p>40%</p>", nil, nil)
        ]
        for (html, amount, reset) in fixtures {
            web.loadHTMLString("<main>\(html)</main>", baseURL: url)
            await pause(180)
            for _ in 0..<50 where web.isLoading { await pause(50) }
            let text = await GrokWeb.readSummary(web)
            let result = text.flatMap(GrokQuota.parse)
            #expect(result?.remainingPercent == amount && result?.resetText == reset,
                         "Unexpected usage summary for test page: \(text ?? "nil")")
        }
    }
}
