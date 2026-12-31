import AppKit
import SwiftUI

final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class DockWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown && !isKeyWindow {
            NSApp.activate(ignoringOtherApps: true)
            makeKey()
        }
        super.sendEvent(event)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store = TodoStore()
    private let tokenStore = TokenStore()
    private let syncManager = SyncManager()
    private let appController = DockAppController()

    private var window: DockWindow?
    private var statusBarController: StatusBarController?
    private var isWindowFocused = false
    private var isHovering = false
    private var isWindowReady = false

    private static let frameDefaultsKey = "AgyTodoWindowFrame"
    private static let legacyBundleID = "com.agytodo.app"

    static func migrateLegacyDefaultsIfNeeded() {
        let standard = UserDefaults.standard
        guard let legacy = UserDefaults(suiteName: legacyBundleID) else { return }
        let keys = [
            frameDefaultsKey,
            TodoStore.modeDefaultsKey,
            TodoStore.desktopIdleOpacityKey,
            TodoStore.activeOpacityKey,
        ]
        for key in keys {
            if standard.object(forKey: key) == nil, let oldValue = legacy.object(forKey: key) {
                standard.set(oldValue, forKey: key)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyActivationPolicy(showDockIcon: appController.showDockIcon)
        setupMainMenu()

        syncManager.bind(todoStore: store, tokenStore: tokenStore)
        setupWindow()
        setupStatusBarController()

        store.onCountChanged = { [weak self] _ in
            self?.statusBarController?.refreshAppearance()
        }
        store.onWindowModeChanged = { [weak self] mode in
            self?.applyWindowMode(mode)
        }
        store.onOpacityChanged = { [weak self] in
            self?.updateWindowOpacity(animated: false)
        }
        store.onLocalTodoMutated = { [weak self] in
            self?.syncManager.markLocalTodoMutated()
        }
        tokenStore.onGlobalPreviewChanged = { [weak self] _ in
            self?.statusBarController?.refreshAppearance()
        }
        syncManager.onSyncStateChanged = { [weak self] in
            self?.statusBarController?.refreshAppearance()
        }

        appController.onSetMainWindowVisible = { [weak self] visible, section, settingsTab, forceActivate in
            guard let self else { return }
            if let section {
                self.store.activeSection = section
                if section == .token {
                    self.tokenStore.refreshIfNeeded { [weak self] in
                        self?.syncManager.syncIfNeeded()
                    }
                } else {
                    self.syncManager.syncIfNeeded()
                }
            }
            if visible {
                let shouldActivate = forceActivate || (section != nil) || (settingsTab != nil) || (self.store.windowMode != .desktop)
                self.showWindow(activateApp: shouldActivate)
                if let settingsTab {
                    self.appController.requestOpenSettings(tab: settingsTab)
                }
            } else {
                self.minimizeToStatusBar()
            }
        }
        appController.onShowDockIconChanged = { [weak self] show in
            self?.applyActivationPolicy(showDockIcon: show)
        }
        appController.onCapsuleConfigChanged = { [weak self] in
            self?.statusBarController?.refreshAppearance()
        }
        appController.onQuitRequested = {
            NSApp.terminate(nil)
        }

        showWindow(activateApp: store.windowMode != .desktop)
        isWindowReady = true

        // 启动时静默刷新一次 Token 汇总，保证最小化胶囊与悬停面板开箱即有最新数值
        tokenStore.refreshIfNeeded { [weak self] in
            guard let self else { return }
            if self.syncManager.config.enabled {
                self.syncManager.syncIfNeeded(minInterval: 0)
            }
        }
        statusBarController?.refreshAppearance()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(activateApp: true)
        return true
    }

    func applicationDidHide(_ notification: Notification) {
        appController.isMainWindowVisible = false
        statusBarController?.refreshAppearance()
    }

    func applicationDidUnhide(_ notification: Notification) {
        appController.isMainWindowVisible = window?.isVisible ?? false
        statusBarController?.refreshAppearance()
    }

    private func applyActivationPolicy(showDockIcon: Bool) {
        let target: NSApplication.ActivationPolicy = showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != target {
            NSApp.setActivationPolicy(target)
        }
        if showDockIcon {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "AgyDock")
        appMenu.addItem(NSMenuItem(title: "关于 AgyDock", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "隐藏 AgyDock", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthersItem = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)
        appMenu.addItem(NSMenuItem(title: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "退出 AgyDock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. 编辑菜单（保障输入框粘贴、全选、撤销等原生快捷键可用）
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. 窗口菜单
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        let todoNav = NSMenuItem(title: "切换到：待办", action: #selector(menuSelectSection(_:)), keyEquivalent: "1")
        todoNav.target = self
        todoNav.representedObject = DockSection.todo.rawValue
        windowMenu.addItem(todoNav)

        let tokenNav = NSMenuItem(title: "切换到：Token 统计", action: #selector(menuSelectSection(_:)), keyEquivalent: "2")
        tokenNav.target = self
        tokenNav.representedObject = DockSection.token.rawValue
        windowMenu.addItem(tokenNav)

        windowMenu.addItem(.separator())
        let minItem = NSMenuItem(title: "收起到通知栏胶囊", action: #selector(menuMinimizeWindow), keyEquivalent: "m")
        minItem.target = self
        windowMenu.addItem(minItem)

        let toggleItem = NSMenuItem(title: "显示 / 隐藏浮窗", action: #selector(menuToggleWindow), keyEquivalent: "\\")
        toggleItem.target = self
        windowMenu.addItem(toggleItem)
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBarController() {
        let controller = StatusBarController(
            todoStore: store,
            tokenStore: tokenStore,
            syncManager: syncManager,
            appController: appController
        )
        controller.onToggleMainWindow = { [weak self] in
            self?.toggleWindow()
        }
        controller.onBuildContextMenu = { [weak self] in
            self?.buildStatusMenu() ?? NSMenu()
        }
        statusBarController = controller
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let toggleTitle = appController.isMainWindowVisible ? "收起到通知栏胶囊" : "显示 AgyDock 浮窗"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleWindow), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        menu.addItem(.separator())

        let todoItem = NSMenuItem(title: "切换到：待办", action: #selector(menuSelectSection(_:)), keyEquivalent: "")
        todoItem.target = self
        todoItem.representedObject = DockSection.todo.rawValue
        todoItem.state = (store.activeSection == .todo) ? .on : .off
        menu.addItem(todoItem)

        let tokenItem = NSMenuItem(title: "切换到：Token 统计", action: #selector(menuSelectSection(_:)), keyEquivalent: "")
        tokenItem.target = self
        tokenItem.representedObject = DockSection.token.rawValue
        tokenItem.state = (store.activeSection == .token) ? .on : .off
        menu.addItem(tokenItem)

        menu.addItem(.separator())

        for mode in WindowMode.allCases {
            let item = NSMenuItem(title: "窗口模式：\(mode.title)", action: #selector(menuSelectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (mode == store.windowMode) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let syncTitle = syncManager.isSyncing ? "正在云同步…" : "立即云同步 (Google Drive)"
        let syncItem = NSMenuItem(title: syncTitle, action: #selector(menuSyncNow), keyEquivalent: "")
        syncItem.target = self
        syncItem.isEnabled = !syncManager.isSyncing
        menu.addItem(syncItem)

        let remoteTodoItem = NSMenuItem(title: "待办页显示其他设备待办", action: #selector(menuToggleShowRemoteTodos), keyEquivalent: "")
        remoteTodoItem.target = self
        remoteTodoItem.state = store.showRemoteTodos ? .on : .off
        menu.addItem(remoteTodoItem)

        let settingsItem = NSMenuItem(title: "应用设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let dirItem = NSMenuItem(title: "打开数据目录 (~/.gemini/todo)", action: #selector(menuOpenDataDir), keyEquivalent: "")
        dirItem.target = self
        menu.addItem(dirItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 AgyDock", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    @objc private func menuOpenSettings() {
        showWindow(activateApp: true)
        appController.requestOpenSettings(tab: "general")
    }

    @objc private func menuMinimizeWindow() {
        minimizeToStatusBar()
    }

    @objc private func menuToggleWindow() {
        toggleWindow()
    }

    @objc private func menuSelectSection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let section = DockSection(rawValue: raw) else { return }
        store.activeSection = section
        if section == .token {
            tokenStore.refreshIfNeeded { [weak self] in
                self?.syncManager.syncIfNeeded()
            }
        } else {
            syncManager.syncIfNeeded()
        }
        showWindow(activateApp: true)
    }

    @objc private func menuSyncNow() {
        syncManager.syncNow(force: true)
    }

    @objc private func menuToggleShowRemoteTodos() {
        store.showRemoteTodos.toggle()
    }

    @objc private func menuSelectMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = WindowMode(rawValue: raw) else { return }
        store.windowMode = mode
        showWindow(activateApp: mode != .desktop)
    }

    @objc private func menuOpenDataDir() {
        NSWorkspace.shared.open(TodoStore.dataDirURL)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func setupWindow() {
        let initialFrame = loadSavedFrame() ?? defaultRightDockedFrame()
        let win = DockWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.delegate = self
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.standardWindowButton(.closeButton)?.isHidden = true
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.minSize = NSSize(width: 360, height: 420)
        win.isMovable = true
        win.isMovableByWindowBackground = true

        let rootView = AgyDockRootView(
            store: store,
            tokenStore: tokenStore,
            syncManager: syncManager,
            appController: appController,
            onMinimize: { [weak self] in
                self?.minimizeToStatusBar()
            },
            onHoverChanged: { [weak self] hovering in
                self?.isHovering = hovering
                self?.updateWindowOpacity(animated: true)
                if hovering && self?.store.activeSection == .token {
                    self?.tokenStore.refreshIfNeeded()
                }
            }
        )
        let hostingView = ClickThroughHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        win.contentView = hostingView
        win.setFrame(initialFrame, display: false)
        window = win
        applyWindowMode(store.windowMode)
    }

    private func applyWindowMode(_ mode: WindowMode) {
        guard let win = window else { return }
        let preservedFrame = win.frame

        switch mode {
        case .desktop:
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            win.level = NSWindow.Level(rawValue: desktopLevel)
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            win.styleMask.insert(.resizable)
            win.isMovable = false
            win.isMovableByWindowBackground = false
        case .floating:
            win.level = .floating
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            win.styleMask.insert(.resizable)
            win.isMovable = true
            win.isMovableByWindowBackground = true
        case .normal:
            win.level = .normal
            win.collectionBehavior = [.managed, .fullScreenAuxiliary]
            win.styleMask.insert(.resizable)
            win.isMovable = true
            win.isMovableByWindowBackground = true
        }

        if win.frame != preservedFrame {
            win.setFrame(preservedFrame, display: false)
        }
        win.standardWindowButton(.closeButton)?.isHidden = true
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true
        updateWindowOpacity(animated: true)
    }

    private func updateWindowOpacity(animated: Bool) {
        let nextActive = (store.windowMode != .desktop) || isWindowFocused || isHovering
        if store.isVisuallyActive != nextActive {
            store.isVisuallyActive = nextActive
        }

        guard let win = window else { return }
        let targetAlpha: CGFloat
        if let preview = store.previewOpacity {
            targetAlpha = CGFloat(preview)
        } else if store.windowMode == .desktop && !isWindowFocused && !isHovering {
            targetAlpha = CGFloat(store.desktopIdleOpacity)
        } else {
            targetAlpha = CGFloat(store.activeOpacity)
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                win.animator().alphaValue = targetAlpha
            }
        } else {
            win.alphaValue = targetAlpha
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        isWindowFocused = true
        updateWindowOpacity(animated: true)
        if store.activeSection == .token {
            tokenStore.refreshIfNeeded { [weak self] in
                self?.syncManager.syncIfNeeded()
            }
        } else {
            syncManager.syncIfNeeded()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        isWindowFocused = false
        updateWindowOpacity(animated: true)
    }

    private func minimizeToStatusBar() {
        window?.orderOut(nil)
        appController.isMainWindowVisible = false
        statusBarController?.refreshAppearance()
    }

    private func toggleWindow() {
        guard let win = window else { return }
        if win.isVisible {
            minimizeToStatusBar()
        } else {
            showWindow(activateApp: true)
        }
    }

    private func showWindow(activateApp: Bool) {
        guard let win = window else { return }
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
        } else {
            win.orderFrontRegardless()
        }
        appController.isMainWindowVisible = true
        statusBarController?.refreshAppearance()
        if store.activeSection == .token {
            tokenStore.refreshIfNeeded()
        }
    }

    private func defaultRightDockedFrame() -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 430
        let height: CGFloat = min(700, visible.height - 32)
        let x = visible.maxX - width - 16
        let y = visible.maxY - height - 16
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func loadSavedFrame() -> NSRect? {
        guard let str = UserDefaults.standard.string(forKey: Self.frameDefaultsKey) else { return nil }
        let rect = NSRectFromString(str)
        guard rect.width >= 360, rect.height >= 420 else { return nil }
        guard NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) else { return nil }
        return rect
    }

    func windowDidMove(_ notification: Notification) {
        guard isWindowReady, store.windowMode != .desktop else { return }
        saveFrame()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        saveFrame()
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBarController?.tearDown()
        if store.windowMode != .desktop {
            saveFrame()
        }
    }

    private func saveFrame() {
        guard isWindowReady, let frame = window?.frame else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameDefaultsKey)
    }
}

@MainActor
private func runV2Verification() -> Int32 {
    let statusRect = NSRect(x: 1100, y: 876, width: 88, height: 24)
    let panelRect = NSRect(x: 974, y: 500, width: 340, height: 376)

    // 1. HoverGeometry 安全区（状态栏、面板、桥接走廊、外部点）
    assert(HoverGeometry.isPointInsideSafeZone(point: NSPoint(x: 1144, y: 888), statusRect: statusRect, panelRect: panelRect), "Point inside statusRect must be safe")
    assert(HoverGeometry.isPointInsideSafeZone(point: NSPoint(x: 1144, y: 873), statusRect: statusRect, panelRect: panelRect), "Point inside bridge corridor must be safe")
    assert(HoverGeometry.isPointInsideSafeZone(point: NSPoint(x: 1020, y: 650), statusRect: statusRect, panelRect: panelRect), "Point inside panelRect must be safe")
    assert(!HoverGeometry.isPointInsideSafeZone(point: NSPoint(x: 900, y: 888), statusRect: statusRect, panelRect: panelRect), "Point far left of statusRect must leave safe zone")
    assert(!HoverGeometry.isPointInsideSafeZone(point: NSPoint(x: 1144, y: 400), statusRect: statusRect, panelRect: panelRect), "Point below panelRect must leave safe zone")

    // 2. 模板小图标尺寸
    let glyph = BrandIcon.menuBarTemplateImage(pointSize: 14)
    assert(glyph.isTemplate && glyph.size.width == 14 && glyph.size.height == 14, "Menu bar template icon invalid")

    // 3. DockAppController 胶囊显示状态逻辑
    let ctrl = DockAppController()
    ctrl.capsuleDisplayMode = .minimizedOnly
    ctrl.isMainWindowVisible = true
    assert(!ctrl.shouldShowCapsuleInStatusBar, "minimizedOnly + visible main window should hide capsule")
    ctrl.isMainWindowVisible = false
    assert(ctrl.shouldShowCapsuleInStatusBar, "minimizedOnly + hidden main window should show capsule")
    ctrl.capsuleDisplayMode = .always
    ctrl.isMainWindowVisible = true
    assert(ctrl.shouldShowCapsuleInStatusBar, "always mode should show capsule even when visible")
    ctrl.capsuleDisplayMode = .hidden
    ctrl.isMainWindowVisible = false
    assert(!ctrl.shouldShowCapsuleInStatusBar, "hidden mode should never show capsule")

    // 4. StatusBarCapsuleNSView 尺寸测量与 NSStatusItem 挂载不塌缩（回归）
    let probeItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let capView = StatusBarCapsuleNSView(frame: .zero)
    capView.translatesAutoresizingMaskIntoConstraints = false
    if let btn = probeItem.button {
        btn.title = ""
        btn.image = nil
        btn.addSubview(capView)
        NSLayoutConstraint.activate([
            capView.leadingAnchor.constraint(equalTo: btn.leadingAnchor),
            capView.trailingAnchor.constraint(equalTo: btn.trailingAnchor),
            capView.topAnchor.constraint(equalTo: btn.topAnchor),
            capView.bottomAnchor.constraint(equalTo: btn.bottomAnchor),
        ])
        let compactW = capView.updateState(
            showCapsule: false,
            tokenText: "2.5 亿",
            showTodoCount: false,
            openTodoCount: 3,
            isSyncing: false,
            isHovered: false
        )
        assert(compactW >= 26 && compactW <= 32, "Compact icon width out of range: \(compactW)")
        let capW = capView.updateState(
            showCapsule: true,
            tokenText: "2.5 亿",
            showTodoCount: false,
            openTodoCount: 3,
            isSyncing: false,
            isHovered: false
        )
        assert(capW > 50, "Capsule width too narrow: \(capW)")
        let capWithTodoW = capView.updateState(
            showCapsule: true,
            tokenText: "2.5 亿",
            showTodoCount: true,
            openTodoCount: 3,
            isSyncing: false,
            isHovered: false
        )
        assert(capWithTodoW > capW + 15, "Capsule width with todo badge did not expand: \(capWithTodoW) vs \(capW)")
        probeItem.length = capW
        btn.layoutSubtreeIfNeeded()
        assert(btn.bounds.height >= 20, "StatusBarButton height collapsed to \(btn.bounds.height)")
        assert(capView.trackingAreas.count == 1, "Tracking area not installed on StatusBarCapsuleNSView")
    }
    NSStatusBar.system.removeStatusItem(probeItem)

    // 5. HoverControlPanelView intrinsic sizing（绝不为 0）
    let testTodo = TodoStore()
    let testToken = TokenStore()
    let testSync = SyncManager()
    let hoverHosting = ClickThroughHostingView(
        rootView: HoverControlPanelView(
            todoStore: testTodo,
            tokenStore: testToken,
            syncManager: testSync,
            appController: ctrl,
            onDismiss: {},
            onContentSizeChanged: {}
        )
    )
    hoverHosting.sizingOptions = [.intrinsicContentSize]
    hoverHosting.layoutSubtreeIfNeeded()
    let hFit = hoverHosting.fittingSize
    assert(hFit.width >= 380 && hFit.height >= 260, "HoverControlPanelView fittingSize invalid: \(hFit)")

    // 6. 多设备口径切换与无效设备回退回归断言（不污染用户真实 UserDefaults）
    let prevSavedDev = UserDefaults.standard.object(forKey: TokenStore.selectedDeviceIdKey)
    defer {
        if let prev = prevSavedDev {
            UserDefaults.standard.set(prev, forKey: TokenStore.selectedDeviceIdKey)
        } else {
            UserDefaults.standard.removeObject(forKey: TokenStore.selectedDeviceIdKey)
        }
    }

    let todayFormatter = DateFormatter()
    todayFormatter.calendar = Calendar(identifier: .gregorian)
    todayFormatter.locale = Locale(identifier: "en_US_POSIX")
    todayFormatter.dateFormat = "yyyy-MM-dd"
    let todayKey = todayFormatter.string(from: Date())

    let localEntry = CachedTranscriptEntry(
        mtime: 1000,
        fileSize: 100,
        byDay: [
            todayKey: DayTokenBucket(
                totals: TokenTotals(calls: 1, inputTokens: 800, cacheReadTokens: 0, outputTokens: 200),
                byModel: ["gemini-test": TokenTotals(calls: 1, inputTokens: 800, cacheReadTokens: 0, outputTokens: 200)]
            )
        ]
    )
    let remoteEntry = CachedTranscriptEntry(
        mtime: 1000,
        fileSize: 200,
        byDay: [
            todayKey: DayTokenBucket(
                totals: TokenTotals(calls: 2, inputTokens: 4000, cacheReadTokens: 0, outputTokens: 1000),
                byModel: ["gemini-test": TokenTotals(calls: 2, inputTokens: 4000, cacheReadTokens: 0, outputTokens: 1000)]
            )
        ]
    )
    let simCfg = SyncConfig(
        enabled: true,
        syncTodos: true,
        remote: "gdrive:AgyDockSync",
        deviceId: "mac-a",
        deviceName: "Mac测试机"
    )
    let simRemote = DeviceTokenSnapshot(
        version: 1,
        deviceId: "win-b",
        deviceName: "Win测试机",
        platform: "Windows",
        updatedAt: Date().ISO8601Format(),
        files: ["conv-r1": remoteEntry],
        titles: ["conv-r1": "Remote Conv"],
        parents: [:]
    )

    let mergedAll = TokenStore.mergeDeviceData(
        localFiles: ["conv-l1": localEntry],
        localTitles: ["conv-l1": "Local Conv"],
        localParents: [:],
        remoteSnapshots: [simRemote],
        selfConfig: simCfg,
        selectedDeviceId: nil,
        localUpdatedAt: Date()
    )
    let previewAll = TokenStore.buildPreviewBundle(
        files: mergedAll.files,
        titles: mergedAll.titles,
        parents: mergedAll.parents,
        origins: mergedAll.originByRoot,
        devices: mergedAll.devices,
        selectedDeviceId: nil,
        selfDeviceName: simCfg.deviceName,
        updatedAt: Date()
    )
    assert(previewAll.scopeLabel == "全部 2 台设备", "Unexpected all scopeLabel: \(previewAll.scopeLabel)")
    assert(previewAll.today.totals.totalTokens == 6000 && previewAll.all.totals.totalTokens == 6000, "All-device totals mismatch")

    let mergedRemote = TokenStore.mergeDeviceData(
        localFiles: ["conv-l1": localEntry],
        localTitles: ["conv-l1": "Local Conv"],
        localParents: [:],
        remoteSnapshots: [simRemote],
        selfConfig: simCfg,
        selectedDeviceId: "win-b",
        localUpdatedAt: Date()
    )
    let previewRemote = TokenStore.buildPreviewBundle(
        files: mergedRemote.files,
        titles: mergedRemote.titles,
        parents: mergedRemote.parents,
        origins: mergedRemote.originByRoot,
        devices: mergedRemote.devices,
        selectedDeviceId: "win-b",
        selfDeviceName: simCfg.deviceName,
        updatedAt: Date()
    )
    assert(previewRemote.scopeLabel == "Win测试机", "Unexpected remote scopeLabel: \(previewRemote.scopeLabel)")
    assert(previewRemote.today.totals.totalTokens == 5000 && previewRemote.all.totals.totalTokens == 5000, "Remote-device totals mismatch")

    let mergedLocal = TokenStore.mergeDeviceData(
        localFiles: ["conv-l1": localEntry],
        localTitles: ["conv-l1": "Local Conv"],
        localParents: [:],
        remoteSnapshots: [simRemote],
        selfConfig: simCfg,
        selectedDeviceId: "mac-a",
        localUpdatedAt: Date()
    )
    let previewLocal = TokenStore.buildPreviewBundle(
        files: mergedLocal.files,
        titles: mergedLocal.titles,
        parents: mergedLocal.parents,
        origins: mergedLocal.originByRoot,
        devices: mergedLocal.devices,
        selectedDeviceId: "mac-a",
        selfDeviceName: simCfg.deviceName,
        updatedAt: Date()
    )
    assert(previewLocal.scopeLabel == "Mac测试机", "Unexpected local scopeLabel: \(previewLocal.scopeLabel)")
    assert(previewLocal.today.totals.totalTokens == 1000 && previewLocal.all.totals.totalTokens == 1000, "Local-device totals mismatch")

    // 无效设备 ID 回退不能清空本地数据（回归重入覆写 bug）
    let fallbackStore = TokenStore()
    _ = fallbackStore.exportLocalDeviceSnapshot(config: SyncConfigStore.loadOrCreate())
    let baselineAllCalls = fallbackStore.globalPreview.all.totals.calls
    fallbackStore.selectedDeviceId = "ghost-nonexistent-device"
    fallbackStore.reloadRemoteDeviceSnapshots()
    assert(fallbackStore.selectedDeviceId == nil, "Invalid selectedDeviceId should fall back to nil")
    assert(fallbackStore.globalPreview.all.totals.calls == baselineAllCalls, "Fallback wiped token counts: \(fallbackStore.globalPreview.all.totals.calls) vs \(baselineAllCalls)")

    // 7. 字节偏移增量扫描一致性 + 半截行保护 + 截断/inode替换/不可读回退回归
    let fm = FileManager.default
    let incRoot = fm.temporaryDirectory.appendingPathComponent("agydock-inc-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: incRoot) }
    let incBrain = incRoot.appendingPathComponent("brain", isDirectory: true)
    let incLogs = incBrain.appendingPathComponent("conv-inc-1/.system_generated/logs", isDirectory: true)
    try? fm.createDirectory(at: incLogs, withIntermediateDirectories: true)
    let incTranscript = incLogs.appendingPathComponent("transcript.jsonl")
    let incCache = incRoot.appendingPathComponent("token_cache.json")
    let fullCache = incRoot.appendingPathComponent("full_cache.json")
    let missingDB = incRoot.appendingPathComponent("missing.db")

    let isoTestParser = ISO8601DateFormatter()
    isoTestParser.formatOptions = [.withInternetDateTime]
    let testAnchorDate = isoTestParser.date(from: "2026-12-31T12:00:00Z") ?? Date()
    let expectedDay = todayFormatter.string(from: testAnchorDate)

    let chunk1 = """
    {"type":"USER_INPUT","created_at":"2026-12-31T12:00:00Z"}
    {"type":"PLANNER_RESPONSE","created_at":"2026-12-31T12:01:00Z","input_tokens":100,"cache_read_tokens":50,"output_tokens":20,"model":"gemini-3","tool_calls":[{"name":"read_file"}]}
    {"type":"SYSTEM_PING"}
    
    """
    try? chunk1.data(using: .utf8)?.write(to: incTranscript)
    let scan1 = TokenStore.performScan(forceFullRescan: false, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: incCache)
    assert(scan1.rescannedCount == 1, "Initial incremental test scan should parse 1 file")

    // 追加完整事件 + 一条未写完的半截 JSON 行
    let chunk2 = "{\"type\":\"CHECKPOINT\",\"created_at\":\"2026-12-31T12:02:00Z\",\"input_tokens\":40,\"cache_read_tokens\":10,\"output_tokens\":5}\n{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"2026-12-31T12:03:00Z\",\"input_tokens\":"
    if let h = try? FileHandle(forWritingTo: incTranscript) {
        _ = try? h.seekToEnd()
        if let d = chunk2.data(using: .utf8) { try? h.write(contentsOf: d) }
        try? h.close()
    }
    let scan2 = TokenStore.performScan(forceFullRescan: false, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: incCache)
    assert(scan2.files["conv-inc-1"]?.byDay[expectedDay]?.totals.inputTokens == 140, "Partial line should not be counted before completion")

    // 补全半截行并再追加一条事件，校验与全量重扫完全一致（含 activeIntervals）
    let chunk3 = "30,\"cache_read_tokens\":20,\"output_tokens\":10,\"model\":\"gemini-3\"}\n{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"2026-12-31T12:04:00Z\",\"input_tokens\":200,\"cache_read_tokens\":300,\"output_tokens\":50,\"model\":\"gemini-3\"}\n"
    if let h = try? FileHandle(forWritingTo: incTranscript) {
        _ = try? h.seekToEnd()
        if let d = chunk3.data(using: .utf8) { try? h.write(contentsOf: d) }
        try? h.close()
    }
    let scan3 = TokenStore.performScan(forceFullRescan: false, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: incCache)
    let fullScan = TokenStore.performScan(forceFullRescan: true, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: fullCache)
    assert(scan3.files["conv-inc-1"]?.byDay == fullScan.files["conv-inc-1"]?.byDay, "Incremental scan mismatch against full rescan")

    // 不同 inode（原子替换为一个更大文件）应触发全量重扫而非按旧偏移续读
    let replacedURL = incLogs.appendingPathComponent("transcript.replaced.tmp")
    let replacedContent = String(
        repeating: "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"2026-12-31T13:00:00Z\",\"input_tokens\":10,\"cache_read_tokens\":0,\"output_tokens\":1,\"model\":\"gemini-3\"}\n",
        count: 8
    )
    try? replacedContent.data(using: .utf8)?.write(to: replacedURL)
    _ = try? fm.replaceItemAt(incTranscript, withItemAt: replacedURL)
    let scanInode = TokenStore.performScan(forceFullRescan: false, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: incCache)
    assert(scanInode.files["conv-inc-1"]?.byDay[expectedDay]?.totals.inputTokens == 80, "Replaced file with new inode should trigger full rescan")
    assert(scanInode.files["conv-inc-1"]?.byDay[expectedDay]?.totals.calls == 8, "Replaced file call count mismatch")

    // 文件临时不可读（chmod 000）时不能以空结果/新大小覆盖旧缓存，恢复可读后追加事件应正确补扫
    if (try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: incTranscript.path)) != nil {
        let canReadAsCurrentUser = fm.isReadableFile(atPath: incTranscript.path)
        if !canReadAsCurrentUser {
            let scanLocked = TokenStore.performScan(forceFullRescan: false, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: incCache)
            assert(scanLocked.files["conv-inc-1"]?.byDay[expectedDay]?.totals.inputTokens == 80, "Unreadable transcript should preserve previous cached bucket")
        }
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: incTranscript.path)
        if let h = try? FileHandle(forWritingTo: incTranscript) {
            _ = try? h.seekToEnd()
            let extra = "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"2026-12-31T13:01:00Z\",\"input_tokens\":25,\"cache_read_tokens\":0,\"output_tokens\":2,\"model\":\"gemini-3\"}\n"
            if let d = extra.data(using: .utf8) { try? h.write(contentsOf: d) }
            try? h.close()
        }
        let scanUnlocked = TokenStore.performScan(forceFullRescan: false, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: incCache)
        assert(scanUnlocked.files["conv-inc-1"]?.byDay[expectedDay]?.totals.inputTokens == 105, "Recovered transcript should catch up missed events")
    }

    // 截断文件回退全量重扫校验
    let truncated = "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"2026-12-31T14:00:00Z\",\"input_tokens\":77,\"cache_read_tokens\":0,\"output_tokens\":3,\"model\":\"gemini-3\"}\n"
    try? truncated.data(using: .utf8)?.write(to: incTranscript)
    let scan4 = TokenStore.performScan(forceFullRescan: false, brainRootURL: incBrain, summaryDBURL: missingDB, cacheFileURL: incCache)
    assert(scan4.files["conv-inc-1"]?.byDay[expectedDay]?.totals.inputTokens == 77, "Truncated transcript should fall back to full rescan")
    assert(scan4.files["conv-inc-1"]?.byDay[expectedDay]?.totals.calls == 1, "Truncated transcript call count mismatch")

    // 8. 扫描完成回调与节流回调回归
    var throttledDone = false
    fallbackStore.refreshIfNeeded(minInterval: 3600) {
        throttledDone = true
    }
    assert(throttledDone, "Throttled refreshIfNeeded should invoke completion immediately")

    var refreshDone = false
    var coalescedDone = false
    fallbackStore.refresh(forceFullRescan: false) {
        refreshDone = true
    }
    fallbackStore.refreshIfNeeded(minInterval: 0) {
        coalescedDone = true
    }
    let waitDeadline = Date().addingTimeInterval(15)
    while (!refreshDone || !coalescedDone) && Date() < waitDeadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
    assert(refreshDone && coalescedDone, "Pending scan completions did not fire")

    // 9. 快照内容指纹对 updatedAt 脱敏且对数据变更敏感 + SyncUploadState 兼容性
    let tokSnap1 = DeviceTokenSnapshot(
        version: 1,
        deviceId: "mac-a",
        deviceName: "Mac A",
        platform: "macOS",
        updatedAt: "2026-12-31T08:00:00Z",
        files: ["conv-1": localEntry],
        titles: ["conv-1": "Test"],
        parents: [:]
    )
    var tokSnap2 = tokSnap1
    tokSnap2.updatedAt = "2026-12-31T09:00:00Z"
    var tokSnap3 = tokSnap1
    tokSnap3.files["conv-2"] = remoteEntry
    assert(SyncManager.tokenContentDigest(for: tokSnap1) == SyncManager.tokenContentDigest(for: tokSnap2), "Token digest should ignore updatedAt")
    assert(SyncManager.tokenContentDigest(for: tokSnap1) != SyncManager.tokenContentDigest(for: tokSnap3), "Token digest should change when files change")

    let todoItem = TodoItem(
        id: "t1",
        project: "p",
        title: "A",
        priority: .medium,
        completed: false,
        summary: "",
        checklist: [],
        notes: "",
        conversationId: "",
        conversationTitle: "",
        externalLinks: [],
        tags: [],
        createdAt: "2026-12-31T08:00:00Z",
        updatedAt: "2026-12-31T08:00:00Z"
    )
    let todoSnap1 = DeviceTodoSnapshot(
        version: 1,
        deviceId: "mac-a",
        deviceName: "Mac A",
        platform: "macOS",
        updatedAt: "2026-12-31T08:00:00Z",
        items: [todoItem],
        tombstones: [:]
    )
    var todoSnap2 = todoSnap1
    todoSnap2.updatedAt = "2026-12-31T09:00:00Z"
    var todoSnap3 = todoSnap1
    todoSnap3.tombstones["t2"] = "2026-12-31T09:00:00Z"
    assert(SyncManager.todoContentDigest(for: todoSnap1) == SyncManager.todoContentDigest(for: todoSnap2), "Todo digest should ignore updatedAt")
    assert(SyncManager.todoContentDigest(for: todoSnap1) != SyncManager.todoContentDigest(for: todoSnap3), "Todo digest should change when tombstones change")

    let legacyUploadJSON = Data("{\"remote\":\"gdrive:AgyDockSync\",\"tokenDigest\":\"abc\"}".utf8)
    let decodedLegacyUpload = try? JSONDecoder().decode(SyncUploadState.self, from: legacyUploadJSON)
    assert(decodedLegacyUpload?.remote == "gdrive:AgyDockSync" && decodedLegacyUpload?.deviceId == nil && decodedLegacyUpload?.tokenDigest == "abc", "Legacy SyncUploadState without deviceId should decode cleanly")
    testSync.syncIfNeeded(minInterval: 0)

    print("V2_VERIFICATION_PASSED version=\(AppMetadata.version)")
    return 0
}

@main
enum AgyDockEntry {
    static func main() {
        if CommandLine.arguments.contains("--verify-tokens") {
            TokenStore.runVerificationDump()
            return
        }
        if CommandLine.arguments.contains("--verify-v2") {
            exit(runV2Verification())
        }
        AppDelegate.migrateLegacyDefaultsIfNeeded()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}