import AppKit
import WebKit

/// A separate WebKit profile. All authentication is handled by the official site.
/// The only data returned to the app is a short, visible weekly usage summary.
@MainActor
final class GrokWeb: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    static let usageURL = URL(string: "https://grok.com/dashboard/usage")!
    private static let linkedKey = "GrokWebConnected"
    private lazy var store = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "4B7AC0AC-60D7-45B5-9E4D-733F2E5DC482")!)
    private var page: WKWebView?
    private var window: NSWindow?
    private var popup: NSWindow?
    private var scan: Task<Void, Never>?
    private var attempted: Date?
    private var lastResult: Date?
    private let status = NSTextField(labelWithString: "")
    @Published private(set) var linked = UserDefaults.standard.bool(forKey: linkedKey)
    @Published private(set) var value: GrokQuota?
    @Published private(set) var loading = false
    @Published private(set) var message = "连接 Grok"

    func refresh(force: Bool = false) {
        guard linked, window == nil, !loading else { return }
        if !force, let attempted, Date().timeIntervalSince(attempted) < 300 { return }
        loadUsage()
    }

    private func browser() -> WKWebView {
        if let page { return page }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 660), configuration: configuration)
        web.navigationDelegate = self
        web.uiDelegate = self
        page = web
        return web
    }

    func connect() {
        if let window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let web = browser()
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 700),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = "Grok 用量 · grok.com"
        panel.minSize = NSSize(width: 580, height: 460)
        panel.delegate = self
        let visit = NSButton(title: "前往用量页", target: self, action: #selector(loadUsage))
        let done = NSButton(title: "关闭", target: panel, action: #selector(NSWindow.performClose(_:)))
        status.stringValue = "请在 Grok 官网登录。登录后若未自动跳转，请点「前往用量页」。"
        status.font = .systemFont(ofSize: 12)
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [status, NSView(), visit, done])
        bar.spacing = 10
        let root = NSView()
        root.addSubview(bar)
        root.addSubview(web)
        web.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 15),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            web.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 9),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        ])
        panel.contentView = root
        window = panel
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        loadUsage()
    }

    @objc private func loadUsage() {
        attempted = Date()
        loading = true
        let web = browser()
        web.load(URLRequest(url: Self.usageURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
        scan?.cancel()
        scan = Task { [weak self, weak web] in
            for index in 1...900 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let web, self.page === web else { return }
                if !web.isLoading, let url = web.url, Self.isUsagePage(url),
                   let text = await Self.readSummary(web),
                   !Task.isCancelled, let result = GrokQuota.parse(text) {
                    self.value = result
                    self.lastResult = Date()
                    self.linked = true
                    UserDefaults.standard.set(true, forKey: Self.linkedKey)
                    self.loading = false
                    self.status.stringValue = "已同步 Grok 剩余额度，可关闭此窗口。"
                    if self.window == nil { self.releasePage() }
                    return
                }
                if index >= 22 && self.window == nil {
                    self.fail("重新连接")
                    return
                }
                if index == 22 {
                    self.loading = false
                    self.status.stringValue = "请完成登录并点「前往用量页」。未识别到周额度时，悬浮窗会显示未读取。"
                }
            }
            self?.fail("未读取")
        }
    }

    static func readSummary(_ web: WKWebView) async -> String? {
        await withCheckedContinuation { continuation in
            web.evaluateJavaScript(visibleSummary, in: nil, in: .defaultClient) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
    }

    static func isUsagePage(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "grok.com", url.port == nil || url.port == 443 else { return false }
        return ["/dashboard/usage", "/dashboard/usage/"].contains(url.path)
    }

    // Run only in an isolated content world on the usage page. No form inputs,
    // cookies, storage, financial details or other pages are inspected.
    static let visibleSummary = #"""
    (() => {
      if (location.origin !== "https://grok.com" || !/^\/dashboard\/usage\/?$/.test(location.pathname)) return "";
      const root = document.querySelector('main,[role="main"]') || document.body;
      const weekly = /weekly|per week|this week|7.day (limit|usage)|本周|每周|周用量|周限额|周额度|週用量|本週|每週/i;
      const lines = root.innerText.split(/\n/).map(s => s.trim()).filter(Boolean);
      const i = lines.findIndex(s => weekly.test(s));
      if (i < 0) return "";
      const part = lines.slice(Math.max(0, i - 1), i + 12);
      const bar = root.querySelector('progress,[role="progressbar"]');
      if (bar && bar.getClientRects().length && !part.some(s => /[%％]/.test(s))) {
        const frame = bar.closest('section,article') || bar.parentElement?.parentElement;
        const v = bar.getAttribute('aria-valuenow') ?? bar.getAttribute('value');
        const max = bar.getAttribute('aria-valuemax') ?? bar.getAttribute('max') ?? '100';
        if (frame && weekly.test(frame.innerText) && v != null && v.trim() && +max > 0 && +v >= 0 && +v <= +max) {
          const label = bar.getAttribute('aria-label') || "";
          const direction = /remaining|left|剩余|剩餘/i.test(label) ? 'remaining' : 'used';
          part.splice(i > 0 ? 2 : 1, 0, (100 * +v / +max) + '% ' + direction);
        }
      }
      return part.filter((s, j) => weekly.test(s)
                  || /[%％]|resets?|used|remaining|left|available|重置|剩余|剩餘|已用|已使用|额度|用量|refresh|^(chat|build|voice|imagine|images?|video|api|cursor|extra usage|usage by|聊天|图像|语音|额外|预付|每日|每月|折扣|上下文)/i.test(s)
                  || (j > 0 && /resets?|重置/i.test(part[j-1]) && /^(?:on |at |in |mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|[0-9周本下星明今])/i.test(s)))
                 .map(s => s.slice(0,180)).join('\n');
    })()
    """#

    private func fail(_ text: String) {
        message = text
        value = nil
        loading = false
        if window == nil { releasePage() }
    }

    private func releasePage() {
        scan?.cancel()
        scan = nil
        page?.stopLoading()
        page = nil
    }

    func disconnect() {
        window?.close()
        releasePage()
        linked = false
        value = nil
        loading = false
        message = "连接 Grok"
        UserDefaults.standard.removeObject(forKey: Self.linkedKey)
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow else { return }
        if closed === popup { popup = nil; return }
        guard closed === window else { return }
        popup?.close()
        window = nil
        if lastResult == nil || (attempted ?? .distantPast) > (lastResult ?? .distantPast) {
            fail(linked ? "重新连接" : "连接 Grok")
        }
        releasePage()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let host = webView.url?.host ?? ""
        webView.window?.title = "Grok · " + host
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled || webView !== page { return }
        status.stringValue = "加载失败，请检查网络后点「前往用量页」重试。"
        fail("连接失败")
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        let secure = url?.scheme == "https" || url?.absoluteString == "about:blank"
        decisionHandler(secure ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard window != nil, navigationAction.targetFrame == nil else { return nil }
        popup?.close()
        let child = WKWebView(frame: .zero, configuration: configuration)
        child.uiDelegate = self
        child.navigationDelegate = self
        let dialog = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 680),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        dialog.isReleasedWhenClosed = false
        dialog.delegate = self
        dialog.contentView = child
        popup = dialog
        dialog.center()
        dialog.makeKeyAndOrderFront(nil)
        return child
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === popup?.contentView { popup?.close() }
    }
}
