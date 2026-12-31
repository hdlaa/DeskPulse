import AppKit
import ServiceManagement
import SwiftUI

/// The two panels can be hovered and clicked while another app keeps keyboard focus.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(title: String, size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        self.title = title
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        animationBehavior = .none
        acceptsMouseMovedEvents = true
    }
}

private class TrackingHost<Content: View>: NSHostingView<Content> {
    var onHoverChange: (() -> Void)?
    var onMotion: (() -> Void)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea, trackingAreas.contains(hoverArea) { return }
        var options: NSTrackingArea.Options = [.activeAlways, .mouseEnteredAndExited, .inVisibleRect]
        if onMotion != nil { options.insert(.mouseMoved) }
        let area = NSTrackingArea(rect: .zero,
                                  options: options,
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMotion?()
    }
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChange?()
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChange?()
    }
}

private final class PillHost: TrackingHost<SpeedPill> {
    var onDrag: ((CGPoint) -> Void)?
    var onDrop: (() -> Void)?
    var onClick: (() -> Void)?
    var onMenu: (() -> Void)?
    private var anchor: CGPoint?
    private var moved = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onMenu?()
            return
        }
        anchor = event.locationInWindow
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor, let window else { return }
        let pointer = NSEvent.mouseLocation
        let point = CGPoint(x: pointer.x - anchor.x, y: pointer.y - anchor.y)
        let origin = window.frame.origin
        guard moved || hypot(point.x - origin.x, point.y - origin.y) > 3 else { return }
        moved = true
        onDrag?(point)
    }

    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        anchor = nil
        if moved { onDrop?() } else { onClick?() }
    }

    override func rightMouseDown(with event: NSEvent) { onMenu?() }
}

@MainActor
final class Widget: NSObject {
    private let model = Dashboard()
    private let usage: AIUsage
    private let loginItem: LoginItem
    private lazy var monitor = Monitor(model)
    private let pill = FloatingPanel(title: "DeskPulse 网速", size: SpeedPill.size)
    private let card = FloatingPanel(title: "DeskPulse 详情", size: DetailCard.size)
    private let leaders = FloatingPanel(title: "DeskPulse 应用排行", size: RankingCard.size)
    private let originKey = "PillOrigin"
    private let pointer: () -> CGPoint
    private var pending: DispatchWorkItem?
    private var dragging = false
    private var menuOpen = false
    private var expanded = false
    private var rowFrames: [Metric: CGRect] = [:]
    private var pendingRank: DispatchWorkItem?
    private var requested: Metric?

    init(enableQuotas: Bool = true, loginService: LoginItemService = SMAppService.mainApp,
         pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        usage = AIUsage(enabled: enableQuotas)
        loginItem = LoginItem(service: loginService)
        self.pointer = pointer
        super.init()
        let speed = PillHost(rootView: SpeedPill(dashboard: model))
        speed.onHoverChange = { [weak self] in self?.hoverChanged() }
        speed.onClick = { [weak self] in self?.togglePin() }
        speed.onMenu = { [weak self] in self?.showMenu() }
        speed.onDrag = { [weak self] in self?.drag(to: $0) }
        speed.onDrop = { [weak self] in self?.endDrag() }
        speed.sizingOptions = []
        pill.contentView = speed
    }

    private func prepareCard() {
        let detail = TrackingHost(rootView: DetailCard(
            dashboard: model,
            usage: usage,
            togglePin: { [weak self] in self?.togglePin() },
            more: { [weak self] in self?.showMenu() },
            rowFrame: { [weak self] metric, rect in self?.rowFrames[metric] = rect }
        ))
        detail.onHoverChange = { [weak self] in self?.hoverChanged() }
        detail.onMotion = { [weak self] in self?.updateRanking() }
        detail.sizingOptions = []
        card.contentView = detail
    }

    func start() {
        restorePosition()
        monitor.start()
        pill.orderFrontRegardless()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    @objc private func didWake(_ notification: Notification) {
        dragging = false
        restorePosition()
    }

    func restorePosition() {
        defer { hoverChanged() }
        if let saved = UserDefaults.standard.string(forKey: originKey) {
            let rect = CGRect(origin: NSPointFromString(saved), size: SpeedPill.size)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) {
                move(rect, on: screen)
                return
            }
        }
        moveToCorner()
    }

    @objc private func resetPosition() {
        UserDefaults.standard.removeObject(forKey: originKey)
        moveToCorner()
    }

