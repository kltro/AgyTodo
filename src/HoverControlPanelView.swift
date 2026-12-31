import AppKit
import SwiftUI

private struct AlwaysActiveSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.18))
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    configuration.isOn ? Color.clear : Color.primary.opacity(0.16),
                                    lineWidth: 0.6
                                )
                        )
                    Circle()
                        .fill(Color.white)
                        .shadow(color: Color.black.opacity(0.24), radius: 1.2, x: 0, y: 0.5)
                        .frame(width: 15, height: 15)
                        .padding(2)
                }
                .frame(width: 34, height: 19)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isToggle)
        }
    }
}

private struct HoverToolbarIconButtonStyle: ButtonStyle {
    var restingBackground: Bool = false
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? Color.primary.opacity(0.14)
                            : (isHovered ? Color.primary.opacity(0.10) : (restingBackground ? Color.primary.opacity(0.06) : Color.clear))
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

private struct HoverPopoverVisualBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != .popover {
            nsView.material = .popover
        }
        if nsView.state != .active {
            nsView.state = .active
        }
    }
}

struct HoverControlPanelView: View {
    @ObservedObject var todoStore: TodoStore
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var syncManager: SyncManager
    @ObservedObject var appController: DockAppController
    var onDismiss: () -> Void
    var onContentSizeChanged: () -> Void

    @State private var previewRange: HoverTokenPreviewRange = .today
    @State private var showDevicePicker: Bool = false
    @State private var isScopeButtonHovered: Bool = false

    private var previewSnapshot: TokenSnapshot {
        tokenStore.globalPreview.snapshot(for: previewRange)
    }

    private var quickOpenTodos: [TodoItem] {
        let pool = todoStore.showRemoteTodos
            ? todoStore.items
            : todoStore.items.filter { todoStore.isLocalItem($0) }
        return pool
            .filter { !$0.completed }
            .sorted { a, b in
                if a.priority.sortOrder != b.priority.sortOrder {
                    return a.priority.sortOrder < b.priority.sortOrder
                }
                return a.id < b.id
            }
            .prefix(2)
            .map { $0 }
    }

    var body: some View {
        // 顶部保留 6pt 透明无缝桥接区，使光标从状态栏移入卡片时始终处于窗口内
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 6)

