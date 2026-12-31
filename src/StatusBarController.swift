import AppKit
import SwiftUI

enum HoverGeometry {
    /// 纯几何安全区判定（无任何定时器与轮询）：
    /// 光标位于状态栏扩展框、控制浮层扩展框，或两者之间过渡通道内时返回 true。
    static func isPointInsideSafeZone(point: NSPoint, statusRect: NSRect, panelRect: NSRect) -> Bool {
        if statusRect.insetBy(dx: -8, dy: -4).contains(point) {
            return true
        }
        if panelRect.insetBy(dx: -10, dy: -10).contains(point) {
            return true
        }
        let bridgeMinX = min(statusRect.minX - 8, panelRect.minX - 10)
        let bridgeMaxX = max(statusRect.maxX + 8, panelRect.maxX + 10)
        let bridgeMinY = panelRect.maxY - 12
        let bridgeMaxY = statusRect.minY + 4
        if bridgeMaxY >= bridgeMinY {
            let corridor = NSRect(
                x: bridgeMinX,
                y: bridgeMinY,
                width: max(0, bridgeMaxX - bridgeMinX),
                height: bridgeMaxY - bridgeMinY
            )
            if corridor.contains(point) {
                return true
            }
        }
        return false
    }
}

@MainActor
final class StatusBarCapsuleNSView: NSView {
    private var showCapsule = false
    private var tokenText = "—"
    private var showTodoCount = false
    private var openTodoCount = 0
    private var isSyncing = false
    private var isHovered = false
    private var isPressed = false
    private var lastTrackingBounds: NSRect = .zero
    private var installedTrackingArea: NSTrackingArea?

    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    private let tokenFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
    private let todoFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .bold)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateState(
        showCapsule: Bool,
        tokenText: String,
        showTodoCount: Bool,
        openTodoCount: Int,
        isSyncing: Bool,
        isHovered: Bool
    ) -> CGFloat {
        self.showCapsule = showCapsule
        self.tokenText = tokenText
        self.showTodoCount = showTodoCount
        self.openTodoCount = openTodoCount
        self.isSyncing = isSyncing
        self.isHovered = isHovered
        needsDisplay = true
        return measuredWidth()
    }

    func measuredWidth() -> CGFloat {
        if !showCapsule {
            return 28
        }
        let iconSide: CGFloat = 13.5
        let horizontalPad: CGFloat = 11.0
        let gap: CGFloat = 5.5
        var contentW = iconSide + gap + measureText(tokenText, font: tokenFont)
        if showTodoCount {
            let numW = measureText("\(openTodoCount)", font: todoFont)
            let badgeW = max(17.0, ceil(numW) + 8.5)
            contentW += 6.0 + badgeW
        }
        if isSyncing {
            contentW += 5.5 + 5.0
        }
        return max(48, ceil(contentW + horizontalPad * 2))
    }

    private func measureText(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        reinstallTrackingArea()
    }

    override func layout() {
        super.layout()
        if bounds != lastTrackingBounds {
            reinstallTrackingArea()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        reinstallTrackingArea()
    }

    private func reinstallTrackingArea() {
        window?.acceptsMouseMovedEvents = true
        if let existing = installedTrackingArea {
            removeTrackingArea(existing)
            installedTrackingArea = nil
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        installedTrackingArea = area
        lastTrackingBounds = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }

    override func mouseDown(with event: NSEvent) {
        // 不调用 super.mouseDown，避免 NSStatusBarButton 内部事件循环吞掉点击
        if event.modifierFlags.contains(.control) {
            onRightClick?()
            return
        }
        isPressed = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        if isPressed != inside {
            isPressed = inside
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        if isPressed {
            isPressed = false
            needsDisplay = true
        }
        let local = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(local) {
            onLeftClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 4, bounds.height > 4 else { return }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDarkMenuBar = effectiveAppearance
                .bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
                .map { $0 == .darkAqua || $0 == .vibrantDark } ?? true
            let labelColor = NSColor.labelColor

            // 1. 绘制胶囊/悬停背景，保证高对比与清晰层次
            let pillH = min(20.5, max(18.0, bounds.height - 2.0))
            let pillY = floor((bounds.height - pillH) / 2.0)
            let pillX: CGFloat = 2.0
            let pillW = max(18.0, bounds.width - pillX * 2.0)
            let pillRect = NSRect(x: pillX, y: pillY, width: pillW, height: pillH)
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2.0, yRadius: pillH / 2.0)

            if showCapsule {
                let bgColor: NSColor
                let borderColor: NSColor
                if isDarkMenuBar {
                    let bgAlpha: CGFloat = isPressed ? 0.92 : (isHovered ? 0.84 : 0.74)
                    let strokeAlpha: CGFloat = isPressed ? 0.34 : (isHovered ? 0.28 : 0.18)
                    bgColor = NSColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: bgAlpha)
                    borderColor = NSColor.white.withAlphaComponent(strokeAlpha)
                } else {
                    let bgAlpha: CGFloat = isPressed ? 0.96 : (isHovered ? 0.90 : 0.80)
                    let strokeAlpha: CGFloat = isPressed ? 0.24 : (isHovered ? 0.18 : 0.12)
                    bgColor = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: bgAlpha)
                    borderColor = NSColor.black.withAlphaComponent(strokeAlpha)
                }
                bgColor.setFill()
                pillPath.fill()
                borderColor.setStroke()
                pillPath.lineWidth = 0.75
                pillPath.stroke()
            } else if isHovered || isPressed {
                labelColor.withAlphaComponent(isPressed ? 0.18 : 0.12).setFill()
                pillPath.fill()
            }

            if !showCapsule {
                let iconSide: CGFloat = 14.0
                let iconRect = NSRect(
                    x: round((bounds.width - iconSide) / 2.0),
                    y: round((bounds.height - iconSide) / 2.0),
                    width: iconSide,
                    height: iconSide
                )
                drawTintedIcon(pointSize: iconSide, in: iconRect, color: labelColor)
                return
            }

            // 2. 胶囊内容水平居中排列
            let fgColor = isDarkMenuBar
                ? NSColor.white
                : NSColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
            let iconSide: CGFloat = 13.5
            let gap: CGFloat = 5.5
            let tokenW = measureText(tokenText, font: tokenFont)
            let todoStr = "\(openTodoCount)"
            let numW = showTodoCount ? measureText(todoStr, font: todoFont) : 0
            let todoBadgeW = showTodoCount ? max(17.0, ceil(numW) + 8.5) : 0
            let dotSize: CGFloat = 5.0

            var totalContentW = iconSide + gap + tokenW
            if showTodoCount { totalContentW += 6.0 + todoBadgeW }
            if isSyncing { totalContentW += 5.5 + dotSize }

            var cursorX = round((bounds.width - totalContentW) / 2.0)
            let iconY = round((bounds.height - iconSide) / 2.0)
            drawTintedIcon(
                pointSize: iconSide,
                in: NSRect(x: cursorX, y: iconY, width: iconSide, height: iconSide),
                color: fgColor
            )
            cursorX += iconSide + gap

            let tokenAttrs: [NSAttributedString.Key: Any] = [
                .font: tokenFont,
                .foregroundColor: fgColor,
            ]
            let tokenSize = (tokenText as NSString).size(withAttributes: tokenAttrs)
            let tokenY = round((bounds.height - tokenSize.height) / 2.0)
            (tokenText as NSString).draw(at: NSPoint(x: cursorX, y: tokenY), withAttributes: tokenAttrs)
            cursorX += tokenW

            if showTodoCount {
                cursorX += 6.0
                let badgeH: CGFloat = 15.5
                let badgeY = round((bounds.height - badgeH) / 2.0)
                let badgeRect = NSRect(x: cursorX, y: badgeY, width: todoBadgeW, height: badgeH)
                let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: badgeH / 2.0, yRadius: badgeH / 2.0)
                NSColor(srgbRed: 0.16, green: 0.50, blue: 0.98, alpha: 0.94).setFill()
                badgePath.fill()

                let todoAttrs: [NSAttributedString.Key: Any] = [
                    .font: todoFont,
                    .foregroundColor: NSColor.white,
                ]
                let todoSize = (todoStr as NSString).size(withAttributes: todoAttrs)
                let textX = round(badgeRect.midX - todoSize.width / 2.0)
                let textY = round(badgeRect.midY - todoSize.height / 2.0)
                (todoStr as NSString).draw(at: NSPoint(x: textX, y: textY), withAttributes: todoAttrs)
                cursorX += todoBadgeW
            }

            if isSyncing {
                cursorX += 5.5
                let dotY = round((bounds.height - dotSize) / 2.0)
                let dotPath = NSBezierPath(ovalIn: NSRect(x: cursorX, y: dotY, width: dotSize, height: dotSize))
                NSColor(srgbRed: 0.32, green: 0.74, blue: 1.0, alpha: 1.0).setFill()
                dotPath.fill()
            }
        }
    }

    private func drawTintedIcon(pointSize: CGFloat, in rect: NSRect, color: NSColor) {
        let template = BrandIcon.menuBarTemplateImage(pointSize: pointSize)
        let tinted = NSImage(size: rect.size, flipped: false) { drawRect in
            template.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            color.setFill()
            drawRect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}

private final class HoverControlPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class StatusBarController {
    private let todoStore: TodoStore
    private let tokenStore: TokenStore
    private let syncManager: SyncManager
    private let appController: DockAppController

    private var statusItem: NSStatusItem?
    private var capsuleView: StatusBarCapsuleNSView?
    private var hoverPanel: HoverControlPanel?
    private var panelHostingView: NSHostingView<HoverControlPanelView>?

    private var isCapsuleHovered = false
    private var isPanelOpen = false
    private var globalMonitor: Any?
    private var localMonitor: Any?

    var onToggleMainWindow: (() -> Void)?
    var onBuildContextMenu: (() -> NSMenu)?

    init(
        todoStore: TodoStore,
        tokenStore: TokenStore,
        syncManager: SyncManager,
        appController: DockAppController
    ) {
        self.todoStore = todoStore
        self.tokenStore = tokenStore
        self.syncManager = syncManager
        self.appController = appController
        setupStatusItem()
        setupHoverPanel()
        refreshAppearance()
    }

    func tearDown() {
        removeEventMonitors()
        hoverPanel?.orderOut(nil)
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
    }

    func refreshAppearance() {
        guard let item = statusItem, let capView = capsuleView else { return }
        let showCapsule = appController.shouldShowCapsuleInStatusBar
        let tokenText = tokenStore.capsuleValueText(metric: appController.capsuleMetric)
        let width = capView.updateState(
            showCapsule: showCapsule,
            tokenText: tokenText,
            showTodoCount: appController.capsuleShowTodoCount,
            openTodoCount: todoStore.openCount,
            isSyncing: syncManager.isSyncing,
            isHovered: isCapsuleHovered || isPanelOpen
        )
        if abs(item.length - width) > 0.5 {
            item.length = width
        }
        if isPanelOpen {
            DispatchQueue.main.async { [weak self] in
                self?.repositionPanel(preserveHorizontalOrigin: true)
            }
        }
    }

    func closeHoverPanel() {
        guard isPanelOpen else { return }
        isPanelOpen = false
        isCapsuleHovered = false
        removeEventMonitors()
        refreshAppearance()
        guard let panel = hoverPanel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isPanelOpen else { return }
                self.hoverPanel?.orderOut(nil)
            }
        })
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let capView = StatusBarCapsuleNSView(frame: .zero)
        capView.translatesAutoresizingMaskIntoConstraints = false

        capView.onMouseEntered = { [weak self] in
            self?.handleStatusItemMouseEntered()
        }
        capView.onMouseExited = { [weak self] in
            self?.evaluateHoverContainment()
        }
        capView.onLeftClick = { [weak self] in
            self?.closeHoverPanel()
            self?.onToggleMainWindow?()
        }
        capView.onRightClick = { [weak self] in
            self?.showContextMenu()
        }

        if let button = item.button {
            button.title = ""
            button.image = nil
            button.addSubview(capView)
            NSLayoutConstraint.activate([
                capView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                capView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                capView.topAnchor.constraint(equalTo: button.topAnchor),
                capView.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            ])
        }
        statusItem = item
        capsuleView = capView
    }

    private func setupHoverPanel() {
        let panel = HoverControlPanel(
            contentRect: NSRect(x: 0, y: 0, width: 392, height: 380),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let root = HoverControlPanelView(
            todoStore: todoStore,
            tokenStore: tokenStore,
            syncManager: syncManager,
            appController: appController,
            onDismiss: { [weak self] in
                self?.closeHoverPanel()
            },
            onContentSizeChanged: { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    self?.repositionPanel(preserveHorizontalOrigin: true)
                }
            }
        )
        let hosting = ClickThroughHostingView(rootView: root)
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        hoverPanel = panel
        panelHostingView = hosting
    }

    private func handleStatusItemMouseEntered() {
        isCapsuleHovered = true
        refreshAppearance()
        openHoverPanelIfNeeded()
    }

    private func openHoverPanelIfNeeded() {
        guard !isPanelOpen else { return }
        appController.refreshLaunchAtLoginStatus()
        todoStore.reloadFromDisk()
        tokenStore.refreshIfNeeded { [weak self] in
            guard let self else { return }
            if self.syncManager.config.enabled {
                self.syncManager.syncIfNeeded()
            }
        }

        isPanelOpen = true
        appController.hoverPanelSessionId &+= 1
        refreshAppearance()
        repositionPanel(preserveHorizontalOrigin: false)

        guard let panel = hoverPanel else { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }
        installEventMonitors()
    }

    private func currentStatusItemScreenRect() -> NSRect? {
        guard let button = statusItem?.button,
              let win = button.window else {
            return nil
        }
        // 使用完整的 NSStatusBarWindow frame，覆盖系统菜单栏底边，避免出现坐标误差缝隙
        if win.frame.width > 0 && win.frame.height > 0 {
            return win.frame
        }
        let inWindow = button.convert(button.bounds, to: nil)
        return win.convertToScreen(inWindow)
    }

    private func repositionPanel(preserveHorizontalOrigin: Bool = false) {
        guard let panel = hoverPanel,
              let hosting = panelHostingView,
              let statusRect = currentStatusItemScreenRect() else {
            return
        }
        hosting.layoutSubtreeIfNeeded()
        let fit = hosting.fittingSize
        let intrinsic = hosting.intrinsicContentSize
        let measuredW = fit.width > 10 ? fit.width : intrinsic.width
        let measuredH = fit.height > 10 ? fit.height : intrinsic.height
        let width = max(392, ceil(measuredW))
        let height = max(220, ceil(measuredH))

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(statusRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x: CGFloat
        if preserveHorizontalOrigin && panel.frame.width > 10 {
            x = panel.frame.minX
        } else {
            x = statusRect.midX - width / 2
        }
        x = min(max(visible.minX + 6, x), visible.maxX - width - 6)
        // 面板顶部 6pt 为透明桥接区，直接贴合菜单栏底边，实现零缝隙过渡与 6pt 视觉间距
        var y = statusRect.minY - height
        if y < visible.minY + 6 {
            y = visible.minY + 6
        }

        let targetFrame = NSRect(x: round(x), y: round(y), width: width, height: height)
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func installEventMonitors() {
        removeEventMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handlePointerOrKeyEvent(event)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            if event.type == .keyDown && event.keyCode == 53 { // Esc
                self?.closeHoverPanel()
                return nil
            }
            self?.handlePointerOrKeyEvent(event)
            return event
        }
    }

    private func removeEventMonitors() {
        if let g = globalMonitor {
            NSEvent.removeMonitor(g)
            globalMonitor = nil
        }
        if let l = localMonitor {
            NSEvent.removeMonitor(l)
            localMonitor = nil
        }
    }

    private func evaluateHoverContainment() {
        guard isPanelOpen,
              let panel = hoverPanel,
              let statusRect = currentStatusItemScreenRect() else {
            isCapsuleHovered = false
            refreshAppearance()
            return
        }
        let mouseLoc = NSEvent.mouseLocation
        if !HoverGeometry.isPointInsideSafeZone(
            point: mouseLoc,
            statusRect: statusRect,
            panelRect: panel.frame
        ) {
            closeHoverPanel()
        }
    }

    private func handlePointerOrKeyEvent(_ event: NSEvent) {
        guard isPanelOpen,
              let panel = hoverPanel,
              let statusRect = currentStatusItemScreenRect() else {
            return
        }
        let mouseLoc = NSEvent.mouseLocation

        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let inStatus = statusRect.insetBy(dx: -4, dy: -4).contains(mouseLoc)
            let inPanel = panel.frame.contains(mouseLoc)
            if !inStatus && !inPanel {
                closeHoverPanel()
            }
            return
        }

        if event.type == .mouseMoved {
            if !HoverGeometry.isPointInsideSafeZone(
                point: mouseLoc,
                statusRect: statusRect,
                panelRect: panel.frame
            ) {
                closeHoverPanel()
            }
        }
    }

    private func showContextMenu() {
        closeHoverPanel()
        guard let capView = capsuleView,
              let menu = onBuildContextMenu?() else {
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: capView)
    }
}