    private func moveToCorner() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame.insetBy(dx: 18, dy: 18)
        let size = SpeedPill.size
        move(CGRect(x: area.maxX - size.width, y: area.maxY - size.height,
                    width: size.width, height: size.height), on: screen)
    }

    private func move(_ rect: CGRect, on screen: NSScreen) {
        let area = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let frame = Placement.fit(rect, in: area)
        pill.setFrame(frame, display: true)
        card.setFrame(Placement.card(of: DetailCard.size, nextTo: frame, in: area), display: expanded)
        leaders.setFrame(Placement.rankings(of: RankingCard.size, beside: card.frame, avoiding: frame, in: area),
                         display: leaders.isVisible)
    }

    private func drag(to point: CGPoint) {
        pending?.cancel()
        dragging = true
        hideRanking()
        if !model.pinned { setExpanded(false) }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? pill.screen else { return }
        move(CGRect(origin: point, size: SpeedPill.size), on: screen)
    }

    private func endDrag() {
        dragging = false
        UserDefaults.standard.set(NSStringFromPoint(pill.frame.origin), forKey: originKey)
        hoverChanged()
    }

    private var underPointer: Bool {
        let point = pointer()
        return pill.frame.contains(point) || (expanded && card.frame.contains(point))
            || (leaders.isVisible && leaders.frame.contains(point))
    }

    func hoverChanged() {
        pending?.cancel()
        updateRanking()
        guard !dragging, !model.pinned, !menuOpen else { return }
        let shouldOpen = underPointer
        guard shouldOpen != expanded else { return }
        // Short delay on entry avoids opening in passing. Allow more time to cross the gap.
        let action = DispatchWorkItem { [weak self] in
            guard let self, !self.dragging, !self.model.pinned, !self.menuOpen else { return }
            self.setExpanded(self.underPointer)
        }
        pending = action
        DispatchQueue.main.asyncAfter(deadline: .now() + (shouldOpen ? 0.14 : 0.30), execute: action)
    }

    // Row frames come from the actual SwiftUI layout in top-left coordinates.
    private func updateRanking() {
        guard expanded, !dragging, !menuOpen else { return }
        let point = pointer()
        let local = CGPoint(x: point.x - card.frame.minX, y: card.frame.maxY - point.y)
        let overLeaders = leaders.isVisible && leaders.frame.contains(point)
        let metric = overLeaders ? model.selected : rowFrames.first {
            $0.value.insetBy(dx: -21, dy: 0).contains(local)
        }?.key
        guard metric != requested else { return }
        requested = metric
        pendingRank?.cancel()
        guard model.selected != metric else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.expanded, self.requested == metric else { return }
            guard let metric else { self.hideRanking(); return }
            self.model.selected = metric
            if !self.leaders.isVisible {
                let view = TrackingHost(rootView: RankingCard(dashboard: self.model))
                view.onHoverChange = { [weak self] in self?.hoverChanged() }
                view.sizingOptions = []
                self.leaders.contentView = view
                self.leaders.orderFrontRegardless()
            }
        }
        pendingRank = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (metric == nil ? 0.28 : 0.13), execute: work)
    }

    private func hideRanking() {
        pendingRank?.cancel()
        requested = nil
        guard model.selected != nil else { return }
        leaders.orderOut(nil)
        leaders.contentView = nil
        model.selected = nil
    }

    private func setExpanded(_ visible: Bool) {
        guard visible != expanded else { return }
        expanded = visible
        usage.setVisible(visible)
        if visible {
            if !(card.contentView is TrackingHost<DetailCard>) { prepareCard() }
            monitor.setDetails(true)
            card.alphaValue = 0
            card.orderFrontRegardless()
        } else {
            hideRanking()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            card.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak self] in
            guard !visible else { return }
            DispatchQueue.main.async {
                guard let self, !self.expanded else { return }
                self.card.orderOut(nil)
                // Hidden charts should not continue receiving SwiftUI updates.
                self.card.contentView = nil
                self.monitor.setDetails(false)
            }
        }
    }

    @objc func togglePin() {
        model.pinned.toggle()
        pill.title = model.pinned ? "DeskPulse 网速（已固定）" : "DeskPulse 网速"
        if model.pinned { setExpanded(true) }
        hoverChanged()
    }

    private var multicolor: Bool {
        UserDefaults.standard.object(forKey: "Multicolor") as? Bool ?? true
    }

    @objc func toggleMulticolor() {
        UserDefaults.standard.set(!multicolor, forKey: "Multicolor")
    }

    @objc func connectGrok() { usage.grok.connect() }
    @objc private func disconnectGrok() { usage.grok.disconnect() }
    @objc func chooseGrokWindow() { usage.desktop.choose() }
    @objc private func stopGrokWindow() { usage.desktop.stop() }
    @objc private func clearGrokWindow() { usage.desktop.stop(clear: true) }
    func importGrokImage(_ url: URL) { usage.desktop.importImage(url) }

    @objc private func chooseGrokImage() {
        let dialog = NSOpenPanel()
        dialog.title = "选择 Grok Build 用量截图"
        dialog.allowedContentTypes = [.image]
        dialog.allowsMultipleSelection = false
        NSApp.activate()
        dialog.begin { [weak self] response in
            if response == .OK, let url = dialog.url { self?.importGrokImage(url) }
        }
    }

    private func showMenu() {
        pending?.cancel()
        menuOpen = true
        hideRanking()
        makeMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        menuOpen = false
        hoverChanged()
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let pin = menu.addItem(withTitle: "固定详情", action: #selector(togglePin), keyEquivalent: "")
        pin.state = model.pinned ? .on : .off
        pin.target = self
        let colors = menu.addItem(withTitle: "多彩显示", action: #selector(toggleMulticolor), keyEquivalent: "")
        colors.state = multicolor ? .on : .off
        colors.target = self
        menu.addItem(loginItem.menuItem())
        menu.addItem(withTitle: "移回右上角", action: #selector(resetPosition), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "选择 Grok Build 窗口…", action: #selector(chooseGrokWindow), keyEquivalent: "").target = self
        if usage.desktop.active {
            menu.addItem(withTitle: "停止读取 Grok Build", action: #selector(stopGrokWindow), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "导入 Grok 用量截图…", action: #selector(chooseGrokImage), keyEquivalent: "").target = self
            if usage.desktop.reading != nil {
                menu.addItem(withTitle: "清除上次读数", action: #selector(clearGrokWindow), keyEquivalent: "").target = self
            }
        }
        menu.addItem(withTitle: "Grok 官方周额度…", action: #selector(connectGrok), keyEquivalent: "").target = self
        if usage.grok.linked {
            menu.addItem(withTitle: "断开 Grok 连接", action: #selector(disconnectGrok), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 DeskPulse", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        return menu
    }
}
