import SwiftUI

struct TokenAnalysisView: View {
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var todoStore: TodoStore
    @Environment(\.dockFontScale) private var fontScale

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
        .onChange(of: tokenStore.selectedDeviceId) { _, _ in
            selectedAnalysisDayKey = nil
            expandedConvID = nil
            selectedToolDayKey = nil
            selectedMsgDayKey = nil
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
                    .dockFont(13.5, weight: .semibold)
                Text(tokenStore.analysisSubtitleText)
                    .dockFont(10.5)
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
                            .dockFont(11, weight: .medium, maxScale: 1.15)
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
                    .dockFont(11, weight: .medium, role: .mono)
                    .foregroundStyle(.primary.opacity(0.88))

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        selectedAnalysisDayKey = nil
                        tokenStore.stepWindow(delta: 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .background(Color.primary.opacity(snap.canGoPrev ? 0.06 : 0.03))
                            .foregroundStyle(snap.canGoPrev ? Color.primary : Color.secondary.opacity(0.4))
                            .clipShape(Circle())
                            .contentShape(Circle())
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
                            .frame(width: 24, height: 24)
                            .background(Color.primary.opacity(snap.canGoNext ? 0.06 : 0.03))
                            .foregroundStyle(snap.canGoNext ? Color.primary : Color.secondary.opacity(0.4))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!snap.canGoNext)
                    .help("下一时间段")
                }
            }

            // 堆叠柱状图
            let yAxisWidth = ceil(42 * fontScale)
            VStack(spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .trailing) {
                        Text(TokenFormat.chineseCompact(maxCol))
                        Spacer()
                        Text(TokenFormat.chineseCompact(maxCol / 2))
                        Spacer()
                        Text("0")
                    }
                    .dockFont(9, role: .rounded)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.secondary)
                    .frame(width: yAxisWidth, height: 136, alignment: .trailing)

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
                    .dockFont(10)
                    .foregroundStyle(.secondary)
                    .padding(.leading, yAxisWidth + 6)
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
                                    .dockFont(10.5)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(TokenFormat.sharePercent(item.share))
                                        .dockFont(13.5, weight: .semibold, role: .rounded)
                                        .monospacedDigit()
                                    Text(TokenFormat.chineseCompact(item.tokens))
                                        .dockFont(10)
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
        let maxConvTokens = max(Int64(1), allRows.first?.totals.totalTokens ?? 1)

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("聊天用量排行")
                    .dockFont(13.5, weight: .semibold)
                Text("比较每个对话在当前区间的 Token 占比")
                    .dockFont(10.5)
                    .foregroundStyle(.secondary)
            }

            if displayed.isEmpty {
                Text("当前时间范围内暂无对话记录")
                    .dockFont(11.5)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 14)
            } else {
                HStack(spacing: 6) {
                    Text("聊天")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("占比")
                        .frame(width: ceil(44 * fontScale), alignment: .trailing)
                    Text("Token")
                        .frame(width: ceil(56 * fontScale), alignment: .trailing)
                    Color.clear.frame(width: 24)
                }
                .dockFont(10, weight: .medium)
                .foregroundStyle(.secondary)
                .padding(.top, 2)

                Divider().opacity(0.18)

                VStack(spacing: 0) {
                    ForEach(displayed) { row in
                        let isExpanded = expandedConvID == row.conversationId
                        let relRatio = Double(row.totals.totalTokens) / Double(maxConvTokens)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        expandedConvID = isExpanded ? nil : row.conversationId
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 5) {
                                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                                .frame(width: 10)
                                            Text(row.title)
                                                .dockFont(11.5, weight: .medium)
                                                .lineLimit(1)
                                            if !row.isLocalDevice && !row.deviceName.isEmpty {
                                                Text(row.deviceName)
                                                    .dockFont(9, weight: .medium, maxScale: 1.1)
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 4.5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.primary.opacity(0.08))
                                                    .clipShape(Capsule())
                                                    .lineLimit(1)
                                            }
                                        }

                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule()
                                                    .fill(Color.primary.opacity(0.07))
                                                Capsule()
                                                    .fill(
                                                        LinearGradient(
                                                            colors: [
                                                                Color(red: 0.37, green: 0.66, blue: 1.00),
                                                                Color(red: 0.22, green: 0.74, blue: 0.97),
                                                            ],
                                                            startPoint: .leading,
                                                            endPoint: .trailing
                                                        )
                                                    )
                                                    .frame(width: max(3, geo.size.width * CGFloat(relRatio)))
                                            }
                                        }
                                        .frame(height: 3)
                                        .padding(.leading, 15)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Text(TokenFormat.sharePercent(row.share))
                                    .dockFont(11, role: .rounded)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: ceil(44 * fontScale), alignment: .trailing)

                                Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                    .dockFont(11, weight: .semibold, role: .rounded)
                                    .monospacedDigit()
                                    .frame(width: ceil(56 * fontScale), alignment: .trailing)

                                Button {
                                    todoStore.jumpToConversation(
                                        conversationId: row.conversationId,
                                        conversationTitle: row.title,
                                        sourceDeviceName: row.deviceName,
                                        isLocal: row.isLocalDevice
                                    )
                                } label: {
                                    Image(systemName: "arrow.up.forward.app")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 24, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("复制对话标题并切回 Antigravity：\(row.title)")
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                            .hoverRowHighlight()

                            if isExpanded {
                                chatExpandedDetailCard(row)
                                    .padding(.bottom, 6)
                            }
                        }
                        Divider().opacity(0.12)
                    }
                }

                if allRows.count > 5 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showAllConversations.toggle()
                        }
                    } label: {
                        Text(showAllConversations ? "收起" : "显示更多（共 \(allRows.count)）")
                            .dockFont(11, weight: .medium)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
    }

    private func chatExpandedDetailCard(_ row: ConversationUsageRow) -> some View {
        let inputColor = Color(red: 0.24, green: 0.76, blue: 0.52)
        let cacheColor = Color(red: 0.15, green: 0.71, blue: 0.81)
        let outputColor = Color(red: 0.95, green: 0.60, blue: 0.29)
        let convTotal = max(Int64(1), row.totals.totalTokens)

        return VStack(alignment: .leading, spacing: 8) {
            stackedProportionBar(
                segments: [
                    (row.totals.inputTokens, inputColor),
                    (row.totals.cacheReadTokens, cacheColor),
                    (row.totals.outputTokens, outputColor),
                ],
                height: 5
            )

            HStack(spacing: 8) {
                detailMetricCell(
                    dotColor: inputColor,
                    title: "新输入",
                    value: TokenFormat.chineseCompact(row.totals.inputTokens)
                )
                detailMetricCell(
                    dotColor: cacheColor,
                    title: "缓存 \(TokenFormat.percent(row.totals.cacheHitRate))",
                    value: TokenFormat.chineseCompact(row.totals.cacheReadTokens)
                )
                detailMetricCell(
                    dotColor: outputColor,
                    title: "输出",
                    value: TokenFormat.chineseCompact(row.totals.outputTokens)
                )
            }
            .help("精确：新输入 \(TokenFormat.exact(row.totals.inputTokens)) · 缓存 \(TokenFormat.exact(row.totals.cacheReadTokens)) · 输出 \(TokenFormat.exact(row.totals.outputTokens))")

            Divider().opacity(0.14)

            HStack(spacing: 6) {
                metaPill(
                    icon: "bolt.fill",
                    text: "\(TokenFormat.exactInt(row.totals.calls)) 次调用",
                    tint: Color(red: 0.37, green: 0.66, blue: 1.00)
                )
                metaPill(
                    icon: "clock",
                    text: "活跃 \(TokenFormat.duration(row.activeSeconds))",
                    tint: Color(red: 0.65, green: 0.55, blue: 0.98)
                )
                Spacer(minLength: 0)
            }

            if !row.topModels.isEmpty {
                let cols = [GridItem(.adaptive(minimum: 145), spacing: 5)]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 5) {
                    ForEach(Array(row.topModels.enumerated()), id: \.element.id) { idx, pair in
                        let c = ProjectStyle.chartColor(index: idx)
                        let pct = TokenFormat.sharePercent(Double(pair.tokens) / Double(convTotal))
                        HStack(spacing: 4) {
                            Circle()
                                .fill(c)
                                .frame(width: 5.5, height: 5.5)
                            Text(TokenFormat.compactModelName(pair.model))
                                .dockFont(10, role: .mono)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 2)
                            Text(pct)
                                .dockFont(9.5, weight: .semibold, role: .rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(c.opacity(0.10))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(c.opacity(0.24), lineWidth: 0.5)
                        )
                        .help("\(pair.model)：\(TokenFormat.exact(pair.tokens))（\(pct)）")
                    }
                }
            }
        }
        .padding(9)
        .background(Color.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func detailMetricCell(dotColor: Color, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
                Text(title)
                    .dockFont(9.5)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .dockFont(11, weight: .semibold, role: .rounded)
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metaPill(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .dockFont(10, weight: .medium, role: .rounded)
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.10))
        .clipShape(Capsule())
    }

    private func stackedProportionBar(segments: [(tokens: Int64, color: Color)], height: CGFloat) -> some View {
        let valid = segments.filter { $0.tokens > 0 }
        let total = max(Int64(1), valid.reduce(0) { $0 + $1.tokens })

        return GeometryReader { geo in
            let gap: CGFloat = 1.5
            let totalGap = CGFloat(max(0, valid.count - 1)) * gap
            let usableW = max(8, geo.size.width - totalGap)

            if valid.isEmpty {
                Capsule().fill(Color.primary.opacity(0.08))
            } else {
                HStack(spacing: gap) {
                    ForEach(Array(valid.enumerated()), id: \.offset) { _, seg in
                        let w = max(2, usableW * CGFloat(Double(seg.tokens) / Double(total)))
                        Rectangle()
                            .fill(seg.color)
                            .frame(width: w)
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
    }

    // MARK: - 每周用量

    private var weeklyUsageCard: some View {
        let groups = tokenStore.weeklyGroups
        let maxWeekTokens = max(Int64(1), groups.map(\.totalTokens).max() ?? 1)

        return VStack(alignment: .leading, spacing: 8) {
            Text("每周用量")
                .dockFont(13.5, weight: .semibold)

            HStack {
                Text("周期")
                Spacer()
                Text("Token 总量")
            }
            .dockFont(10, weight: .medium)
            .foregroundStyle(.secondary)
            .padding(.top, 2)

            Divider().opacity(0.18)

            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { idx, group in
                    let hasData = group.totalTokens > 0
                    let defaultExpanded = (idx == 0 && hasData)
                    let isExpanded = weekExpansionOverrides[group.id] ?? defaultExpanded
                    let weekRatio = Double(group.totalTokens) / Double(maxWeekTokens)

                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            guard hasData else { return }
                            withAnimation(.easeInOut(duration: 0.16)) {
                                weekExpansionOverrides[group.id] = !isExpanded
                            }
                        } label: {
                            HStack(spacing: 8) {
                                HStack(spacing: 4) {
                                    Text(group.rangeLabel)
                                        .dockFont(11.5, weight: .medium, role: .mono)
                                        .foregroundStyle(hasData ? .primary : .secondary)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                    if hasData {
                                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: ceil(118 * fontScale), alignment: .leading)

                                if hasData {
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule()
                                                .fill(Color.primary.opacity(0.07))
                                            Capsule()
                                                .fill(
                                                    Color(red: 0.37, green: 0.66, blue: 1.00)
                                                        .opacity(isExpanded ? 0.95 : 0.62)
                                                )
                                                .frame(width: max(4, geo.size.width * CGFloat(weekRatio)))
                                        }
                                    }
                                    .frame(height: 4.5)

                                    Text(TokenFormat.chineseCompact(group.totalTokens))
                                        .dockFont(11.5, weight: .semibold, role: .rounded)
                                        .monospacedDigit()
                                        .foregroundStyle(.primary)
                                        .frame(width: ceil(58 * fontScale), alignment: .trailing)
                                } else {
                                    Spacer()
                                    Text("暂无数据")
                                        .dockFont(11)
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
                            weeklyExpandedCard(group)
                                .padding(.bottom, 8)
                        }
                    }
                    Divider().opacity(0.14)
                }
            }
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
    }

    private func weeklyExpandedCard(_ group: WeeklyUsageGroup) -> some View {
        let cutoffLabel = group.subtitle.components(separatedBy: " · ").first ?? "该周期"

        return VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 5) {
                Text(cutoffLabel)
                    .dockFont(10, weight: .medium)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    metaPill(
                        icon: "bolt.fill",
                        text: "\(TokenFormat.exactInt(group.totalCalls)) 次调用",
                        tint: Color(red: 0.37, green: 0.66, blue: 1.00)
                    )
                    metaPill(
                        icon: "wrench.and.screwdriver.fill",
                        text: "\(TokenFormat.exactInt(group.toolCallCount)) 次工具",
                        tint: Color(red: 0.65, green: 0.55, blue: 0.98)
                    )
                    metaPill(
                        icon: "bubble.left.fill",
                        text: "\(TokenFormat.exactInt(group.userMessages)) 条提问",
                        tint: Color(red: 0.24, green: 0.76, blue: 0.52)
                    )
                    Spacer(minLength: 0)
                }
            }

            if !group.sourceItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("按来源")
                        .dockFont(10, weight: .semibold)
                        .foregroundStyle(.secondary)

                    stackedProportionBar(
                        segments: Array(group.sourceItems.enumerated()).map { sIdx, item in
                            (item.tokens, ProjectStyle.chartColor(index: sIdx))
                        },
                        height: 5
                    )

                    ForEach(Array(group.sourceItems.enumerated()), id: \.element.id) { sIdx, item in
                        weeklyBreakdownRow(
                            item: item,
                            color: ProjectStyle.chartColor(index: sIdx),
                            isMonospacedLabel: false,
                            barHeight: 3.5
                        )
                    }
                }
            }

            if !group.modelItems.isEmpty {
                Divider().opacity(0.14)
                VStack(alignment: .leading, spacing: 6) {
                    Text("按模型（Top \(group.modelItems.count)）")
                        .dockFont(10, weight: .semibold)
                        .foregroundStyle(.secondary)

                    ForEach(Array(group.modelItems.enumerated()), id: \.element.id) { mIdx, item in
                        weeklyBreakdownRow(
                            item: item,
                            color: ProjectStyle.chartColor(index: mIdx),
                            isMonospacedLabel: true,
                            barHeight: 4
                        )
                    }
                }
            }
        }
        .padding(9)
        .background(Color.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func weeklyBreakdownRow(
        item: WeeklyBreakdownItem,
        color: Color,
        isMonospacedLabel: Bool,
        barHeight: CGFloat
    ) -> some View {
        let displayLabel = isMonospacedLabel ? TokenFormat.compactModelName(item.label) : item.label
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(displayLabel)
                    .dockFont(11, weight: .medium, role: isMonospacedLabel ? .mono : .text)
                    .foregroundStyle(.primary.opacity(0.90))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(TokenFormat.chineseCompact(item.tokens))
                    .dockFont(10.5, weight: .semibold, role: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.88))
                Text(TokenFormat.sharePercent(item.share))
                    .dockFont(10, role: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: ceil(40 * fontScale), alignment: .trailing)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(color.opacity(0.90))
                        .frame(width: max(3, geo.size.width * CGFloat(item.share)))
                }
            }
            .frame(height: barHeight)
        }
        .help("\(item.label)：\(TokenFormat.exact(item.tokens))（\(TokenFormat.sharePercent(item.share))）")
    }

    // MARK: - 工具活动与消息折线图

    private var toolActivityCard: some View {
        let snap = tokenStore.toolActivityChart
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("工具活动")
                        .dockFont(13.5, weight: .semibold)
                    Text("查看一段时间内使用了哪些工具")
                        .dockFont(10.5)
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
                    .dockFont(10.5)
                    .foregroundStyle(.secondary)
                Text(TokenFormat.exactInt(snap.totalCount))
                    .dockFont(20, weight: .bold, role: .rounded)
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
                    .dockFont(13.5, weight: .semibold)
                Text("跟踪一段时间内发送的提问与模型调用")
                    .dockFont(10.5)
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
                    .dockFont(10.5)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(TokenFormat.exactInt(snap.totalCount))
                        .dockFont(20, weight: .bold, role: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text(snap.subtitleCountText)
                        .dockFont(10)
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
