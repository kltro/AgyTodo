import AppKit
import SwiftUI

struct TokenDashboardView: View {
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var todoStore: TodoStore

    @State private var expandedStatsDay: String? = nil
    @State private var expandedStatsModel: String? = nil
    @State private var showAllStatsModels = false
    @State private var selectedHeatmapDay: HeatmapDayCell? = nil
    @State private var selectedWeekBar: WeeklyTokenBar? = nil
    @State private var selectedAnalysisDay: StackedDayColumn? = nil
    @State private var expandedConvID: String? = nil
    @State private var showAllConversations = false
    @State private var weekExpansionOverrides: [String: Bool] = [:]
    @State private var selectedToolDayIndex: Int? = nil
    @State private var selectedMsgDayIndex: Int? = nil

    private let kpiColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    private var cardBg: Color {
        todoStore.isVisuallyActive
            ? Color(nsColor: .controlBackgroundColor).opacity(0.86)
            : Color.primary.opacity(0.06)
    }

    private var cardBorder: Color {
        Color.primary.opacity(todoStore.isVisuallyActive ? 0.12 : 0.08)
    }

    var body: some View {
        VStack(spacing: 0) {
            subTabBar
            if tokenStore.subTab == .stats {
                rangeTabsBar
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
                            statsPageContent
                        case .overview:
                            overviewHeroCard
                            tokenActivityCard
                            overviewModelsCard
                        case .analysis:
                            usageHistoryCard
                            chatRankingCard
                            weeklyUsageCard
                            toolActivityCard
                            messageActivityCard
                        }
                    }
                }
                .padding(12)
            }
            Divider().opacity(0.22)
            footerBar
        }
    }

    // MARK: - 顶部子页切换（概览 | 分析）

    private var subTabBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(TokenSubTab.allCases) { tab in
                    let isSelected = tokenStore.subTab == tab
                    Button {
                        tokenStore.subTab = tab
                    } label: {
                        Text(tab.label)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(todoStore.isVisuallyActive ? 0.14 : 0.20) : Color.clear)
                            )
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            Spacer(minLength: 4)

            if tokenStore.subTab != .stats {
                Text("使用统计")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: - 统计子页（今日 / 近 7 天 / 近 30 天 / 全部）

    private var rangeTabsBar: some View {
        HStack(spacing: 6) {
            ForEach(TokenRange.allCases) { range in
                let isSelected = tokenStore.selectedRange == range
                Button {
                    expandedStatsDay = nil
                    tokenStore.selectedRange = range
                } label: {
                    Text(range.label)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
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
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var statsPageContent: some View {
        if tokenStore.snapshot.totals.calls == 0 {
            VStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text("当前时间范围内暂无 Token 记录")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                if tokenStore.selectedRange != .all {
                    Button("查看全部历史") {
                        tokenStore.selectedRange = .all
                    }
                    .font(.system(size: 11.5))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 52)
        } else {
            statsKpiGrid
            statsDailyTrendCard
            statsModelBreakdownCard
            statsTopConversationsCard
        }
    }

    private var statsKpiGrid: some View {
        let t = tokenStore.snapshot.totals
        let netSub = "入 \(TokenFormat.chineseCompact(t.inputTokens)) · 出 \(TokenFormat.chineseCompact(t.outputTokens))"
        let cacheSub = "命中率 \(TokenFormat.percent(t.cacheHitRate))"
        let callSub = "覆盖 \(tokenStore.snapshot.activeConversationCount) 个会话"

        return LazyVGrid(columns: kpiColumns, spacing: 8) {
            statsKpiCard(
                title: "总 Token",
                value: TokenFormat.chineseCompact(t.totalTokens),
                subtitle: "含缓存读取",
                accent: Color(red: 0.31, green: 0.65, blue: 0.99),
                tooltip: "精确总数：\(TokenFormat.exact(t.totalTokens))"
            )
            statsKpiCard(
                title: "净消耗",
                value: TokenFormat.chineseCompact(t.netTokens),
                subtitle: netSub,
                accent: Color(red: 0.24, green: 0.76, blue: 0.52),
                tooltip: "新输入 \(TokenFormat.exact(t.inputTokens)) + 输出 \(TokenFormat.exact(t.outputTokens)) = \(TokenFormat.exact(t.netTokens))"
            )
            statsKpiCard(
                title: "缓存读取",
                value: TokenFormat.chineseCompact(t.cacheReadTokens),
                subtitle: cacheSub,
                accent: Color(red: 0.15, green: 0.71, blue: 0.81),
                tooltip: "精确缓存读取：\(TokenFormat.exact(t.cacheReadTokens))（命中率 \(TokenFormat.percent(t.cacheHitRate))）"
            )
            statsKpiCard(
                title: "调用次数",
                value: TokenFormat.exactInt(t.calls),
                subtitle: callSub,
                accent: Color(red: 0.95, green: 0.60, blue: 0.29),
                tooltip: "共调用 \(TokenFormat.exactInt(t.calls)) 次（本地共 \(tokenStore.snapshot.totalConversationCount) 个会话）"
            )
        }
    }

    private func statsKpiCard(
        title: String,
        value: String,
        subtitle: String,
        accent: Color,
        tooltip: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.5)
        )
        .help(tooltip)
    }

    private var statsDailyTrendCard: some View {
        let rows = Array(tokenStore.snapshot.dailyRows.prefix(14))
        let maxValue = max(
            Int64(1),
            rows.map { tokenStore.metricMode == .total ? $0.totals.totalTokens : $0.totals.netTokens }.max() ?? 1
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("每日趋势")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                HStack(spacing: 2) {
                    ForEach(TokenMetricMode.allCases) { mode in
                        let selected = tokenStore.metricMode == mode
                        Button {
                            tokenStore.metricMode = mode
                        } label: {
                            Text(mode.label)
                                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.accentColor.opacity(0.22) : Color.clear)
                                )
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }

            if rows.isEmpty {
                Text("暂无分日数据")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    ForEach(rows) { row in
                        let val = tokenStore.metricMode == .total ? row.totals.totalTokens : row.totals.netTokens
                        let ratio = Double(val) / Double(maxValue)
                        let isExpanded = expandedStatsDay == row.day

                        VStack(alignment: .leading, spacing: 5) {
                            Button {
                                expandedStatsDay = isExpanded ? nil : row.day
                            } label: {
                                HStack(spacing: 8) {
                                    Text(row.shortLabel)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 38, alignment: .leading)

                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                .fill(Color.primary.opacity(0.08))
                                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                .fill(
                                                    tokenStore.metricMode == .total
                                                        ? Color(red: 0.31, green: 0.65, blue: 0.99)
                                                        : Color(red: 0.24, green: 0.76, blue: 0.52)
                                                )
                                                .frame(width: max(3, geo.size.width * CGFloat(ratio)))
                                        }
                                    }
                                    .frame(height: 8)

                                    Text(TokenFormat.chineseCompact(val))
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .lineLimit(1)
                                        .frame(width: 56, alignment: .trailing)

                                    Text("\(TokenFormat.exactInt(row.totals.calls))次")
                                        .font(.system(size: 10, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, alignment: .trailing)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isExpanded {
                                exactDetailStrip(totals: row.totals, includeCalls: false)
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.5)
        )
    }

    private var statsModelBreakdownCard: some View {
        let allModels = tokenStore.snapshot.modelRows
        let displayed = showAllStatsModels ? allModels : Array(allModels.prefix(6))

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("模型分布")
                    .font(.system(size: 12, weight: .semibold))
                Text("(\(allModels.count))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                if allModels.count > 6 {
                    Button(showAllStatsModels ? "收起" : "展开全部") {
                        showAllStatsModels.toggle()
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 7) {
                ForEach(Array(displayed.enumerated()), id: \.element.id) { idx, row in
                    let color = ProjectStyle.color(for: row.model, index: idx)
                    let isExpanded = expandedStatsModel == row.model

                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            expandedStatsModel = isExpanded ? nil : row.model
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(color)
                                        .frame(width: 6.5, height: 6.5)
                                    Text(row.model)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    Text(TokenFormat.percent(row.share))
                                        .font(.system(size: 10, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 38, alignment: .trailing)
                                }

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.primary.opacity(0.08))
                                        Capsule()
                                            .fill(color.opacity(0.9))
                                            .frame(width: max(3, geo.size.width * CGFloat(row.share)))
                                    }
                                }
                                .frame(height: 4.5)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            exactDetailStrip(totals: row.totals, includeCalls: true)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.5)
        )
    }

    private var statsTopConversationsCard: some View {
        let items = tokenStore.snapshot.topConversations

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("消耗最高对话")
                    .font(.system(size: 12, weight: .semibold))
                Text("Top \(items.count)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if items.isEmpty {
                Text("暂无对话统计")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, row in
                        HStack(spacing: 7) {
                            Text("\(idx + 1)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, alignment: .center)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(row.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Color.accentColor)
                                    Text("净 \(TokenFormat.chineseCompact(row.totals.netTokens))")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                    Text("\(TokenFormat.exactInt(row.totals.calls)) 次")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                todoStore.jumpToConversation(
                                    conversationId: row.conversationId,
                                    conversationTitle: row.title
                                )
                            } label: {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(4.5)
                                    .background(Color.accentColor.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help("复制对话标题并切回 Antigravity：\(row.title)")
                        }
                        .padding(.vertical, 2)
                        .help("总计 \(TokenFormat.exact(row.totals.totalTokens)) | 入 \(TokenFormat.exact(row.totals.inputTokens)) | 缓存 \(TokenFormat.exact(row.totals.cacheReadTokens)) | 出 \(TokenFormat.exact(row.totals.outputTokens))")
                    }
                }
            }
        }
        .padding(10)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.5)
        )
    }

    private func exactDetailStrip(totals: TokenTotals, includeCalls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            if includeCalls {
                HStack {
                    Text("调用次数")
                    Spacer()
                    Text(TokenFormat.exactInt(totals.calls))
                }
            }
            HStack {
                Text("新输入")
                Spacer()
                Text(TokenFormat.exact(totals.inputTokens))
            }
            HStack {
                Text("缓存读取（\(TokenFormat.percent(totals.cacheHitRate))）")
                Spacer()
                Text(TokenFormat.exact(totals.cacheReadTokens))
            }
            HStack {
                Text("输出")
                Spacer()
                Text(TokenFormat.exact(totals.outputTokens))
            }
            HStack {
                Text("总计")
                    .fontWeight(.semibold)
                Spacer()
                Text(TokenFormat.exact(totals.totalTokens))
                    .fontWeight(.semibold)
            }
        }
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(7)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var loadingView: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("正在扫描本地对话 Token 记录…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    private var emptyView: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("暂未检测到本地 Token 记录")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }

    // MARK: - 概览子页

    private var overviewHeroCard: some View {
        let o = tokenStore.overview
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                heroMetricCell(
                    value: TokenFormat.chineseCompact(o.totalTokens),
                    label: "累计 Token 数",
                    tooltip: "精确总数：\(TokenFormat.exact(o.totalTokens))（\(TokenFormat.exactInt(o.totalCalls)) 次调用）"
                )
                verticalDivider
                heroMetricCell(
                    value: TokenFormat.chineseCompact(o.peakDayTokens),
                    label: "峰值 Token 数",
                    tooltip: o.peakDay.isEmpty ? "" : "峰值日期：\(o.peakDay)（\(TokenFormat.exact(o.peakDayTokens))）"
                )
                verticalDivider
                heroMetricCell(
                    value: TokenFormat.duration(o.longestActiveSeconds),
                    label: "最长聊天时长",
                    tooltip: o.longestConversationTitle.isEmpty ? "" : "对话：\(o.longestConversationTitle)"
                )
            }
            .padding(.vertical, 12)

            Divider().opacity(0.18).padding(.horizontal, 12)

            HStack(spacing: 0) {
                heroMetricCell(
                    value: "\(o.currentStreakDays) 天",
                    label: "当前连续天数",
                    tooltip: "连续活跃天数（按本机时区统计）"
                )
                verticalDivider
                heroMetricCell(
                    value: "\(o.longestStreakDays) 天",
                    label: "最长连续天数",
                    tooltip: "历史最长连续使用天数"
                )
                verticalDivider
                heroMetricCell(
                    value: TokenFormat.percent(o.cacheHitRate),
                    label: "缓存命中率",
                    tooltip: "缓存读取 \(TokenFormat.exact(o.cacheReadTokens)) / 总输入 \(TokenFormat.exact(o.inputTokens + o.cacheReadTokens))"
                )
            }
            .padding(.vertical, 12)
        }
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 0.6, height: 28)
    }

    private func heroMetricCell(value: String, label: String, tooltip: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
        .help(tooltip)
    }

    private var tokenActivityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Token 活动")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                HStack(spacing: 2) {
                    ForEach(TokenActivityViewMode.allCases) { mode in
                        let selected = tokenStore.activityMode == mode
                        Button {
                            tokenStore.activityMode = mode
                        } label: {
                            Text(mode.label)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.primary.opacity(todoStore.isVisuallyActive ? 0.16 : 0.22) : Color.clear)
                                )
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }

            switch tokenStore.activityMode {
            case .daily:
                heatmapView
            case .weekly:
                weeklyBarsView
            case .cumulative:
                cumulativeAreaView
            }
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private func heatmapColor(level: Int) -> Color {
        switch level {
        case 1: return Color(red: 0.12, green: 0.23, blue: 0.37) // #1E3A5F
        case 2: return Color(red: 0.18, green: 0.37, blue: 0.60) // #2D5F9A
        case 3: return Color(red: 0.31, green: 0.58, blue: 0.90) // #4E93E6
        case 4: return Color(red: 0.49, green: 0.75, blue: 1.00) // #7EC0FF
        default: return Color.primary.opacity(0.08)
        }
    }

    private var heatmapView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 3) {
                            ForEach(tokenStore.heatmapWeeks) { week in
                                VStack(spacing: 3) {
                                    ForEach(0..<7, id: \.self) { rowIdx in
                                        if let cell = week.cells[rowIdx] {
                                            let isSelected = selectedHeatmapDay?.day == cell.day
                                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                .fill(heatmapColor(level: cell.level))
                                                .frame(width: 11, height: 11)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                        .strokeBorder(isSelected ? Color.white : Color.clear, lineWidth: 1.2)
                                                )
                                                .onTapGesture {
                                                    selectedHeatmapDay = isSelected ? nil : cell
                                                }
                                                .help("\(cell.day)：\(TokenFormat.chineseCompact(cell.totals.totalTokens))（\(TokenFormat.exactInt(cell.totals.calls)) 次）")
                                        } else {
                                            Color.clear.frame(width: 11, height: 11)
                                        }
                                    }
                                }
                                .id(week.index)
                            }
                        }

                        // 月份标签行
                        HStack(spacing: 3) {
                            ForEach(tokenStore.heatmapWeeks) { week in
                                Group {
                                    if let label = week.monthLabel {
                                        Text(label)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: true, vertical: false)
                                    } else {
                                        Text("")
                                    }
                                }
                                .frame(width: 11, alignment: .leading)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear {
                    if let last = tokenStore.heatmapWeeks.last?.index {
                        proxy.scrollTo(last, anchor: .trailing)
                    }
                }
            }

            HStack(spacing: 4) {
                Spacer()
                Text("少")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { lvl in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(heatmapColor(level: lvl))
                        .frame(width: 8, height: 8)
                }
                Text("多")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }

            if let day = selectedHeatmapDay {
                compactDayDetailStrip(label: day.day, totals: day.totals)
            }
        }
    }

    private var weeklyBarsView: some View {
        let bars = tokenStore.weeklyBars
        let maxVal = max(Int64(1), bars.map(\.totals.totalTokens).max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let usableHeight = max(20, geo.size.height - 20)
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(bars) { bar in
                        let ratio = Double(bar.totals.totalTokens) / Double(maxVal)
                        let h = bar.totals.totalTokens > 0 ? max(5, usableHeight * CGFloat(ratio)) : 2
                        let selected = selectedWeekBar?.weekStart == bar.weekStart
                        VStack(spacing: 4) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(
                                    bar.totals.totalTokens > 0
                                        ? (selected ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color(red: 0.31, green: 0.58, blue: 0.90))
                                        : Color.primary.opacity(0.08)
                                )
                                .frame(height: h)
                            Text(bar.label)
                                .font(.system(size: 8.5, design: .rounded))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedWeekBar = selected ? nil : bar
                        }
                        .help("\(bar.weekStart) 当周：\(TokenFormat.chineseCompact(bar.totals.totalTokens))")
                    }
                }
            }
            .frame(height: 118)

            if let bar = selectedWeekBar {
                compactDayDetailStrip(label: "\(bar.label) 当周", totals: bar.totals)
            }
        }
    }

    private var cumulativeAreaView: some View {
        let points = tokenStore.cumulativePoints
        return VStack(alignment: .leading, spacing: 6) {
            if points.count < 2 {
                Text("累计曲线至少需要 2 天数据")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 24)
            } else {
                let maxVal = max(Int64(1), points.last?.cumulativeTokens ?? 1)
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let stepX = w / CGFloat(max(1, points.count - 1))

                    ZStack {
                        // 细参考线
                        VStack {
                            Divider().opacity(0.14)
                            Spacer()
                            Divider().opacity(0.14)
                            Spacer()
                            Divider().opacity(0.14)
                        }

                        // 面积填充
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: h))
                            for (idx, pt) in points.enumerated() {
                                let x = CGFloat(idx) * stepX
                                let y = h - CGFloat(Double(pt.cumulativeTokens) / Double(maxVal)) * (h - 6)
                                path.addLine(to: CGPoint(x: x, y: y))
                            }
                            path.addLine(to: CGPoint(x: w, y: h))
                            path.closeSubpath()
                        }
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.37, green: 0.66, blue: 1.0).opacity(0.38),
                                    Color(red: 0.37, green: 0.66, blue: 1.0).opacity(0.02),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        // 折线
                        Path { path in
                            for (idx, pt) in points.enumerated() {
                                let x = CGFloat(idx) * stepX
                                let y = h - CGFloat(Double(pt.cumulativeTokens) / Double(maxVal)) * (h - 6)
                                if idx == 0 {
                                    path.move(to: CGPoint(x: x, y: y))
                                } else {
                                    path.addLine(to: CGPoint(x: x, y: y))
                                }
                            }
                        }
                        .stroke(
                            Color(red: 0.49, green: 0.75, blue: 1.0),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .frame(height: 100)

                HStack {
                    Text(points.first?.shortLabel ?? "")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("累计 \(TokenFormat.chineseCompact(points.last?.cumulativeTokens ?? 0))")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(red: 0.49, green: 0.75, blue: 1.0))
                    Spacer()
                    Text(points.last?.shortLabel ?? "")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var overviewModelsCard: some View {
        let models = Array(tokenStore.overview.topModels.prefix(4))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("热门模型")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    tokenStore.subTab = .analysis
                } label: {
                    HStack(spacing: 3) {
                        Text("查看完整分析")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 7) {
                ForEach(Array(models.enumerated()), id: \.element.id) { idx, row in
                    let color = ProjectStyle.chartColor(index: idx)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(color)
                                .frame(width: 6.5, height: 6.5)
                            Text(row.model)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            Text(TokenFormat.sharePercent(row.share))
                                .font(.system(size: 10, design: .rounded))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(color.opacity(0.92))
                                    .frame(width: max(3, geo.size.width * CGFloat(row.share)))
                            }
                        }
                        .frame(height: 4)
                    }
                }
            }
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    // MARK: - 分析子页

    private var usageHistoryCard: some View {
        let snap = tokenStore.analysis
        let maxCol = max(Int64(1), snap.columns.map(\.totalTokens).max() ?? 1)

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("用量历史记录")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("查看本地 Antigravity 的 Token 用量与构成")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            // 控制栏 1：7 天 / 30 天 + 维度下拉
            HStack {
                HStack(spacing: 2) {
                    ForEach(TokenAnalysisWindow.allCases) { win in
                        let selected = tokenStore.analysisWindow == win
                        Button {
                            selectedAnalysisDay = nil
                            tokenStore.analysisWindow = win
                        } label: {
                            Text(win.label)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.primary.opacity(todoStore.isVisuallyActive ? 0.16 : 0.22) : Color.clear)
                                )
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())

                Spacer()

                Menu {
                    ForEach(TokenAnalysisDimension.allCases) { dim in
                        Button {
                            selectedAnalysisDay = nil
                            tokenStore.analysisDimension = dim
                        } label: {
                            HStack {
                                Text(dim.label)
                                if tokenStore.analysisDimension == dim {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(tokenStore.analysisDimension.label)
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            // 控制栏 2：日期范围 + 左右翻页
            HStack {
                Text("\(snap.startDateLabel) – \(snap.endDateLabel)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.88))

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        selectedAnalysisDay = nil
                        tokenStore.stepWindow(delta: 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("上一时间段")

                    Button {
                        selectedAnalysisDay = nil
                        tokenStore.stepWindow(delta: -1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(snap.canGoNext ? 0.06 : 0.03))
                            .foregroundStyle(snap.canGoNext ? Color.primary : Color.secondary.opacity(0.4))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!snap.canGoNext)
                    .help("下一时间段")
                }
            }

            // 堆叠柱状图
            VStack(spacing: 6) {
                GeometryReader { geo in
                    let chartH = geo.size.height
                    ZStack(alignment: .bottom) {
                        VStack {
                            Divider().opacity(0.12)
                            Spacer()
                            Divider().opacity(0.12)
                            Spacer()
                            Divider().opacity(0.12)
                            Spacer()
                            Divider().opacity(0.18)
                        }

                        HStack(alignment: .bottom, spacing: snap.columns.count > 14 ? 2.5 : 8) {
                            ForEach(snap.columns) { col in
                                let colRatio = Double(col.totalTokens) / Double(maxCol)
                                let totalH = col.totalTokens > 0 ? max(4, (chartH - 6) * CGFloat(colRatio)) : 0
                                let isSelected = selectedAnalysisDay?.day == col.day

                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    if !col.segments.isEmpty {
                                        VStack(spacing: 0) {
                                            ForEach(col.segments.reversed()) { seg in
                                                let segRatio = Double(seg.tokens) / Double(max(Int64(1), col.totalTokens))
                                                Rectangle()
                                                    .fill(ProjectStyle.chartColor(index: seg.colorIndex))
                                                    .frame(height: max(1.5, totalH * CGFloat(segRatio)))
                                            }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: snap.columns.count > 14 ? 2 : 4, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: snap.columns.count > 14 ? 2 : 4, style: .continuous)
                                                .strokeBorder(isSelected ? Color.white : Color.clear, lineWidth: 1.2)
                                        )
                                        .frame(maxWidth: snap.columns.count > 14 ? 12 : 24)
                                    } else {
                                        Color.clear.frame(height: 2)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if col.totalTokens > 0 {
                                        selectedAnalysisDay = isSelected ? nil : col
                                    }
                                }
                                .help("\(col.day)：\(TokenFormat.chineseCompact(col.totalTokens))（\(TokenFormat.exactInt(col.totals.calls)) 次）")
                            }
                        }
                    }
                }
                .frame(height: 132)

                // X 轴首/中/尾日期刻度
                if let first = snap.columns.first, let last = snap.columns.last {
                    let mid = snap.columns[snap.columns.count / 2]
                    HStack {
                        Text(first.shortLabel)
                        Spacer()
                        Text(mid.shortLabel)
                        Spacer()
                        Text(last.shortLabel)
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
            }

            if let sel = selectedAnalysisDay {
                compactDayDetailStrip(label: sel.day, totals: sel.totals)
            }

            // 2 列彩色竖线图例网格
            if !snap.legend.isEmpty {
                let cols = [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10),
                ]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 10) {
                    ForEach(snap.legend) { item in
                        HStack(alignment: .center, spacing: 7) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(ProjectStyle.chartColor(index: item.colorIndex))
                                .frame(width: 3, height: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.category)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(TokenFormat.sharePercent(item.share))
                                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                    Text(TokenFormat.chineseCompact(item.tokens))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help("\(item.category)：精确 \(TokenFormat.exact(item.tokens))")
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private var chatRankingCard: some View {
        let allRows = tokenStore.analysis.conversations
        let displayed = showAllConversations ? allRows : Array(allRows.prefix(5))

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("聊天用量排行")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("比较每个对话在当前区间的 Token 占比")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            if displayed.isEmpty {
                Text("当前时间范围内暂无对话记录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 14)
            } else {
                // 表头
                HStack(spacing: 6) {
                    Text("聊天")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("占比")
                        .frame(width: 44, alignment: .trailing)
                    Text("Token")
                        .frame(width: 56, alignment: .trailing)
                    Color.clear.frame(width: 24)
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.top, 2)

                Divider().opacity(0.18)

                VStack(spacing: 0) {
                    ForEach(displayed) { row in
                        let isExpanded = expandedConvID == row.conversationId
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Button {
                                    expandedConvID = isExpanded ? nil : row.conversationId
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 10)
                                        Text(row.title)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Text(TokenFormat.sharePercent(row.share))
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .trailing)

                                Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .frame(width: 56, alignment: .trailing)

                                Button {
                                    todoStore.jumpToConversation(
                                        conversationId: row.conversationId,
                                        conversationTitle: row.title
                                    )
                                } label: {
                                    Image(systemName: "arrow.up.forward.app")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 24, height: 22)
                                }
                                .buttonStyle(.plain)
                                .help("复制对话标题并切回 Antigravity：\(row.title)")
                            }
                            .padding(.vertical, 6)

                            if isExpanded {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text("新输入 / 缓存 / 输出")
                                        Spacer()
                                        Text("\(TokenFormat.chineseCompact(row.totals.inputTokens)) / \(TokenFormat.chineseCompact(row.totals.cacheReadTokens)) / \(TokenFormat.chineseCompact(row.totals.outputTokens))")
                                    }
                                    HStack {
                                        Text("调用次数 · 活跃时长")
                                        Spacer()
                                        Text("\(TokenFormat.exactInt(row.totals.calls)) 次 · \(TokenFormat.duration(row.activeSeconds))")
                                    }
                                    if !row.topModels.isEmpty {
                                        HStack {
                                            Text("主力模型")
                                            Spacer()
                                            Text(row.topModels[0].model)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                    }
                                }
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(7)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .padding(.bottom, 6)
                            }
                        }
                        Divider().opacity(0.12)
                    }
                }

                if allRows.count > 5 {
                    Button(showAllConversations ? "收起" : "显示更多（共 \(allRows.count)）") {
                        showAllConversations.toggle()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private func compactDayDetailStrip(label: String, totals: TokenTotals) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack {
                Text(label)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                Spacer()
                Text("总 \(TokenFormat.chineseCompact(totals.totalTokens)) · \(TokenFormat.exactInt(totals.calls)) 次")
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
            }
            Text("入 \(TokenFormat.exact(totals.inputTokens)) · 缓存 \(TokenFormat.exact(totals.cacheReadTokens))（\(TokenFormat.percent(totals.cacheHitRate))）· 出 \(TokenFormat.exact(totals.outputTokens))")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 10, design: .monospaced))
        .padding(7)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    // MARK: - 每周用量 / 工具活动 / 消息折线图

    private var weeklyUsageCard: some View {
        let groups = tokenStore.weeklyGroups
        return VStack(alignment: .leading, spacing: 8) {
            Text("每周用量")
                .font(.system(size: 13.5, weight: .semibold))

            // 表头
            HStack {
                Text("周期")
                Spacer()
                Text("Token 总量")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.top, 2)

            Divider().opacity(0.18)

            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { idx, group in
                    let hasData = group.totalTokens > 0
                    let defaultExpanded = (idx == 0 && hasData)
                    let isExpanded = weekExpansionOverrides[group.id] ?? defaultExpanded

                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            guard hasData else { return }
                            weekExpansionOverrides[group.id] = !isExpanded
                        } label: {
                            HStack(spacing: 6) {
                                Text(group.rangeLabel)
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(hasData ? .primary : .secondary)
                                if hasData {
                                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if hasData {
                                    Text(TokenFormat.chineseCompact(group.totalTokens))
                                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.primary)
                                } else {
                                    Text("暂无数据")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isExpanded && hasData {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(group.subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .padding(.bottom, 2)

                                ForEach(group.items) { item in
                                    HStack(spacing: 6) {
                                        Text(item.label)
                                            .font(.system(size: 11, design: item.id.hasPrefix("model-") ? .monospaced : .default))
                                            .foregroundStyle(.primary.opacity(0.88))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Text(TokenFormat.sharePercent(item.share))
                                            .font(.system(size: 11, design: .rounded))
                                            .foregroundStyle(.secondary)
                                        Text(TokenFormat.chineseCompact(item.tokens))
                                            .font(.system(size: 10.5, design: .rounded))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 58, alignment: .trailing)
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                            .padding(.bottom, 8)
                        }
                    }
                    Divider().opacity(0.14)
                }
            }
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private var toolActivityCard: some View {
        let snap = tokenStore.toolActivityChart
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("工具活动")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("查看一段时间内使用了哪些工具")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                windowPillSelector(selection: Binding(
                    get: { tokenStore.toolWindow },
                    set: {
                        selectedToolDayIndex = nil
                        tokenStore.toolWindow = $0
                    }
                ))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("工具调用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(TokenFormat.exactInt(snap.totalCount))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }

            MultiSeriesLineChartView(
                snapshot: snap,
                selectedIndex: $selectedToolDayIndex
            )
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private var messageActivityCard: some View {
        let snap = tokenStore.messageActivityChart
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("消息")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("跟踪一段时间内发送的提问与模型调用")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }

            HStack(spacing: 6) {
                windowPillSelector(selection: Binding(
                    get: { tokenStore.messageWindow },
                    set: {
                        selectedMsgDayIndex = nil
                        tokenStore.messageWindow = $0
                    }
                ))

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    ForEach(MessageChartDimension.allCases) { dim in
                        let selected = tokenStore.messageDimension == dim
                        Button {
                            selectedMsgDayIndex = nil
                            tokenStore.messageDimension = dim
                        } label: {
                            Text(dim.label)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.primary.opacity(todoStore.isVisuallyActive ? 0.16 : 0.22) : Color.clear)
                                )
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("消息与调用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(TokenFormat.exactInt(snap.totalCount))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(snap.subtitleCountText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            MultiSeriesLineChartView(
                snapshot: snap,
                selectedIndex: $selectedMsgDayIndex
            )
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private func windowPillSelector(selection: Binding<TokenAnalysisWindow>) -> some View {
        HStack(spacing: 2) {
            ForEach(TokenAnalysisWindow.allCases) { win in
                let selected = selection.wrappedValue == win
                Button {
                    selection.wrappedValue = win
                } label: {
                    Text(win.label)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(selected ? Color.primary.opacity(todoStore.isVisuallyActive ? 0.16 : 0.22) : Color.clear)
                        )
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06))
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - 底部状态条

    private var footerBar: some View {
        HStack(spacing: 8) {
            if tokenStore.isScanning {
                Text("正在增量扫描…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                Text("本地 \(tokenStore.overview.totalConversations) 会话 · \(tokenStore.lastUpdatedText)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                let text = tokenStore.buildSummaryText()
                todoStore.copyTextToClipboard(text, banner: "已复制 Token 使用统计汇总")
            } label: {
                Label("复制汇总", systemImage: "doc.on.doc")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(tokenStore.overview.totalCalls == 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct MultiSeriesLineChartView: View {
    let snapshot: MultiLineChartSnapshot
    @Binding var selectedIndex: Int?

    private var niceMaxY: Int {
        let rawMax = snapshot.series.flatMap(\.values).max() ?? 0
        guard rawMax > 0 else { return 3 }
        // 取整洁的 3 等分上界
        let stepBase = max(1, Int(ceil(Double(rawMax) / 3.0)))
        let mag = pow(10.0, floor(log10(Double(stepBase))))
        let norm = Double(stepBase) / mag
        let niceNorm: Double
        if norm <= 1.0 { niceNorm = 1.0 }
        else if norm <= 1.5 { niceNorm = 1.5 }
        else if norm <= 2.0 { niceNorm = 2.0 }
        else if norm <= 2.5 { niceNorm = 2.5 }
        else if norm <= 3.0 { niceNorm = 3.0 }
        else if norm <= 4.0 { niceNorm = 4.0 }
        else if norm <= 5.0 { niceNorm = 5.0 }
        else { niceNorm = 10.0 }
        let step = max(1, Int(ceil(niceNorm * mag)))
        return step * 3
    }

    var body: some View {
        let maxY = niceMaxY
        let count = snapshot.dayKeys.count

        VStack(alignment: .leading, spacing: 8) {
            if count == 0 || snapshot.series.isEmpty {
                Text("当前时间范围内暂无记录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
            } else {
                HStack(alignment: .top, spacing: 6) {
                    // 左侧 Y 轴 4 档刻度
                    VStack(alignment: .trailing) {
                        Text(TokenFormat.exactInt(maxY))
                        Spacer()
                        Text(TokenFormat.exactInt((maxY * 2) / 3))
                        Spacer()
                        Text(TokenFormat.exactInt(maxY / 3))
                        Spacer()
                        Text("0")
                    }
                    .font(.system(size: 9.5, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 118, alignment: .trailing)

                    // 折线绘图区
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        let stepX = count > 1 ? w / CGFloat(count - 1) : 0

                        ZStack(alignment: .topLeading) {
                            VStack {
                                Divider().opacity(0.12)
                                Spacer()
                                Divider().opacity(0.12)
                                Spacer()
                                Divider().opacity(0.12)
                                Spacer()
                                Divider().opacity(0.18)
                            }

                            ForEach(snapshot.series) { s in
                                Path { path in
                                    for (idx, val) in s.values.enumerated() {
                                        let x = count > 1 ? CGFloat(idx) * stepX : w / 2
                                        let ratio = Double(val) / Double(maxY)
                                        let y = h - CGFloat(ratio) * (h - 6)
                                        if idx == 0 {
                                            path.move(to: CGPoint(x: x, y: y))
                                        } else {
                                            path.addLine(to: CGPoint(x: x, y: y))
                                        }
                                    }
                                }
                                .stroke(
                                    ProjectStyle.chartColor(index: s.colorIndex),
                                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                                )
                            }

                            if let sel = selectedIndex, sel >= 0, sel < count {
                                let x = count > 1 ? CGFloat(sel) * stepX : w / 2
                                Path { p in
                                    p.move(to: CGPoint(x: x, y: 0))
                                    p.addLine(to: CGPoint(x: x, y: h))
                                }
                                .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                                ForEach(snapshot.series) { s in
                                    let val = sel < s.values.count ? s.values[sel] : 0
                                    let y = h - CGFloat(Double(val) / Double(maxY)) * (h - 6)
                                    Circle()
                                        .fill(ProjectStyle.chartColor(index: s.colorIndex))
                                        .frame(width: 6, height: 6)
                                        .overlay(Circle().stroke(Color.white, lineWidth: 1))
                                        .position(x: x, y: y)
                                }
                            }

                            // 按天透明点击热区
                            HStack(spacing: 0) {
                                ForEach(0..<count, id: \.self) { idx in
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            selectedIndex = (selectedIndex == idx) ? nil : idx
                                        }
                                }
                            }
                        }
                    }
                    .frame(height: 118)
                }

                // X 轴首/中/尾日期刻度
                if let first = snapshot.dayLabels.first, let last = snapshot.dayLabels.last {
                    let mid = snapshot.dayLabels[snapshot.dayLabels.count / 2]
                    HStack {
                        Text(first)
                        Spacer()
                        Text(mid)
                        Spacer()
                        Text(last)
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 40)
                }

                if let sel = selectedIndex, sel >= 0, sel < count {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(snapshot.dayKeys[sel])
                            .fontWeight(.semibold)
                            .foregroundStyle(.primary)
                        ForEach(snapshot.series) { s in
                            let val = sel < s.values.count ? s.values[sel] : 0
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(ProjectStyle.chartColor(index: s.colorIndex))
                                    .frame(width: 6, height: 6)
                                Text(s.label)
                                Spacer()
                                Text(TokenFormat.exactInt(val))
                            }
                        }
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(7)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                // 底部彩色圆点图例
                let cols = [
                    GridItem(.adaptive(minimum: 120), spacing: 8),
                ]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 5) {
                    ForEach(snapshot.series) { s in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(ProjectStyle.chartColor(index: s.colorIndex))
                                .frame(width: 6.5, height: 6.5)
                            Text(s.label)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.primary.opacity(0.86))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("(\(TokenFormat.exactInt(s.total)))")
                                .font(.system(size: 9.5, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .help("\(s.label)：\(TokenFormat.exactInt(s.total))")
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}
