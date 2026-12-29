import AppKit
import SwiftUI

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

            VStack(alignment: .leading, spacing: 10) {
                topBar
                desktopControlCard
                tokenPreviewCard
                if appController.hoverPanelShowTodos {
                    todoQuickCard
                }
                footerBar
            }
            .padding(12)
            .frame(width: 324)
            .background(
                ZStack {
                    HoverPopoverVisualBackground()
                    Color(nsColor: .windowBackgroundColor).opacity(0.68)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 6)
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
    }

    private var topBar: some View {
        HStack(spacing: 7) {
            BrandAppIconBadge(size: 20)

            Text("AgyDock")
                .dockFont(13, weight: .semibold, maxScale: 1.12)

            Text(tokenStore.globalPreview.scopeLabel)
                .dockFont(10, weight: .medium, maxScale: 1.10)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.primary.opacity(0.07))
                .clipShape(Capsule())

            Spacer(minLength: 4)

            if syncManager.config.enabled {
                Button {
                    syncManager.syncNow(force: true)
                } label: {
                    Group {
                        if syncManager.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.66)
                        } else {
                            Image(systemName: syncManager.lastSyncError != nil ? "exclamationmark.icloud" : "icloud.and.arrow.up.down")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(syncManager.lastSyncError != nil ? Color.orange : Color.accentColor)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(syncManager.isSyncing)
                .help(syncManager.lastSyncError ?? "立即与 Google Drive 同步（\(syncManager.lastSyncedText)）")
            }

            Button {
                let force = NSEvent.modifierFlags.contains(.option)
                tokenStore.refresh(forceFullRescan: force)
                if syncManager.config.enabled {
                    syncManager.syncNow(force: true)
                }
            } label: {
                Group {
                    if tokenStore.isScanning {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.66)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(tokenStore.isScanning)
            .help("刷新统计（按住 ⌥ 点击可强制全量重扫）")

            Button {
                onDismiss()
                appController.setMainWindowVisible(true, section: nil, settingsTab: nil)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("展开主浮窗")
        }
    }

    private var desktopControlCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: appController.isMainWindowVisible ? "macwindow" : "menubar.dock.rectangle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(appController.isMainWindowVisible ? Color.accentColor : Color.secondary)
                    Text("显示桌面浮窗")
                        .dockFont(11.5, weight: .medium, maxScale: 1.12)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { appController.isMainWindowVisible },
                    set: { show in
                        appController.setMainWindowVisible(show, section: nil, settingsTab: nil)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                Text("窗口层级")
                    .dockFont(11)
                    .foregroundStyle(.secondary)
                Spacer()
                DockPillPicker(
                    options: WindowMode.allCases,
                    selection: $todoStore.windowMode,
                    isVisuallyActive: true,
                    horizontalPadding: 8,
                    verticalPadding: 3,
                    fontSize: 10.5
                ) { $0.title }
            }
        }
        .dockCard(isActive: true, cornerRadius: 11, padding: 10)
    }

    private var tokenPreviewCard: some View {
        let snap = previewSnapshot
        let topModels = Array(snap.modelRows.prefix(3))
        let topSum = topModels.reduce(Int64(0)) { $0 + $1.totals.totalTokens }
        let otherTokens = max(Int64(0), snap.totals.totalTokens - topSum)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Token 预览")
                    .dockFont(11.5, weight: .semibold, maxScale: 1.12)

                DockPillPicker(
                    options: HoverTokenPreviewRange.allCases,
                    selection: $previewRange,
                    isVisuallyActive: true,
                    horizontalPadding: 7,
                    verticalPadding: 2.5,
                    fontSize: 10
                ) { $0.label }

                Spacer(minLength: 2)

                Button {
                    onDismiss()
                    appController.setMainWindowVisible(true, section: .token, settingsTab: nil)
                } label: {
                    HStack(spacing: 2) {
                        Text("详情")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .dockFont(10.5, weight: .medium, maxScale: 1.12)
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if tokenStore.isScanning && snap.totals.calls == 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                    Text("正在扫描本地对话记录…")
                        .dockFont(11)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(TokenFormat.chineseCompact(snap.totals.totalTokens))
                        .dockFont(22, weight: .bold, role: .rounded, maxScale: 1.12)
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    Text("总 Token")
                        .dockFont(10.5)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("命中 \(TokenFormat.percent(snap.totals.cacheHitRate))")
                        .dockFont(10, weight: .medium, role: .rounded, maxScale: 1.10)
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.15, green: 0.71, blue: 0.81))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.15, green: 0.71, blue: 0.81).opacity(0.14))
                        .clipShape(Capsule())
                }

                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(red: 0.24, green: 0.76, blue: 0.52))
                            .frame(width: 5, height: 5)
                        Text("净消耗 \(TokenFormat.chineseCompact(snap.totals.netTokens))")
                            .monospacedDigit()
                    }
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(red: 0.95, green: 0.60, blue: 0.29))
                            .frame(width: 5, height: 5)
                        Text("\(TokenFormat.exactInt(snap.totals.calls)) 次调用")
                            .monospacedDigit()
                    }
                    Spacer()
                    Text("\(snap.activeConversationCount) 会话")
                        .monospacedDigit()
                }
                .dockFont(10.5, role: .rounded, maxScale: 1.10)
                .foregroundStyle(.secondary)

                if snap.totals.totalTokens > 0 && !topModels.isEmpty {
                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        let denom = Double(max(Int64(1), snap.totals.totalTokens))
                        HStack(spacing: 1.5) {
                            ForEach(Array(topModels.enumerated()), id: \.element.id) { idx, row in
                                let frac = CGFloat(Double(row.totals.totalTokens) / denom)
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(ProjectStyle.chartColor(index: idx))
                                    .frame(width: max(4, (w - CGFloat(topModels.count) * 1.5) * frac))
                            }
                            if otherTokens > 0 {
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(Color.secondary.opacity(0.35))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .frame(height: 6)

                    HStack(spacing: 8) {
                        ForEach(Array(topModels.prefix(2).enumerated()), id: \.element.id) { idx, row in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(ProjectStyle.chartColor(index: idx))
                                    .frame(width: 5.5, height: 5.5)
                                Text("\(TokenFormat.compactModelName(row.model)) \(TokenFormat.sharePercent(row.share))")
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .dockFont(10, role: .rounded, maxScale: 1.10)
                    .foregroundStyle(.secondary)
                } else {
                    Text("当前周期暂无消耗记录")
                        .dockFont(10.5)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .dockCard(isActive: true, cornerRadius: 11, padding: 10)
    }

    private var todoQuickCard: some View {
        let todos = quickOpenTodos

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("待办速览")
                    .dockFont(11.5, weight: .semibold, maxScale: 1.12)
                Text("\(todoStore.openCount)")
                    .dockFont(10, weight: .semibold, role: .rounded, maxScale: 1.10)
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 0.5)
                    .background(Color.accentColor.opacity(0.16))
                    .clipShape(Capsule())

                Spacer()

                Button {
                    onDismiss()
                    appController.setMainWindowVisible(true, section: .todo, settingsTab: nil)
                } label: {
                    HStack(spacing: 2) {
                        Text("查看全部")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .dockFont(10.5, weight: .medium, maxScale: 1.12)
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if todos.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                    Text("所有待办已完成")
                        .dockFont(11)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            } else {
                ForEach(todos) { item in
                    HStack(spacing: 7) {
                        Button {
                            todoStore.toggleCompleted(id: item.id)
                        } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 13.5))
                                .foregroundStyle(item.priority.color)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("点击完成此待办")

                        Circle()
                            .fill(ProjectStyle.color(for: item.project))
                            .frame(width: 6, height: 6)

                        Text(item.title)
                            .dockFont(11, weight: .medium, maxScale: 1.10)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if item.priority != .none {
                            Text(item.priority.label)
                                .dockFont(9.5, weight: .semibold, maxScale: 1.08)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(item.priority.color.opacity(0.16))
                                .foregroundStyle(item.priority.color)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                    .padding(.vertical, 2)
                    .hoverRowHighlight(cornerRadius: 6)
                }
            }
        }
        .dockCard(isActive: true, cornerRadius: 11, padding: 10)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                if appController.launchAtLoginNeedsApproval {
                    onDismiss()
                    appController.openSystemLoginItemsSettings()
                } else {
                    appController.setLaunchAtLogin(!appController.isLaunchAtLoginEnabled)
                }
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(
                            appController.isLaunchAtLoginEnabled
                                ? Color.green
                                : (appController.launchAtLoginNeedsApproval ? Color.orange : Color.secondary.opacity(0.4))
                        )
                        .frame(width: 6, height: 6)
                    Text(appController.launchAtLoginNeedsApproval ? "需系统批准" : "开机自启")
                        .dockFont(10.5, weight: .medium, maxScale: 1.10)
                        .foregroundStyle(appController.isLaunchAtLoginEnabled ? Color.primary : Color.secondary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(appController.isLaunchAtLoginEnabled ? "点击关闭开机自动启动" : "点击开启开机自动启动")

            Spacer()

            Button {
                onDismiss()
                appController.setMainWindowVisible(true, section: nil, settingsTab: "capsule")
            } label: {
                Label("设置", systemImage: "gearshape")
                    .dockFont(10.5, weight: .medium, maxScale: 1.10)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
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
                    .dockFont(10.5, weight: .medium, maxScale: 1.10)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}
