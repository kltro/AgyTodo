import SwiftUI

struct TokenAnalysisView: View {
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var todoStore: TodoStore

    @State private var selectedAnalysisDayKey: String? = nil
    @State private var expandedConvID: String? = nil
    @State private var showAllConversations = false
    @State private var weekExpansionOverrides: [String: Bool] = [:]
    @State private var selectedToolDayKey: String? = nil
    @State private var selectedMsgDayKey: String? = nil

    private var selectedAnalysisColumn: StackedDayColumn? {
        guard let key = selectedAnalysisDayKey else { return nil }
        return tokenStore.analysis.columns.first(where: { $0.day == key })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            usageHistoryCard
            chatRankingCard
            weeklyUsageCard
            toolActivityCard
            messageActivityCard
        }
    }

    // MARK: - 用量历史记录

    private var usageHistoryCard: some View {
        let snap = tokenStore.analysis
        let maxCol = max(Int64(1), snap.columns.map(\.totalTokens).max() ?? 1)
        let hasSelection = selectedAnalysisDayKey != nil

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
                DockPillPicker(
                    options: TokenAnalysisWindow.allCases,
                    selection: Binding(
                        get: { tokenStore.analysisWindow },
                        set: {
                            selectedAnalysisDayKey = nil
                            tokenStore.analysisWindow = $0
                        }
                    ),
                    isVisuallyActive: todoStore.isVisuallyActive,
                    horizontalPadding: 9,
                    verticalPadding: 3.5,
                    fontSize: 11
                ) { $0.label }

                Spacer()

                Menu {
                    ForEach(TokenAnalysisDimension.allCases) { dim in
                        Button {
                            selectedAnalysisDayKey = nil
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
                        selectedAnalysisDayKey = nil
                        tokenStore.stepWindow(delta: 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(snap.canGoPrev ? 0.06 : 0.03))
                            .foregroundStyle(snap.canGoPrev ? Color.primary : Color.secondary.opacity(0.4))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!snap.canGoPrev)
                    .help("上一时间段")

                    Button {
                        selectedAnalysisDayKey = nil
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
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .trailing) {
                        Text(TokenFormat.chineseCompact(maxCol))
                        Spacer()
                        Text(TokenFormat.chineseCompact(maxCol / 2))
                        Spacer()
                        Text("0")
                    }
                    .font(.system(size: 9, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.secondary)
                    .frame(width: 42, height: 136, alignment: .trailing)

                    GeometryReader { geo in
                        let chartH = geo.size.height
                        let verticalInset: CGFloat = 4
                        let usableH = max(12, chartH - verticalInset * 2)

                        ZStack(alignment: .bottom) {
                            VStack {
                                Divider().opacity(0.12)
                                Spacer()
                                Divider().opacity(0.12)
                                Spacer()
                                Divider().opacity(0.18)
                            }
                            .padding(.vertical, verticalInset)

                            HStack(alignment: .bottom, spacing: snap.columns.count > 14 ? 2.5 : 8) {
                                ForEach(snap.columns) { col in
                                    let colRatio = Double(col.totalTokens) / Double(maxCol)
                                    let totalH = col.totalTokens > 0 ? max(4, usableH * CGFloat(colRatio)) : 0
                                    let isSelected = selectedAnalysisDayKey == col.day
                                    let heights = segmentHeights(for: col, totalHeight: totalH)

                                    VStack(spacing: 0) {
                                        Spacer(minLength: 0)
                                        if !col.segments.isEmpty {
                                            VStack(spacing: 0) {
                                                ForEach(Array(col.segments.reversed().enumerated()), id: \.element.id) { idx, seg in
                                                    let revIdx = col.segments.count - 1 - idx
                                                    Rectangle()
                                                        .fill(ProjectStyle.chartColor(index: seg.colorIndex))
                                                        .frame(height: heights[revIdx])
                                                }
                                            }
                                            .clipShape(RoundedRectangle(cornerRadius: snap.columns.count > 14 ? 2 : 4, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: snap.columns.count > 14 ? 2 : 4, style: .continuous)
                                                    .strokeBorder(isSelected ? Color.white : Color.clear, lineWidth: 1.2)
                                            )
                                            .opacity(hasSelection && !isSelected ? 0.45 : 1.0)
                                            .frame(maxWidth: snap.columns.count > 14 ? 12 : 24)
                                        } else {
                                            Color.clear.frame(height: 2)
                                        }
                                    }
                                    .padding(.bottom, verticalInset)
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if col.totalTokens > 0 {
                                            selectedAnalysisDayKey = isSelected ? nil : col.day
                                        }
                                    }
                                    .help("\(col.day)：\(TokenFormat.chineseCompact(col.totalTokens))（\(TokenFormat.exactInt(col.totals.calls)) 次）")
                                }
                            }
                        }
                    }
                    .frame(height: 136)
                }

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
                    .padding(.leading, 48)
                }
            }

            if let sel = selectedAnalysisColumn {
                CompactDayDetailStrip(label: sel.day, totals: sel.totals)
            }

            // 2 列彩色竖线图例网格
            if !snap.legend.isEmpty {
                let cols = [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10),
                ]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 10) {
                    ForEach(snap.legend) { item in
                        let displayCategory = tokenStore.analysisDimension == .model
                            ? TokenFormat.compactModelName(item.category)
                            : item.category
                        HStack(alignment: .center, spacing: 7) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(ProjectStyle.chartColor(index: item.colorIndex))
                                .frame(width: 3, height: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(displayCategory)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(TokenFormat.sharePercent(item.share))
                                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                    Text(TokenFormat.chineseCompact(item.tokens))
                                        .font(.system(size: 10))
                                        .monospacedDigit()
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
        .dockCard(isActive: todoStore.isVisuallyActive)
    }

    private func segmentHeights(for col: StackedDayColumn, totalHeight: CGFloat) -> [CGFloat] {
        guard !col.segments.isEmpty, totalHeight > 0 else { return [] }
        let total = max(Int64(1), col.totalTokens)
        return col.segments.map { seg in
            totalHeight * CGFloat(Double(seg.tokens) / Double(total))
        }
    }

    // MARK: - 聊天用量排行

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
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        expandedConvID = isExpanded ? nil : row.conversationId
                                    }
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
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .trailing)

                                Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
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
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                            .hoverRowHighlight()

                            if isExpanded {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text("新输入 / 缓存 / 输出")
                                        Spacer()
                                        Text("\(TokenFormat.chineseCompact(row.totals.inputTokens)) / \(TokenFormat.chineseCompact(row.totals.cacheReadTokens)) / \(TokenFormat.chineseCompact(row.totals.outputTokens))")
                                            .monospacedDigit()
                                    }
                                    HStack {
                                        Text("区间调用 · 活跃时长")
                                        Spacer()
                                        Text("\(TokenFormat.exactInt(row.totals.calls)) 次 · \(TokenFormat.duration(row.activeSeconds))")
                                            .monospacedDigit()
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
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showAllConversations.toggle()
                        }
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
        .dockCard(isActive: todoStore.isVisuallyActive)
    }

    // MARK: - 每周用量

    private var weeklyUsageCard: some View {
        let groups = tokenStore.weeklyGroups
        return VStack(alignment: .leading, spacing: 8) {
            Text("每周用量")
                .font(.system(size: 13.5, weight: .semibold))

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
                            withAnimation(.easeInOut(duration: 0.16)) {
                                weekExpansionOverrides[group.id] = !isExpanded
                            }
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
                                        .monospacedDigit()
                                        .foregroundStyle(.primary)
                                } else {
                                    Text("暂无数据")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverRowHighlight()

                        if isExpanded && hasData {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(group.subtitle)
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .padding(.bottom, 1)

                                if !group.sourceItems.isEmpty {
                                    Text("按来源")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    ForEach(Array(group.sourceItems.enumerated()), id: \.element.id) { sIdx, item in
                                        weeklyBreakdownRow(
                                            item: item,
                                            color: ProjectStyle.chartColor(index: sIdx),
                                            isMonospacedLabel: false
                                        )
                                    }
                                }

                                if !group.modelItems.isEmpty {
                                    Divider().opacity(0.12).padding(.vertical, 1)
                                    Text("按模型（Top \(group.modelItems.count)）")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    ForEach(Array(group.modelItems.enumerated()), id: \.element.id) { mIdx, item in
                                        weeklyBreakdownRow(
                                            item: item,
                                            color: ProjectStyle.chartColor(index: mIdx),
                                            isMonospacedLabel: true
                                        )
                                    }
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.bottom, 8)
                        }
                    }
                    Divider().opacity(0.14)
                }
            }
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
    }

    private func weeklyBreakdownRow(item: WeeklyBreakdownItem, color: Color, isMonospacedLabel: Bool) -> some View {
        let displayLabel = isMonospacedLabel ? TokenFormat.compactModelName(item.label) : item.label
        return HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 5.5, height: 5.5)
            Text(displayLabel)
                .font(.system(size: 11, design: isMonospacedLabel ? .monospaced : .default))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Text(TokenFormat.sharePercent(item.share))
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(TokenFormat.chineseCompact(item.tokens))
                .font(.system(size: 10.5, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
        }
        .padding(.vertical, 1.5)
        .help("\(item.label)：\(TokenFormat.exact(item.tokens))（\(TokenFormat.sharePercent(item.share))）")
    }

    // MARK: - 工具活动与消息折线图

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
                DockPillPicker(
                    options: TokenAnalysisWindow.allCases,
                    selection: Binding(
                        get: { tokenStore.toolWindow },
                        set: {
                            selectedToolDayKey = nil
                            tokenStore.toolWindow = $0
                        }
                    ),
                    isVisuallyActive: todoStore.isVisuallyActive
                ) { $0.label }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(snap.metricTitle.isEmpty ? "工具调用" : snap.metricTitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(TokenFormat.exactInt(snap.totalCount))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

            MultiSeriesLineChartView(
                snapshot: snap,
                selectedDayKey: $selectedToolDayKey
            )
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
    }

    private var messageActivityCard: some View {
        let snap = tokenStore.messageActivityChart
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("消息")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("跟踪一段时间内发送的提问与模型调用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                DockPillPicker(
                    options: TokenAnalysisWindow.allCases,
                    selection: Binding(
                        get: { tokenStore.messageWindow },
                        set: {
                            selectedMsgDayKey = nil
                            tokenStore.messageWindow = $0
                        }
                    ),
                    isVisuallyActive: todoStore.isVisuallyActive
                ) { $0.label }

                Spacer(minLength: 4)

                DockPillPicker(
                    options: MessageChartDimension.allCases,
                    selection: Binding(
                        get: { tokenStore.messageDimension },
                        set: {
                            selectedMsgDayKey = nil
                            tokenStore.messageDimension = $0
                        }
                    ),
                    isVisuallyActive: todoStore.isVisuallyActive
                ) { $0.label }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(snap.metricTitle.isEmpty ? "消息与调用" : snap.metricTitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(TokenFormat.exactInt(snap.totalCount))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text(snap.subtitleCountText)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }

            MultiSeriesLineChartView(
                snapshot: snap,
                selectedDayKey: $selectedMsgDayKey
            )
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
    }
}
