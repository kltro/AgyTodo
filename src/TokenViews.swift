import SwiftUI

struct TokenDashboardView: View {
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var todoStore: TodoStore
    @ObservedObject var syncManager: SyncManager
    @State private var hoveredSubTab: TokenSubTab? = nil

    var body: some View {
        VStack(spacing: 0) {
            subTabBar
            if tokenStore.subTab == .stats {
                rangeTabsBar
            }
            if let err = tokenStore.lastError, !err.isEmpty {
                errorBanner(err)
            }
            Divider().opacity(0.22)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if tokenStore.isScanning && tokenStore.overview.totalCalls == 0 {
                        loadingView
                    } else if tokenStore.overview.totalCalls == 0 {
                        emptyView
                    } else {
                        switch tokenStore.subTab {
                        case .stats:
                            TokenStatsView(tokenStore: tokenStore, todoStore: todoStore)
                        case .overview:
                            TokenOverviewView(tokenStore: tokenStore, todoStore: todoStore)
                        case .analysis:
                            TokenAnalysisView(tokenStore: tokenStore, todoStore: todoStore)
                        }
                    }
                }
                .padding(12)
            }
            Divider().opacity(0.22)
            footerBar
        }
    }

    // MARK: - 顶部子页切换（统计 | 概览 | 分析）

    private var subTabBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(TokenSubTab.allCases) { tab in
                    let isSelected = tokenStore.subTab == tab
                    let isHovered = hoveredSubTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            tokenStore.subTab = tab
                        }
                        tokenStore.refreshIfNeeded()
                    } label: {
                        Text(tab.label)
                            .dockFont(11.5, weight: isSelected ? .semibold : .medium, maxScale: 1.15)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? Color.primary.opacity(todoStore.isVisuallyActive ? 0.14 : 0.20)
                                            : (isHovered ? Color.primary.opacity(0.07) : Color.clear)
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .onHover { isOver in
                        hoveredSubTab = isOver ? tab : (hoveredSubTab == tab ? nil : hoveredSubTab)
                    }
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            Spacer(minLength: 4)

            if tokenStore.availableDevices.count > 1 {
                deviceFilterMenu
            } else if tokenStore.subTab == .stats, !tokenStore.snapshot.dailyRows.isEmpty {
                Text("\(tokenStore.snapshot.dailyRows.count) 天有记录")
                    .dockFont(10.5, weight: .medium, role: .rounded, maxScale: 1.12)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else if tokenStore.subTab != .stats, tokenStore.overview.totalCalls > 0 {
                Text("\(TokenFormat.exactInt(tokenStore.overview.totalCalls)) 次调用")
                    .dockFont(10.5, weight: .medium, role: .rounded, maxScale: 1.12)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var deviceFilterMenu: some View {
        let selectedName: String = {
            if let sel = tokenStore.selectedDeviceId,
               let dev = tokenStore.availableDevices.first(where: { $0.id == sel }) {
                return dev.name
            }
            return "全部设备 (\(tokenStore.availableDevices.count))"
        }()

        return Menu {
            Button {
                tokenStore.selectedDeviceId = nil
            } label: {
                HStack {
                    Text("全部设备（合并汇总）")
                    if tokenStore.selectedDeviceId == nil {
                        Image(systemName: "checkmark")
                    }
                }
            }
            Divider()
            ForEach(tokenStore.availableDevices) { dev in
                Button {
                    tokenStore.selectedDeviceId = dev.id
                } label: {
                    HStack {
                        Text(dev.isLocal ? "\(dev.name)（本机）" : "\(dev.name)（\(dev.platform)）")
                        if tokenStore.selectedDeviceId == dev.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tokenStore.selectedDeviceId == nil ? Color.accentColor : Color.secondary)
                Text(selectedName)
                    .dockFont(10.5, weight: .medium, role: .rounded, maxScale: 1.12)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
            )
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - 统计子页筛选（今日 / 近 7 天 / 近 30 天 / 全部）

    private var rangeTabsBar: some View {
        HStack(spacing: 6) {
            ForEach(TokenRange.allCases) { range in
                let isSelected = tokenStore.selectedRange == range
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        tokenStore.selectedRange = range
                    }
                } label: {
                    Text(range.label)
                        .dockFont(11.5, weight: isSelected ? .semibold : .medium, maxScale: 1.15)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.8)
                        )
                        .contentShape(Capsule())
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text(message)
                .dockFont(11)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                tokenStore.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var loadingView: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("正在扫描本地对话 Token 记录…")
                .dockFont(12)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    private var emptyView: some View {
        let isRemoteDeviceSelected: Bool = {
            guard let sel = tokenStore.selectedDeviceId,
                  let dev = tokenStore.availableDevices.first(where: { $0.id == sel }) else {
                return false
            }
            return !dev.isLocal
        }()

        return VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(isRemoteDeviceSelected ? "该设备暂无 Token 记录" : "暂未检测到本地 Token 记录")
                .dockFont(12.5)
                .foregroundStyle(.secondary)
            if let err = tokenStore.lastError, !err.isEmpty {
                Text(err)
                    .dockFont(11)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }

    // MARK: - 底部状态条

    private var footerBar: some View {
        HStack(spacing: 8) {
            if tokenStore.isScanning || syncManager.isSyncing {
                Text(syncManager.isSyncing ? "正在云同步…" : "正在增量扫描…")
                    .dockFont(10.5)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(tokenStore.scopeBadgeText) · \(tokenStore.lastUpdatedText)")
                    .dockFont(10.5)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if syncManager.config.enabled {
                Button {
                    syncManager.syncNow(force: true)
                } label: {
                    Image(systemName: syncManager.lastSyncError != nil ? "exclamationmark.icloud" : "icloud.and.arrow.up.down")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(syncManager.lastSyncError != nil ? Color.orange : Color.accentColor)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(syncManager.isSyncing)
                .help(syncManager.lastSyncError ?? "立即与 Google Drive 同步（\(syncManager.lastSyncedText)）")
            }

            Button {
                let text = tokenStore.buildSummaryText()
                todoStore.copyTextToClipboard(text, banner: "已复制 Token 使用统计汇总")
            } label: {
                Label("复制汇总", systemImage: "doc.on.doc")
                    .dockFont(10.5, weight: .medium, maxScale: 1.12)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(tokenStore.overview.totalCalls == 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
