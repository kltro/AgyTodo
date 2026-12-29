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

private struct StatusBarCapsuleView: View {
    let showCapsule: Bool
    let tokenText: String
    let showTodoCount: Bool
    let openTodoCount: Int
    let isSyncing: Bool
    let isHovered: Bool

    var body: some View {
        HStack(spacing: showCapsule ? 5 : 0) {
            Image(nsImage: BrandIcon.menuBarTemplateImage(pointSize: showCapsule ? 13 : 14))
                .accessibilityLabel("AgyDock")

            if showCapsule {
                Text(tokenText)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if showTodoCount {
                    Text("· \(openTodoCount)")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                if isSyncing {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 4.5, height: 4.5)
                }
            }
        }
        .padding(.horizontal, showCapsule ? 8 : 5)
        .frame(height: 20)
        .background(
            Capsule()
                .fill(
                    showCapsule
                        ? Color.primary.opacity(isHovered ? 0.16 : 0.09)
                        : (isHovered ? Color.primary.opacity(0.10) : Color.clear)
                )
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    showCapsule ? Color.primary.opacity(isHovered ? 0.28 : 0.16) : Color.clear,
                    lineWidth: 0.6
                )
        )
        .padding(.horizontal, 2)
        .padding(.vertical, 1)
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxHeight: .infinity)
    }
}

@MainActor
private final class StatusBarItemContainerView: NSView {
    private let hostingView: NSHostingView<StatusBarCapsuleView>
    private var trackingArea: NSTrackingArea?

    var onMouseEntered: (() -> Void)?
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    init(initialView: StatusBarCapsuleView) {
        self.hostingView = NSHostingView(rootView: initialView)
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 22))
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = bounds
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(rootView: StatusBarCapsuleView) -> CGFloat {
        hostingView.rootView = rootView
        let fit = hostingView.fittingSize
        let width = max(26, ceil(fit.width))
        let height = max(22, ceil(superview?.bounds.height ?? 22))
        if abs(frame.width - width) > 0.5 || abs(frame.height - height) > 0.5 {
            frame = NSRect(x: 0, y: 0, width: width, height: height)
            hostingView.frame = bounds
        }
        return width
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    override func mouseDown(with event: NSEvent) {
        // 不调用 super.mouseDown，避免 NSStatusBarButton 劫持事件追踪循环导致 mouseUp 被吞
        if event.modifierFlags.contains(.control) {
            onRightClick?()
        } else {
            onLeftClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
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
    private var containerView: StatusBarItemContainerView?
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
        guard let item = statusItem, let container = containerView else { return }
        let showCapsule = appController.shouldShowCapsuleInStatusBar
        let tokenText = tokenStore.capsuleValueText(metric: appController.capsuleMetric)
        let view = StatusBarCapsuleView(
            showCapsule: showCapsule,
            tokenText: tokenText,
            showTodoCount: appController.capsuleShowTodoCount,
            openTodoCount: todoStore.openCount,
            isSyncing: syncManager.isSyncing,
            isHovered: isCapsuleHovered || isPanelOpen
        )
        let width = container.update(rootView: view)
        if abs(item.length - width) > 0.5 {
            item.length = width
        }
        if isPanelOpen {
            repositionPanel()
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
        let initialView = StatusBarCapsuleView(
            showCapsule: appController.shouldShowCapsuleInStatusBar,
            tokenText: tokenStore.capsuleValueText(metric: appController.capsuleMetric),
            showTodoCount: appController.capsuleShowTodoCount,
            openTodoCount: todoStore.openCount,
            isSyncing: syncManager.isSyncing,
            isHovered: false
        )
        let container = StatusBarItemContainerView(initialView: initialView)
        container.onMouseEntered = { [weak self] in
            self?.handleStatusItemMouseEntered()
        }
        container.onLeftClick = { [weak self] in
            self?.closeHoverPanel()
            self?.onToggleMainWindow?()
        }
        container.onRightClick = { [weak self] in
            self?.showContextMenu()
        }

        if let button = item.button {
            button.title = ""
            button.image = nil
            container.frame = button.bounds
            container.autoresizingMask = [.width, .height]
            button.addSubview(container)
        }
        statusItem = item
        containerView = container
    }

    private func setupHoverPanel() {
        let panel = HoverControlPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 320),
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
                self?.repositionPanel()
            }
        )
        let hosting = ClickThroughHostingView(rootView: root)
        hosting.sizingOptions = []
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
        tokenStore.refreshIfNeeded()
        if syncManager.config.enabled {
            syncManager.syncIfNeeded()
        }

        isPanelOpen = true
        refreshAppearance()
        repositionPanel()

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
        let inWindow = button.convert(button.bounds, to: nil)
        return win.convertToScreen(inWindow)
    }

    private func repositionPanel() {
        guard let panel = hoverPanel,
              let hosting = panelHostingView,
              let statusRect = currentStatusItemScreenRect() else {
            return
        }
        hosting.layoutSubtreeIfNeeded()
        let fit = hosting.fittingSize
        let width = max(340, ceil(fit.width))
        let height = max(180, ceil(fit.height))

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(statusRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = statusRect.midX - width / 2
        x = min(max(visible.minX + 6, x), visible.maxX - width - 6)
        // 面板顶部 6pt 为透明桥接区，直接贴合 statusRect 底边，实现零缝隙过渡与 6pt 视觉间距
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
                self?.handlePointerOrKeyEvent(event, isLocal: false)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            if event.type == .keyDown && event.keyCode == 53 { // Esc
                self?.closeHoverPanel()
                return nil
            }
            self?.handlePointerOrKeyEvent(event, isLocal: true)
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

    private func handlePointerOrKeyEvent(_ event: NSEvent, isLocal: Bool) {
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
        guard let container = containerView,
              let menu = onBuildContextMenu?() else {
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: container)
    }
}
