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
    private var window: DockWindow?
    private var statusItem: NSStatusItem?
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
        NSApp.setActivationPolicy(.accessory)
        syncManager.bind(todoStore: store, tokenStore: tokenStore)
        setupStatusItem()
        setupWindow()
        store.onCountChanged = { [weak self] count in
            self?.updateStatusItemTitle(count: count)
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
        updateStatusItemTitle(count: store.openCount)
        showWindow(activateApp: store.windowMode != .desktop)
        isWindowReady = true
        if syncManager.config.enabled {
            syncManager.syncIfNeeded(minInterval: 0)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(activateApp: true)
        return true
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "AgyDock")
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    private func updateStatusItemTitle(count: Int) {
        DispatchQueue.main.async { [weak self] in
            self?.statusItem?.button?.title = " \(count)"
        }
    }

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            toggleWindow()
            return
        }
        if event.type == .rightMouseUp {
            showStatusMenu()
        } else {
            toggleWindow()
        }
    }

    private func showStatusMenu() {
        let menu = NSMenu()
        let toggleTitle = (window?.isVisible == true) ? "隐藏 AgyDock 浮窗" : "显示 AgyDock 浮窗"
        menu.addItem(NSMenuItem(title: toggleTitle, action: #selector(menuToggleWindow), keyEquivalent: ""))
        menu.addItem(.separator())

        let todoItem = NSMenuItem(title: "切换到：待办", action: #selector(menuSelectSection(_:)), keyEquivalent: "")
        todoItem.representedObject = DockSection.todo.rawValue
        todoItem.state = (store.activeSection == .todo) ? .on : .off
        menu.addItem(todoItem)

        let tokenItem = NSMenuItem(title: "切换到：Token 统计", action: #selector(menuSelectSection(_:)), keyEquivalent: "")
        tokenItem.representedObject = DockSection.token.rawValue
        tokenItem.state = (store.activeSection == .token) ? .on : .off
        menu.addItem(tokenItem)

        menu.addItem(.separator())

        for mode in WindowMode.allCases {
            let item = NSMenuItem(title: "窗口模式：\(mode.title)", action: #selector(menuSelectMode(_:)), keyEquivalent: "")
            item.representedObject = mode.rawValue
            item.state = (mode == store.windowMode) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let syncTitle = syncManager.isSyncing ? "正在云同步…" : "立即云同步 (Google Drive)"
        let syncItem = NSMenuItem(title: syncTitle, action: #selector(menuSyncNow), keyEquivalent: "")
        syncItem.isEnabled = !syncManager.isSyncing
        menu.addItem(syncItem)
        let remoteTodoItem = NSMenuItem(title: "待办页显示其他设备待办", action: #selector(menuToggleShowRemoteTodos), keyEquivalent: "")
        remoteTodoItem.state = store.showRemoteTodos ? .on : .off
        menu.addItem(remoteTodoItem)
        menu.addItem(NSMenuItem(title: "重置外观设置（透明度 / 字号 / 字体）", action: #selector(menuResetOpacity), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "打开数据目录 (~/.gemini/todo)", action: #selector(menuOpenDataDir), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 AgyDock", action: #selector(menuQuit), keyEquivalent: "q"))

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuToggleWindow() {
        toggleWindow()
    }

    @objc private func menuSelectSection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let section = DockSection(rawValue: raw) else { return }
        store.activeSection = section
        if section == .token {
            tokenStore.refreshIfNeeded()
        }
        syncManager.syncIfNeeded()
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

    @objc private func menuResetOpacity() {
        store.resetAppearanceDefaults()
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
            onMinimize: { [weak self] in
                self?.window?.orderOut(nil)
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
            tokenStore.refreshIfNeeded()
        }
        syncManager.syncIfNeeded()
    }

    func windowDidResignKey(_ notification: Notification) {
        isWindowFocused = false
        updateWindowOpacity(animated: true)
    }

    private func toggleWindow() {
        guard let win = window else { return }
        if win.isVisible {
            win.orderOut(nil)
        } else {
            showWindow(activateApp: true)
        }
    }

    private func showWindow(activateApp: Bool) {
        guard let win = window else { return }
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
        } else {
            win.orderFrontRegardless()
        }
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
        if store.windowMode != .desktop {
            saveFrame()
        }
    }

    private func saveFrame() {
        guard isWindowReady, let frame = window?.frame else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameDefaultsKey)
    }
}

@main
enum AgyDockEntry {
    static func main() {
        if CommandLine.arguments.contains("--verify-tokens") {
            TokenStore.runVerificationDump()
            return
        }
        AppDelegate.migrateLegacyDefaultsIfNeeded()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