            VStack(alignment: .leading, spacing: 12) {
                topBar
                if showDevicePicker && tokenStore.availableDevices.count > 1 {
                    devicePickerCard
                }
                desktopControlCard
                tokenPreviewCard
                if appController.hoverPanelShowTodos {
                    todoQuickCard
                }
                footerBar
            }
            .padding(16)
            .frame(width: 376)
            .background(
                ZStack {
                    HoverPopoverVisualBackground()
                    Color(nsColor: .windowBackgroundColor).opacity(0.74)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 16, x: 0, y: 6)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
        .environment(\.dockFontScale, CGFloat(todoStore.fontScale))
        .environment(\.dockFontChoice, todoStore.fontChoice)
        .onChange(of: previewRange) { _, _ in
            onContentSizeChanged()
        }
        .onChange(of: appController.hoverPanelShowTodos) { _, _ in
            onContentSizeChanged()
        }
        .onChange(of: tokenStore.globalPreview) { _, _ in
            onContentSizeChanged()
        }
        .onChange(of: todoStore.openCount) { _, _ in
            onContentSizeChanged()
        }
        .onChange(of: todoStore.showRemoteTodos) { _, _ in
            onContentSizeChanged()
        }
        .onChange(of: showDevicePicker) { _, _ in
            onContentSizeChanged()
        }
        .onChange(of: appController.hoverPanelSessionId) { _, _ in
            showDevicePicker = false
        }
        .onChange(of: tokenStore.availableDevices.count) { _, count in
            if count <= 1 {
                showDevicePicker = false
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            BrandAppIconBadge(size: 22)

            Text("AgyDock")
                .dockFont(14, weight: .semibold, maxScale: 1.12)

            if tokenStore.availableDevices.count > 1 {
                Button {
                    showDevicePicker.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(tokenStore.globalPreview.scopeLabel)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: showDevicePicker ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .dockFont(10.5, weight: .medium, maxScale: 1.10)
                    .foregroundStyle(showDevicePicker ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        showDevicePicker
                            ? Color.accentColor.opacity(0.14)
                            : Color.primary.opacity(isScopeButtonHovered ? 0.11 : 0.07)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                showDevicePicker ? Color.accentColor.opacity(0.40) : Color.clear,
                                lineWidth: 0.7
                            )
                    )
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isScopeButtonHovered = hovering
                }
                .help("点击切换统计设备（当前：\(tokenStore.globalPreview.scopeLabel)）")
            } else {
                Text(tokenStore.globalPreview.scopeLabel)
                    .dockFont(10.5, weight: .medium, maxScale: 1.10)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
                    .help("当前统计范围：\(tokenStore.globalPreview.scopeLabel)")
            }

            Spacer(minLength: 6)

            if syncManager.config.enabled {
                Button {
                    syncManager.syncNow(force: true)
                } label: {
                    Group {
                        if syncManager.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.68)
                        } else {
                            Image(systemName: syncManager.lastSyncError != nil ? "exclamationmark.icloud" : "arrow.clockwise.icloud")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(syncManager.lastSyncError != nil ? Color.orange : Color.accentColor)
                        }
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(HoverToolbarIconButtonStyle())
                .disabled(syncManager.isSyncing)
                .help(syncManager.lastSyncError ?? "立即与 Google Drive 同步（\(syncManager.lastSyncedText)）")
            }

            Button {
                let force = NSEvent.modifierFlags.contains(.option)
                tokenStore.refresh(forceFullRescan: force) {
                    if syncManager.config.enabled {
                        syncManager.syncNow(force: true, refreshLocalTokensFirst: false)
                    }
                }
            } label: {
                Group {
                    if tokenStore.isScanning {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.68)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 26, height: 26)
            }
            .buttonStyle(HoverToolbarIconButtonStyle())
            .disabled(tokenStore.isScanning)
            .help("刷新统计（按住 ⌥ 点击可强制全量重扫）")

            Button {
                showDevicePicker = false
                onDismiss()
                appController.setMainWindowVisible(true, section: nil, settingsTab: nil, forceActivate: true)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(HoverToolbarIconButtonStyle(restingBackground: true))
            .help("展开主浮窗")
        }
    }

    private var devicePickerCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                tokenStore.selectedDeviceId = nil
                showDevicePicker = false
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(tokenStore.selectedDeviceId == nil ? Color.accentColor : Color.secondary)
                        .frame(width: 14)
                    Text("全部设备（合并汇总）")
                        .dockFont(11.5, weight: tokenStore.selectedDeviceId == nil ? .semibold : .medium, maxScale: 1.10)
                        .foregroundStyle(tokenStore.selectedDeviceId == nil ? Color.primary : Color.secondary)
                    Spacer(minLength: 4)
                    Text("\(tokenStore.availableDevices.count) 台")
                        .dockFont(10, role: .rounded, maxScale: 1.08)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if tokenStore.selectedDeviceId == nil {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 12)
                    } else {
                        Color.clear.frame(width: 12, height: 1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .hoverRowHighlight(cornerRadius: 7)

            Divider().opacity(0.14).padding(.horizontal, 4)

            if tokenStore.availableDevices.count > 5 {
                ScrollView {
                    devicePickerRows
                }
                .frame(maxHeight: 180)
            } else {
                devicePickerRows
            }
        }
        .dockCard(isActive: true, cornerRadius: 12, padding: 8)
    }

