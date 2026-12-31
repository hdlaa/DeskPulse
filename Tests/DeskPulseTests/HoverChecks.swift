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
        let widget = Widget(enableQuotas: false, loginService: service) { point }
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
            #expect(model.selected == metric, "Wrong row for \(metric)")
            if case .measured(let rows) = model.snapshot.rankings[metric] {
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
