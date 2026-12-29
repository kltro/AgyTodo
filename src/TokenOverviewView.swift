import SwiftUI

struct TokenOverviewView: View {
    @ObservedObject var tokenStore: TokenStore
    @ObservedObject var todoStore: TodoStore
    @Environment(\.dockFontScale) private var fontScale

    @State private var selectedHeatmapDayKey: String? = nil
    @State private var heatmapAnchorIndex: Int = 51
    @State private var selectedWeekStart: String? = nil
    @State private var selectedCumulativeDayKey: String? = nil

    private var selectedHeatmapCell: HeatmapDayCell? {
        guard let key = selectedHeatmapDayKey else { return nil }
        for week in tokenStore.heatmapWeeks {
            for cell in week.cells {
                if let c = cell, c.day == key {
                    return c
                }
            }
        }
        return nil
    }

    private var selectedWeekBar: WeeklyTokenBar? {
        guard let key = selectedWeekStart else { return nil }
        return tokenStore.weeklyBars.first(where: { $0.weekStart == key })
    }

    private var selectedCumulativePoint: CumulativePoint? {
        guard let key = selectedCumulativeDayKey else { return nil }
        return tokenStore.cumulativePoints.first(where: { $0.day == key })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            overviewHeroCard
            tokenActivityCard
            overviewModelsCard
        }
        .onChange(of: tokenStore.selectedDeviceId) { _, _ in
            selectedHeatmapDayKey = nil
            selectedWeekStart = nil
            selectedCumulativeDayKey = nil
        }
    }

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
        .dockCard(isActive: todoStore.isVisuallyActive, cornerRadius: 12, padding: 0)
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 0.6, height: 28)
    }

    private func heroMetricCell(value: String, label: String, tooltip: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .dockFont(15.5, weight: .semibold, role: .rounded)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .dockFont(10.5)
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
                    .dockFont(12.5, weight: .semibold)
                Spacer()
                DockPillPicker(
                    options: TokenActivityViewMode.allCases,
                    selection: $tokenStore.activityMode,
                    isVisuallyActive: todoStore.isVisuallyActive,
                    horizontalPadding: 8,
                    verticalPadding: 3,
                    fontSize: 10.5
                ) { $0.label }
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
        .dockCard(isActive: todoStore.isVisuallyActive)
    }

    private func heatmapColor(level: Int) -> Color {
        switch level {
        case 1: return Color(red: 0.12, green: 0.23, blue: 0.37)
        case 2: return Color(red: 0.18, green: 0.37, blue: 0.60)
        case 3: return Color(red: 0.31, green: 0.58, blue: 0.90)
        case 4: return Color(red: 0.49, green: 0.75, blue: 1.00)
        default: return Color.primary.opacity(0.08)
        }
    }

    private var heatmapView: some View {
        let lastWeekIdx = tokenStore.heatmapWeeks.last?.index ?? 0
        let canStepPrev = heatmapAnchorIndex > 0
        let canStepNext = heatmapAnchorIndex < lastWeekIdx

        return ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 5) {
                    // 左侧固定星期参考列（周一=0, 周三=2, 周五=4）
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { rowIdx in
                            let label: String = {
                                switch rowIdx {
                                case 0: return "一"
                                case 2: return "三"
                                case 4: return "五"
                                default: return ""
                                }
                            }()
                            Text(label)
                                .dockFont(8.5, maxScale: 1.15)
                                .foregroundStyle(.secondary.opacity(0.85))
                                .frame(width: ceil(12 * min(fontScale, 1.15)), height: 11, alignment: .center)
                        }
                    }
                    .padding(.top, 2)

                    GeometryReader { geo in
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .top, spacing: 3) {
                                    ForEach(tokenStore.heatmapWeeks) { week in
                                        VStack(spacing: 3) {
                                            ForEach(0..<7, id: \.self) { rowIdx in
                                                if let cell = week.cells[rowIdx] {
                                                    let isSelected = selectedHeatmapDayKey == cell.day
                                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                        .fill(heatmapColor(level: cell.level))
                                                        .frame(width: 11, height: 11)
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                                .strokeBorder(isSelected ? Color.white : Color.clear, lineWidth: 1.2)
                                                        )
                                                        .onTapGesture {
                                                            selectedHeatmapDayKey = isSelected ? nil : cell.day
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

                                HStack(spacing: 3) {
                                    ForEach(tokenStore.heatmapWeeks) { week in
                                        Group {
                                            if let label = week.monthLabel {
                                                Text(label)
                                                    .dockFont(9.5, maxScale: 1.15)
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
                            .frame(minWidth: geo.size.width, alignment: .trailing)
                            .padding(.vertical, 2)
                        }
                        .mask(
                            HStack(spacing: 0) {
                                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: 14)
                                Color.black
                            }
                        )
                        .onAppear {
                            if let last = tokenStore.heatmapWeeks.last?.index {
                                heatmapAnchorIndex = last
                                DispatchQueue.main.async {
                                    proxy.scrollTo(last, anchor: .trailing)
                                }
                            }
                        }
                        .onChange(of: tokenStore.heatmapWeeks.last?.id) { _, newLast in
                            if let last = newLast {
                                heatmapAnchorIndex = last
                                DispatchQueue.main.async {
                                    proxy.scrollTo(last, anchor: .trailing)
                                }
                            }
                        }
                    }
                    .frame(height: max(118, ceil(102 + 16 * fontScale)))
                }

                HStack(spacing: 6) {
                    if !tokenStore.heatmapWeeks.isEmpty {
                        HStack(spacing: 4) {
                            Button {
                                let next = max(0, heatmapAnchorIndex - 13)
                                heatmapAnchorIndex = next
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    proxy.scrollTo(next, anchor: next == 0 ? .leading : .trailing)
                                }
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .frame(width: 20, height: 20)
                                    .background(Color.primary.opacity(canStepPrev ? 0.06 : 0.03))
                                    .foregroundStyle(canStepPrev ? Color.secondary : Color.secondary.opacity(0.35))
                                    .clipShape(Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canStepPrev)
                            .help("向前浏览更早月份")

                            Button {
                                let next = min(lastWeekIdx, heatmapAnchorIndex + 13)
                                heatmapAnchorIndex = next
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    proxy.scrollTo(next, anchor: .trailing)
                                }
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .frame(width: 20, height: 20)
                                    .background(Color.primary.opacity(canStepNext ? 0.06 : 0.03))
                                    .foregroundStyle(canStepNext ? Color.secondary : Color.secondary.opacity(0.35))
                                    .clipShape(Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canStepNext)
                            .help("向后浏览近期月份")
                        }
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Text("少")
                            .dockFont(9.5)
                            .foregroundStyle(.secondary)
                        ForEach(0..<5, id: \.self) { lvl in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(heatmapColor(level: lvl))
                                .frame(width: 8, height: 8)
                        }
                        Text("多")
                            .dockFont(9.5)
                            .foregroundStyle(.secondary)
                    }
                }

                if let day = selectedHeatmapCell {
                    CompactDayDetailStrip(label: day.day, totals: day.totals)
                }
            }
        }
    }

    private var weeklyBarsView: some View {
        let bars = tokenStore.weeklyBars
        let maxVal = max(Int64(1), bars.map(\.totals.totalTokens).max() ?? 1)
        let hasSelection = selectedWeekStart != nil
        let yAxisWidth = ceil(42 * fontScale)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .trailing) {
                    Text(TokenFormat.chineseCompact(maxVal))
                    Spacer()
                    Text(TokenFormat.chineseCompact(maxVal / 2))
                    Spacer()
                    Text("0")
                }
                .dockFont(9, role: .rounded)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.secondary)
                .frame(width: yAxisWidth, height: 102, alignment: .trailing)

                GeometryReader { geo in
                    let usableHeight = max(20, geo.size.height - 20)
                    ZStack(alignment: .topLeading) {
                        VStack {
                            Divider().opacity(0.12)
                            Spacer()
                            Divider().opacity(0.12)
                            Spacer()
                            Divider().opacity(0.18)
                        }
                        .frame(height: usableHeight)
                        .padding(.top, 2)

                        HStack(alignment: .bottom, spacing: 5) {
                            ForEach(bars) { bar in
                                let ratio = Double(bar.totals.totalTokens) / Double(maxVal)
                                let h = bar.totals.totalTokens > 0 ? max(5, usableHeight * CGFloat(ratio)) : 2
                                let selected = selectedWeekStart == bar.weekStart
                                VStack(spacing: 4) {
                                    Spacer(minLength: 0)
                                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                        .fill(
                                            bar.totals.totalTokens > 0
                                                ? (selected ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color(red: 0.31, green: 0.58, blue: 0.90))
                                                : Color.primary.opacity(0.08)
                                        )
                                        .opacity(hasSelection && !selected && bar.totals.totalTokens > 0 ? 0.52 : 1.0)
                                        .frame(height: h)
                                    Text(bar.label)
                                        .dockFont(8.5, role: .rounded, maxScale: 1.15)
                                        .foregroundStyle(selected ? .primary : .secondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedWeekStart = selected ? nil : bar.weekStart
                                }
                                .help("\(bar.weekStart) 当周：\(TokenFormat.chineseCompact(bar.totals.totalTokens))")
                            }
                        }
                    }
                }
                .frame(height: 122)
            }

            if let bar = selectedWeekBar {
                CompactDayDetailStrip(label: "\(bar.label) 当周", totals: bar.totals)
            }
        }
    }

    private var cumulativeAreaView: some View {
        let points = tokenStore.cumulativePoints
        let count = points.count
        let verticalInset: CGFloat = 5
        let selectedIdx = selectedCumulativeDayKey.flatMap { key in
            points.firstIndex(where: { $0.day == key })
        }

        let cumulativeAxisWidth = ceil(44 * fontScale)
        let cumulativeLeading = cumulativeAxisWidth + 6

        return VStack(alignment: .leading, spacing: 6) {
            if count < 2 {
                Text("累计曲线至少需要 2 天数据")
                    .dockFont(11.5)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 24)
            } else {
                let maxVal = max(Int64(1), points.last?.cumulativeTokens ?? 1)
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .trailing) {
                        Text(TokenFormat.chineseCompact(maxVal))
                        Spacer()
                        Text(TokenFormat.chineseCompact(maxVal / 2))
                        Spacer()
                        Text("0")
                    }
                    .dockFont(9, role: .rounded)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.secondary)
                    .frame(width: cumulativeAxisWidth, height: 104, alignment: .trailing)

                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        let usableH = max(10, h - verticalInset * 2)
                        let baseY = h - verticalInset
                        let stepX = w / CGFloat(max(1, count - 1))

                        ZStack(alignment: .topLeading) {
                            VStack {
                                Divider().opacity(0.14)
                                Spacer()
                                Divider().opacity(0.14)
                                Spacer()
                                Divider().opacity(0.18)
                            }
                            .padding(.vertical, verticalInset)

                            Path { path in
                                path.move(to: CGPoint(x: 0, y: baseY))
                                for (idx, pt) in points.enumerated() {
                                    let x = CGFloat(idx) * stepX
                                    let y = baseY - CGFloat(Double(pt.cumulativeTokens) / Double(maxVal)) * usableH
                                    path.addLine(to: CGPoint(x: x, y: y))
                                }
                                path.addLine(to: CGPoint(x: w, y: baseY))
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

                            Path { path in
                                for (idx, pt) in points.enumerated() {
                                    let x = CGFloat(idx) * stepX
                                    let y = baseY - CGFloat(Double(pt.cumulativeTokens) / Double(maxVal)) * usableH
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

                            if let sel = selectedIdx, sel >= 0, sel < count {
                                let x = CGFloat(sel) * stepX
                                let y = baseY - CGFloat(Double(points[sel].cumulativeTokens) / Double(maxVal)) * usableH
                                Path { p in
                                    p.move(to: CGPoint(x: x, y: verticalInset))
                                    p.addLine(to: CGPoint(x: x, y: baseY))
                                }
                                .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                                Circle()
                                    .fill(Color(red: 0.49, green: 0.75, blue: 1.0))
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1.2))
                                    .position(x: x, y: y)
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { value in
                                    let idx: Int
                                    if w > 0 {
                                        let raw = Int(round((value.location.x / w) * CGFloat(count - 1)))
                                        idx = min(max(0, raw), count - 1)
                                    } else {
                                        idx = 0
                                    }
                                    let key = points[idx].day
                                    selectedCumulativeDayKey = (selectedCumulativeDayKey == key) ? nil : key
                                }
                        )
                    }
                    .frame(height: 104)
                }

                HStack {
                    Text(points.first?.shortLabel ?? "")
                        .dockFont(10, role: .mono)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("累计 \(TokenFormat.chineseCompact(points.last?.cumulativeTokens ?? 0))")
                        .dockFont(10.5, weight: .semibold, role: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.49, green: 0.75, blue: 1.0))
                    Spacer()
                    Text(points.last?.shortLabel ?? "")
                        .dockFont(10, role: .mono)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, cumulativeLeading)

                if let pt = selectedCumulativePoint {
                    HStack {
                        Text(pt.day)
                            .fontWeight(.semibold)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("当日 +\(TokenFormat.chineseCompact(pt.dayTokens)) · 累计 \(TokenFormat.chineseCompact(pt.cumulativeTokens))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .dockFont(10, role: .mono)
                    .padding(7)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
    }

    private var overviewModelsCard: some View {
        let models = Array(tokenStore.overview.topModels.prefix(4))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("热门模型")
                    .dockFont(12.5, weight: .semibold)
                Spacer()
                Button {
                    tokenStore.subTab = .analysis
                } label: {
                    HStack(spacing: 3) {
                        Text("查看完整分析")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .dockFont(11)
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 4) {
                ForEach(Array(models.enumerated()), id: \.element.id) { idx, row in
                    let color = ProjectStyle.chartColor(index: idx)
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            tokenStore.analysisDimension = .model
                            tokenStore.subTab = .analysis
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(color)
                                    .frame(width: 6.5, height: 6.5)
                                Text(row.model)
                                    .dockFont(11, weight: .medium, role: .mono)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(TokenFormat.chineseCompact(row.totals.totalTokens))
                                    .dockFont(10.5, weight: .semibold, role: .rounded)
                                    .monospacedDigit()
                                Text(TokenFormat.sharePercent(row.share))
                                    .dockFont(10, role: .rounded)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: ceil(40 * fontScale), alignment: .trailing)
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
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverRowHighlight()
                    .help("点击查看「\(row.model)」详细分析")
                }
            }
        }
        .dockCard(isActive: todoStore.isVisuallyActive)
    }
}
