import AppKit
import SwiftUI

struct TokenDashboardView: View {
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var todoStore: TodoStore

    @State private var expandedDay: String? = nil
    @State private var expandedModel: String? = nil
    @State private var showAllModels = false

    private let kpiColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    private var cardBg: Color {
        todoStore.isVisuallyActive
            ? Color(nsColor: .controlBackgroundColor).opacity(0.88)
            : Color.primary.opacity(0.06)
    }

    private var cardBorder: Color {
        Color.primary.opacity(todoStore.isVisuallyActive ? 0.12 : 0.08)
    }

    var body: some View {
        VStack(spacing: 0) {
            rangeTabsBar
            Divider().opacity(0.22)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if tokenStore.isScanning && tokenStore.snapshot.totals.calls == 0 {
                        loadingView
                    } else if tokenStore.snapshot.totals.calls == 0 {
                        emptyView
                    } else {
                        kpiGrid
                        dailyTrendCard
                        modelBreakdownCard
                        topConversationsCard
                    }
                }
                .padding(12)
            }
            Divider().opacity(0.22)
            footerBar
        }
    }

    private var rangeTabsBar: some View {
        HStack(spacing: 6) {
            ForEach(TokenRange.allCases) { range in
                let isSelected = tokenStore.selectedRange == range
                Button {
                    expandedDay = nil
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

    private var loadingView: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("正在扫描本地对话 Token 记录…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private var emptyView: some View {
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
    }

    private var kpiGrid: some View {
        let t = tokenStore.snapshot.totals
        let netSub = "入 \(TokenFormat.compact(t.inputTokens)) · 出 \(TokenFormat.compact(t.outputTokens))"
        let cacheSub = "命中率 \(TokenFormat.percent(t.cacheHitRate))"
        let callSub = "覆盖 \(tokenStore.snapshot.activeConversationCount) 个会话"

        return LazyVGrid(columns: kpiColumns, spacing: 8) {
            kpiCard(
                title: "总 Token",
                value: TokenFormat.compact(t.totalTokens),
                subtitle: "含缓存读取",
                accent: Color(red: 0.31, green: 0.65, blue: 0.99),
                tooltip: "精确总数：\(TokenFormat.exact(t.totalTokens))"
            )
            kpiCard(
                title: "净消耗",
                value: TokenFormat.compact(t.netTokens),
                subtitle: netSub,
                accent: Color(red: 0.24, green: 0.76, blue: 0.52),
                tooltip: "新输入 \(TokenFormat.exact(t.inputTokens)) + 输出 \(TokenFormat.exact(t.outputTokens)) = \(TokenFormat.exact(t.netTokens))"
            )
            kpiCard(
                title: "缓存读取",
                value: TokenFormat.compact(t.cacheReadTokens),
                subtitle: cacheSub,
                accent: Color(red: 0.15, green: 0.71, blue: 0.81),
                tooltip: "精确缓存读取：\(TokenFormat.exact(t.cacheReadTokens))（命中率 \(TokenFormat.percent(t.cacheHitRate))）"
            )
            kpiCard(
                title: "调用次数",
                value: TokenFormat.exactInt(t.calls),
                subtitle: callSub,
                accent: Color(red: 0.95, green: 0.60, blue: 0.29),
                tooltip: "共调用 \(TokenFormat.exactInt(t.calls)) 次（本地共 \(tokenStore.snapshot.totalConversationCount) 个会话）"
            )
        }
    }

    private func kpiCard(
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

    private var dailyTrendCard: some View {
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
                        let isExpanded = expandedDay == row.day

                        VStack(alignment: .leading, spacing: 5) {
                            Button {
                                expandedDay = isExpanded ? nil : row.day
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

                                    Text(TokenFormat.compact(val))
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .frame(width: 50, alignment: .trailing)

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

    private var modelBreakdownCard: some View {
        let allModels = tokenStore.snapshot.modelRows
        let displayed = showAllModels ? allModels : Array(allModels.prefix(6))

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("模型分布")
                    .font(.system(size: 12, weight: .semibold))
                Text("(\(allModels.count))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                if allModels.count > 6 {
                    Button(showAllModels ? "收起" : "展开全部") {
                        showAllModels.toggle()
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 7) {
                ForEach(Array(displayed.enumerated()), id: \.element.id) { idx, row in
                    let color = ProjectStyle.color(for: row.model, index: idx)
                    let isExpanded = expandedModel == row.model

                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            expandedModel = isExpanded ? nil : row.model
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
                                    Text(TokenFormat.compact(row.totals.totalTokens))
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

    private var topConversationsCard: some View {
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
                                    Text(TokenFormat.compact(row.totals.totalTokens))
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Color.accentColor)
                                    Text("净 \(TokenFormat.compact(row.totals.netTokens))")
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

    private var footerBar: some View {
        HStack(spacing: 8) {
            if tokenStore.isScanning {
                Text("正在增量扫描…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                Text("本地 \(tokenStore.snapshot.totalConversationCount) 会话 · \(tokenStore.lastUpdatedText)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                let text = tokenStore.buildSummaryText()
                todoStore.copyTextToClipboard(text, banner: "已复制「\(tokenStore.selectedRange.label)」Token 统计汇总")
            } label: {
                Label("复制汇总", systemImage: "doc.on.doc")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(tokenStore.snapshot.totals.calls == 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