    private var devicePickerRows: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(tokenStore.availableDevices) { dev in
                let isSelected = tokenStore.selectedDeviceId == dev.id
                let isWin = dev.platform.lowercased().contains("win")
                Button {
                    tokenStore.selectedDeviceId = dev.id
                    showDevicePicker = false
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isWin ? "pc" : "desktopcomputer")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .frame(width: 14)
                        Text(dev.name)
                            .dockFont(11.5, weight: isSelected ? .semibold : .medium, maxScale: 1.10)
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(dev.isLocal ? "本机" : dev.platform)
                            .dockFont(9.5, weight: .medium, maxScale: 1.08)
                            .foregroundStyle(dev.isLocal ? Color.accentColor : Color.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(dev.isLocal ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.06))
                            .clipShape(Capsule())
                        Spacer(minLength: 4)
                        Text("\(dev.conversationCount) 会话")
                            .dockFont(10, role: .rounded, maxScale: 1.08)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 12)
                        } else {
                            Color.clear.frame(width: 12, height: 1)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .hoverRowHighlight(cornerRadius: 7)
            }
        }
    }

    private var desktopControlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: appController.isMainWindowVisible ? "macwindow" : "menubar.dock.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(appController.isMainWindowVisible ? Color.accentColor : Color.secondary)
                    Text("显示桌面浮窗")
                        .dockFont(12, weight: .medium, maxScale: 1.12)
                }
                if !appController.isMainWindowVisible {
                    Text("已收起")
                        .dockFont(10, weight: .medium, maxScale: 1.08)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { appController.isMainWindowVisible },
                    set: { show in
                        appController.setMainWindowVisible(show, section: nil, settingsTab: nil, forceActivate: false)
                    }
                ))
                .labelsHidden()
                .toggleStyle(AlwaysActiveSwitchStyle())
            }

            Divider().opacity(0.14)

            HStack(spacing: 8) {
                Text("窗口层级")
                    .dockFont(11.5)
                    .foregroundStyle(.secondary)
                Spacer()
                DockPillPicker(
                    options: WindowMode.allCases,
                    selection: $todoStore.windowMode,
                    isVisuallyActive: true,
                    horizontalPadding: 10,
                    verticalPadding: 4,
                    fontSize: 11
                ) { $0.title }
            }

            HStack(spacing: 8) {
                Text("通知栏胶囊")
                    .dockFont(11.5)
                    .foregroundStyle(.secondary)
                Spacer()
                DockPillPicker(
                    options: CapsuleDisplayMode.allCases,
                    selection: $appController.capsuleDisplayMode,
                    isVisuallyActive: true,
                    horizontalPadding: 10,
                    verticalPadding: 4,
                    fontSize: 11
                ) { $0.shortLabel }
            }
        }
        .dockCard(isActive: true, cornerRadius: 12, padding: 13)
    }

    private var tokenPreviewCard: some View {
        let snap = previewSnapshot
        let topModels = Array(snap.modelRows.prefix(3))
        let topSum = topModels.reduce(Int64(0)) { $0 + $1.totals.totalTokens }
        let otherTokens = max(Int64(0), snap.totals.totalTokens - topSum)
        let modelTooltip = buildModelBreakdownTooltip(snap: snap)

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("Token 预览")
                    .dockFont(12, weight: .semibold, maxScale: 1.12)

                DockPillPicker(
                    options: HoverTokenPreviewRange.allCases,
                    selection: $previewRange,
                    isVisuallyActive: true,
                    horizontalPadding: 9,
                    verticalPadding: 3.5,
                    fontSize: 10.5
                ) { $0.label }

                Spacer(minLength: 4)

                Button {
                    tokenStore.subTab = .stats
                    switch previewRange {
                    case .today: tokenStore.selectedRange = .today
                    case .last7Days: tokenStore.selectedRange = .last7Days
                    case .all: tokenStore.selectedRange = .all
                    }
                    onDismiss()
                    appController.setMainWindowVisible(true, section: .token, settingsTab: nil, forceActivate: true)
                } label: {
                    HStack(spacing: 2.5) {
                        Text("详情")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .dockFont(11, weight: .medium, maxScale: 1.12)
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if tokenStore.isScanning && snap.totals.calls == 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                    Text("正在扫描本地对话记录…")
                        .dockFont(11.5)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(TokenFormat.chineseCompact(snap.totals.totalTokens))
                        .dockFont(26, weight: .bold, role: .rounded, maxScale: 1.12)
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    Text("总 Token")
                        .dockFont(11)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("命中 \(TokenFormat.percent(snap.totals.cacheHitRate))")
                        .dockFont(10.5, weight: .medium, role: .rounded, maxScale: 1.10)
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.15, green: 0.71, blue: 0.81))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(red: 0.15, green: 0.71, blue: 0.81).opacity(0.14))
                        .clipShape(Capsule())
                }

                HStack(spacing: 12) {
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(Color(red: 0.24, green: 0.76, blue: 0.52))
                            .frame(width: 5.5, height: 5.5)
                        Text("净消耗 \(TokenFormat.chineseCompact(snap.totals.netTokens))")
                            .monospacedDigit()
                    }
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(Color(red: 0.95, green: 0.60, blue: 0.29))
                            .frame(width: 5.5, height: 5.5)
                        Text("\(TokenFormat.exactInt(snap.totals.calls)) 次调用")
                            .monospacedDigit()
                    }
                    Spacer()
                    Text("\(snap.activeConversationCount) 会话")
                        .monospacedDigit()
                }
                .dockFont(11, role: .rounded, maxScale: 1.10)
                .foregroundStyle(.secondary)

                if snap.totals.totalTokens > 0 && !topModels.isEmpty {
                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        let denom = Double(max(Int64(1), snap.totals.totalTokens))
                        HStack(spacing: 1.5) {
                            ForEach(Array(topModels.enumerated()), id: \.element.id) { idx, row in
                                let frac = CGFloat(Double(row.totals.totalTokens) / denom)
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(ProjectStyle.chartColor(index: idx))
                                    .frame(width: max(4, (w - CGFloat(topModels.count) * 1.5) * frac))
                            }
                            if otherTokens > 0 {
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(Color.secondary.opacity(0.35))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .frame(height: 7)
                    .help(modelTooltip)

                    HStack(spacing: 12) {
                        ForEach(Array(topModels.prefix(2).enumerated()), id: \.element.id) { idx, row in
                            HStack(spacing: 4.5) {
                                Circle()
                                    .fill(ProjectStyle.chartColor(index: idx))
                                    .frame(width: 6, height: 6)
                                Text("\(TokenFormat.compactModelName(row.model)) \(TokenFormat.sharePercent(row.share))")
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .dockFont(10.5, role: .rounded, maxScale: 1.10)
                    .foregroundStyle(.secondary)
                    .help(modelTooltip)
                } else {
                    Text("当前周期暂无消耗记录")
                        .dockFont(11)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .dockCard(isActive: true, cornerRadius: 12, padding: 13)
    }

    private var todoQuickCard: some View {
        let todos = quickOpenTodos

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("待办速览")
                    .dockFont(12, weight: .semibold, maxScale: 1.12)
                Text("\(todoStore.openCount)")
                    .dockFont(10.5, weight: .semibold, role: .rounded, maxScale: 1.10)
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.16))
                    .clipShape(Capsule())

                Spacer()

                Button {
                    onDismiss()
                    appController.setMainWindowVisible(true, section: .todo, settingsTab: nil, forceActivate: true)
                } label: {
                    HStack(spacing: 2.5) {
                        Text("查看全部")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .dockFont(11, weight: .medium, maxScale: 1.12)
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if todos.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.green)
                    Text("所有待办已完成")
                        .dockFont(11.5)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            } else {
                ForEach(todos) { item in
                    HStack(spacing: 8) {
                        Button {
                            todoStore.toggleCompleted(id: item.id)
                        } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 14))
                                .foregroundStyle(item.priority.color)
                                .frame(width: 19, height: 19)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("点击完成此待办")

                        Circle()
                            .fill(ProjectStyle.color(for: item.project))
                            .frame(width: 6, height: 6)

                        Button {
                            if let currentProj = todoStore.selectedProject, currentProj != item.project {
                                todoStore.selectedProject = item.project
                            }
                            onDismiss()
                            appController.setMainWindowVisible(true, section: .todo, settingsTab: nil, forceActivate: true)
                        } label: {
                            Text(item.title)
                                .dockFont(11.5, weight: .medium, maxScale: 1.10)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("打开主浮窗查看待办详情")

                        if item.priority != .none {
                            Text(item.priority.label)
                                .dockFont(10, weight: .semibold, maxScale: 1.08)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(item.priority.color.opacity(0.16))
                                .foregroundStyle(item.priority.color)
                                .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                        }

                        if !item.conversationId.isEmpty || !item.conversationTitle.isEmpty {
                            Button {
                                let devName = resolvedDeviceName(for: item)
                                onDismiss()
                                todoStore.jumpToConversation(item: item, resolvedDeviceName: devName)
                            } label: {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("复制来源对话标题并唤起 Antigravity")
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 4)
                    .hoverRowHighlight(cornerRadius: 7)
                }
            }
        }
        .dockCard(isActive: true, cornerRadius: 12, padding: 13)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                if appController.launchAtLoginNeedsApproval {
                    onDismiss()
                    appController.openSystemLoginItemsSettings()
                } else {
                    appController.setLaunchAtLogin(!appController.isLaunchAtLoginEnabled)
                    if appController.launchAtLoginError != nil {
                        onDismiss()
                        appController.setMainWindowVisible(true, section: nil, settingsTab: "general", forceActivate: true)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(
                            appController.isLaunchAtLoginEnabled
                                ? Color.green
                                : (appController.launchAtLoginNeedsApproval ? Color.orange : Color.secondary.opacity(0.4))
                        )
                        .frame(width: 6.5, height: 6.5)
                    Text(appController.launchAtLoginNeedsApproval ? "需系统批准" : "开机自启")
                        .dockFont(11, weight: .medium, maxScale: 1.10)
                        .foregroundStyle(appController.isLaunchAtLoginEnabled ? Color.primary : Color.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(appController.isLaunchAtLoginEnabled ? "点击关闭开机自动启动" : "点击开启开机自动启动")

            Spacer()

            Button {
                onDismiss()
                appController.setMainWindowVisible(true, section: nil, settingsTab: "capsule", forceActivate: true)
            } label: {
                Label("设置", systemImage: "gearshape")
                    .dockFont(11, weight: .medium, maxScale: 1.10)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                onDismiss()
                appController.quitApp()
            } label: {
                Label("退出", systemImage: "power")
                    .dockFont(11, weight: .medium, maxScale: 1.10)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }

    private func resolvedDeviceName(for item: TodoItem) -> String {
        let devId = item.sourceDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !devId.isEmpty {
            if devId == syncManager.config.deviceId, !syncManager.config.deviceName.isEmpty {
                return syncManager.config.deviceName
            }
            if let dev = tokenStore.availableDevices.first(where: { $0.id == devId }), !dev.name.isEmpty {
                return dev.name
            }
        }
        return item.sourceDeviceName
    }

    private func buildModelBreakdownTooltip(snap: TokenSnapshot) -> String {
        guard !snap.modelRows.isEmpty else { return "" }
        let top = snap.modelRows.prefix(5)
        var lines = top.map { row in
            "\(TokenFormat.compactModelName(row.model))：\(TokenFormat.chineseCompact(row.totals.totalTokens))（\(TokenFormat.sharePercent(row.share))）"
        }
        if snap.modelRows.count > 5 {
            lines.append("其余 \(snap.modelRows.count - 5) 个模型")
        }
        return lines.joined(separator: "\n")
    }
}
