import SwiftUI

struct TokenStatsView: View {
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var todoStore: TodoStore

    @State private var expandedStatsDay: String? = nil
    @State private var expandedStatsModel: String? = nil
    @State private var showAllStatsModels = false

    private let kpiColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dockCard(isActive: todoStore.isVisuallyActive)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [accent.opacity(0.09), Color.clear],
                        center: .topLeading,
                        startRadius: 2,
                        endRadius: 96
                    )
                )
                .allowsHitTesting(false)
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
                DockPillPicker(
                    options: TokenMetricMode.allCases,
                    selection: $tokenStore.metricMode,
                    isVisuallyActive: todoStore.isVisuallyActive,
                    horizontalPadding: 7,
                    verticalPadding: 2.5,
                    fontSize: 10
                ) { $0.label }
            }

            if rows.isEmpty {
                Text("暂无分日数据")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 4) {
                    ForEach(rows) { row in
                        let val = tokenStore.metricMode == .total ? row.totals.totalTokens : row.totals.netTokens
                        let ratio = Double(val) / Double(maxValue)
                        let isExpanded = expandedStatsDay == row.day

                        VStack(alignment: .leading, spacing: 5) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    expandedStatsDay = isExpanded ? nil : row.day
                                }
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
                                                .frame(width: val > 0 ? max(3, geo.size.width * CGFloat(ratio)) : 0)
                                        }
                                    }
                                    .frame(height: 8)

                                    Text(TokenFormat.chineseCompact(val))
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                        .frame(width: 58, alignment: .trailing)

                                    Text("\(TokenFormat.exactInt(row.totals.calls))次")
                                        .font(.system(size: 10, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .frame(width: 46, alignment: .trailing)
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .hoverRowHighlight()

                            if isExpanded {
                                ExactDetailStrip(totals: row.totals, includeCalls: false)
                            }
                        }
                    }
                }
            }
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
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
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showAllStatsModels.toggle()
                        }
                    } label: {
                        Text(showAllStatsModels ? "收起" : "展开全部")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 5) {
                ForEach(Array(displayed.enumerated()), id: \.element.id) { idx, row in
                    let color = ProjectStyle.color(for: row.model, index: idx)
                    let isExpanded = expandedStatsModel == row.model

                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                expandedStatsModel = isExpanded ? nil : row.model
                            }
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
                                        .monospacedDigit()
                                    Text(TokenFormat.percent(row.share))
                                        .font(.system(size: 10, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .frame(width: 40, alignment: .trailing)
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
                            .padding(.horizontal, 4)
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverRowHighlight()

                        if isExpanded {
                            ExactDetailStrip(totals: row.totals, includeCalls: true)
                        }
                    }
                }
            }
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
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
                VStack(spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, row in
                        HStack(spacing: 7) {
                            Text("\(idx + 1)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 14, alignment: .center)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(row.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.accentColor)
                                    Text("净 \(TokenFormat.chineseCompact(row.totals.netTokens))")
                                        .font(.system(size: 10))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Text("\(TokenFormat.exactInt(row.totals.calls)) 次")
                                        .font(.system(size: 10))
                                        .monospacedDigit()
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
                                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help("复制对话标题并切回 Antigravity：\(row.title)")
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                        .hoverRowHighlight()
                        .help("总计 \(TokenFormat.exact(row.totals.totalTokens)) | 入 \(TokenFormat.exact(row.totals.inputTokens)) | 缓存 \(TokenFormat.exact(row.totals.cacheReadTokens)) | 出 \(TokenFormat.exact(row.totals.outputTokens))")
                    }
                }
            }
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
    }
}
