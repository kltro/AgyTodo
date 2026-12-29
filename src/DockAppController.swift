import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class DockAppController: ObservableObject {
    static let capsuleDisplayModeKey = "AgyDockCapsuleDisplayMode"
    static let capsuleMetricKey = "AgyDockCapsuleMetric"
    static let capsuleShowTodoCountKey = "AgyDockCapsuleShowTodoCount"
    static let hoverPanelShowTodosKey = "AgyDockHoverPanelShowTodos"
    static let showDockIconKey = "AgyDockShowDockIcon"

    @Published var isMainWindowVisible: Bool = true
    @Published var capsuleDisplayMode: CapsuleDisplayMode {
        didSet {
            UserDefaults.standard.set(capsuleDisplayMode.rawValue, forKey: Self.capsuleDisplayModeKey)
            onCapsuleConfigChanged?()
        }
    }
    @Published var capsuleMetric: CapsuleTokenMetric {
        didSet {
            UserDefaults.standard.set(capsuleMetric.rawValue, forKey: Self.capsuleMetricKey)
            onCapsuleConfigChanged?()
        }
    }
    @Published var capsuleShowTodoCount: Bool {
        didSet {
            UserDefaults.standard.set(capsuleShowTodoCount, forKey: Self.capsuleShowTodoCountKey)
            onCapsuleConfigChanged?()
        }
    }
    @Published var hoverPanelShowTodos: Bool {
        didSet {
            UserDefaults.standard.set(hoverPanelShowTodos, forKey: Self.hoverPanelShowTodosKey)
        }
    }
    @Published var showDockIcon: Bool {
        didSet {
            UserDefaults.standard.set(showDockIcon, forKey: Self.showDockIconKey)
            onShowDockIconChanged?(showDockIcon)
        }
    }

    @Published var openSettingsRequestCount: Int = 0
    @Published var requestedSettingsTab: String? = nil
    @Published var hoverPanelSessionId: Int = 0

    @Published private(set) var launchAtLoginStatus: SMAppService.Status = .notRegistered
    @Published var launchAtLoginError: String? = nil

    var onSetMainWindowVisible: ((Bool, DockSection?, String?, Bool) -> Void)?
    var onShowDockIconChanged: ((Bool) -> Void)?
    var onCapsuleConfigChanged: (() -> Void)?
    var onQuitRequested: (() -> Void)?

    var isLaunchAtLoginEnabled: Bool {
        launchAtLoginStatus == .enabled
    }

    var launchAtLoginNeedsApproval: Bool {
        launchAtLoginStatus == .requiresApproval
    }

    var shouldShowCapsuleInStatusBar: Bool {
        switch capsuleDisplayMode {
        case .minimizedOnly:
            return !isMainWindowVisible
        case .always:
            return true
        case .hidden:
            return false
        }
    }

    init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Self.capsuleDisplayModeKey),
           let mode = CapsuleDisplayMode(rawValue: raw) {
            capsuleDisplayMode = mode
        } else {
            capsuleDisplayMode = .minimizedOnly
        }
        if let raw = defaults.string(forKey: Self.capsuleMetricKey),
           let metric = CapsuleTokenMetric(rawValue: raw) {
            capsuleMetric = metric
        } else {
            capsuleMetric = .todayTotal
        }
        if defaults.object(forKey: Self.capsuleShowTodoCountKey) != nil {
            capsuleShowTodoCount = defaults.bool(forKey: Self.capsuleShowTodoCountKey)
        } else {
            capsuleShowTodoCount = false
        }
        if defaults.object(forKey: Self.hoverPanelShowTodosKey) != nil {
            hoverPanelShowTodos = defaults.bool(forKey: Self.hoverPanelShowTodosKey)
        } else {
            hoverPanelShowTodos = true
        }
        if defaults.object(forKey: Self.showDockIconKey) != nil {
            showDockIcon = defaults.bool(forKey: Self.showDockIconKey)
        } else {
            showDockIcon = true
        }
        refreshLaunchAtLoginStatus()
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = SMAppService.mainApp.status
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status != .notRegistered {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            launchAtLoginError = "开机自启设置失败：\(error.localizedDescription)"
        }
        refreshLaunchAtLoginStatus()
    }

    func openSystemLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func setMainWindowVisible(
        _ visible: Bool,
        section: DockSection? = nil,
        settingsTab: String? = nil,
        forceActivate: Bool = false
    ) {
        onSetMainWindowVisible?(visible, section, settingsTab, forceActivate)
    }

    func requestOpenSettings(tab: String? = nil) {
        requestedSettingsTab = tab
        openSettingsRequestCount += 1
    }

    func resetCapsuleDefaults() {
        capsuleDisplayMode = .minimizedOnly
        capsuleMetric = .todayTotal
        capsuleShowTodoCount = false
        hoverPanelShowTodos = true
    }

    func quitApp() {
        onQuitRequested?()
    }
}
