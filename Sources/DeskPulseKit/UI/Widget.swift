import AppKit
import QuartzCore
import ServiceManagement
import SwiftUI

/// Floating panels can be hovered and clicked while another app keeps keyboard focus.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let freePlacement: Bool

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        freePlacement ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    init(title: String, size: CGSize, freePlacement: Bool = false) {
        self.freePlacement = freePlacement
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
    var onDrag: ((_ anchor: CGPoint, _ ended: Bool) -> Void)?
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
        guard let anchor else { return }
        let point = event.locationInWindow
        guard moved || hypot(point.x - anchor.x, point.y - anchor.y) > 3 else { return }
        moved = true
        onDrag?(anchor, false)
    }

    override func mouseUp(with event: NSEvent) {
        guard let anchor else { return }
        self.anchor = nil
        if moved { onDrag?(anchor, true) } else { onClick?() }
    }

    override func rightMouseDown(with event: NSEvent) { onMenu?() }
}

@MainActor
final class Widget: NSObject {
    private let model = Dashboard()
    private let usage: AIUsage
    private let loginItem: LoginItem
    private let monitor: Monitor
    private let pill = FloatingPanel(title: "DeskPulse 网速", size: SpeedPill.size, freePlacement: true)
    private let card = FloatingPanel(title: "DeskPulse 详情", size: DetailCard.size)
    private let leaders = FloatingPanel(title: "DeskPulse 应用排行", size: RankingCard.size)
    private let originKey = "PillOrigin"
    private let pointer: () -> CGPoint
    private var pending: DispatchWorkItem?
    private var dragging = false
    private var rebound: (link: CADisplayLink, start: CFTimeInterval, origin: CGPoint,
                          target: CGRect, screen: NSScreen)?
    private var menuOpen = false
    private var expanded = false
    private var rowFrames: [Metric: CGRect] = [:]
    private var pendingRank: DispatchWorkItem?
    private var requested: Metric?

    init(enableQuotas: Bool = true, loginService: LoginItemService = SMAppService.mainApp,
         energyDirectory: URL? = EnergyTracker.directory,
         pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        monitor = Monitor(model, energyDirectory: energyDirectory)
        usage = AIUsage(enabled: enableQuotas)
        loginItem = LoginItem(service: loginService)
        self.pointer = pointer
        super.init()
        let speed = PillHost(rootView: SpeedPill(dashboard: model))
        speed.onHoverChange = { [weak self] in self?.hoverChanged() }
        speed.onClick = { [weak self] in self?.togglePin() }
        speed.onMenu = { [weak self] in self?.showMenu() }
        speed.onDrag = { [weak self] anchor, ended in self?.drag(from: anchor, ended: ended) }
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
        restorePosition()
    }

    func restorePosition() {
        cancelRebound()
        dragging = false
        defer { hoverChanged() }
        if let saved = UserDefaults.standard.string(forKey: originKey) {
            let rect = CGRect(origin: NSPointFromString(saved), size: SpeedPill.size)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) {
                move(restingFrame(rect, on: screen), on: screen)
                return
            }
        }
        moveToCorner()
    }

    @objc private func resetPosition() {
        UserDefaults.standard.removeObject(forKey: originKey)
        restorePosition()
    }

    private func moveToCorner() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame.insetBy(dx: 18, dy: 18)
        let size = SpeedPill.size
        move(CGRect(x: area.maxX - size.width, y: area.maxY - size.height,
                    width: size.width, height: size.height), on: screen)
    }

    private func restingFrame(_ frame: CGRect, on screen: NSScreen) -> CGRect {
        var cutout: CGRect?
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            cutout = CGRect(x: left.maxX, y: left.minY, width: right.minX - left.maxX, height: left.height)
        } else if screen.safeAreaInsets.top > 0 {
            let top = screen.safeAreaInsets.top
            cutout = CGRect(x: screen.frame.minX, y: screen.frame.maxY - top,
                            width: screen.frame.width, height: top)
        }
        return Placement.restingPill(frame, in: screen.frame, avoiding: cutout)
    }

    private func move(_ frame: CGRect, on screen: NSScreen) {
        // Keep the pill reachable over the Dock and menu bar, but not the detail panels.
        let visible = screen.visibleFrame
        let level: NSWindow.Level = visible.contains(frame) ? .floating : .statusBar
        if pill.level != level { pill.level = level }
        pill.setFrameOrigin(frame.origin)
        // While moving, only lay out panels that are actually following the pill.
        guard !dragging || expanded else { return }
        let area = visible.insetBy(dx: 6, dy: 6)
        card.setFrame(Placement.card(of: DetailCard.size, nextTo: frame, in: area), display: expanded)
        guard !dragging else { return }
        placeRanking(in: area)
    }

    private func placeRanking(in area: CGRect) {
        let size = RankingCard.size(for: model.selected)
        leaders.setFrame(Placement.rankings(of: size, beside: card.frame, avoiding: pill.frame, in: area),
                         display: leaders.isVisible)
    }

    private func drag(from anchor: CGPoint, ended: Bool) {
        let cursor = pointer()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) })
                ?? pill.screen ?? NSScreen.main else { return }
        cancelRebound()
        if !dragging {
            dragging = true
            pending?.cancel()
            hideRanking()
            if !model.pinned { setExpanded(false) }
        }
        let origin = CGPoint(x: cursor.x - anchor.x, y: cursor.y - anchor.y)
        let frame = CGRect(origin: origin, size: SpeedPill.size)
        move(frame, on: screen)
        guard ended else { return }

        // Persist the destination, even if the app quits partway through a rebound.
        let target = restingFrame(frame, on: screen)
        UserDefaults.standard.set(NSStringFromPoint(target.origin), forKey: originKey)
        guard frame != target, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            finishDrag(at: target, on: screen)
            return
        }
        let link = screen.displayLink(target: self, selector: #selector(advanceRebound(_:)))
        rebound = (link, CACurrentMediaTime(), origin, target, screen)
        link.add(to: .main, forMode: .common)
    }

    @objc private func advanceRebound(_ link: CADisplayLink) {
        guard let bounce = rebound, bounce.link === link else { return }
        let progress = (CACurrentMediaTime() - bounce.start) / 0.24
        if progress >= 1 {
            finishDrag(at: bounce.target, on: bounce.screen)
        } else {
            let point = Placement.reboundOrigin(from: bounce.origin, to: bounce.target.origin, progress: progress)
            move(CGRect(origin: point, size: SpeedPill.size), on: bounce.screen)
        }
    }

    private func cancelRebound() {
        rebound?.link.invalidate()
        rebound = nil
    }

    private func finishDrag(at target: CGRect, on screen: NSScreen) {
        cancelRebound()
        dragging = false
        move(target, on: screen)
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
            if let screen = self.pill.screen ?? self.card.screen {
                self.placeRanking(in: screen.visibleFrame.insetBy(dx: 6, dy: 6))
            }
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
