import AppKit
import SwiftUI

private struct DockFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

private struct DockFontChoiceKey: EnvironmentKey {
    static let defaultValue: String = DockFontPreset.system.rawValue
}

extension EnvironmentValues {
    var dockFontScale: CGFloat {
        get { self[DockFontScaleKey.self] }
        set { self[DockFontScaleKey.self] = newValue }
    }

    var dockFontChoice: String {
        get { self[DockFontChoiceKey.self] }
        set { self[DockFontChoiceKey.self] = newValue }
    }
}

struct DockFontModifier: ViewModifier {
    @Environment(\.dockFontScale) private var scale
    @Environment(\.dockFontChoice) private var choice

    let size: CGFloat
    let weight: Font.Weight
    let role: DockFontRole
    let maxScale: CGFloat

    func body(content: Content) -> some View {
        let effectiveScale = min(scale, maxScale)
        content.font(
            DockTypography.font(
                size: size,
                weight: weight,
                role: role,
                scale: effectiveScale,
                choice: choice
            )
        )
    }
}

extension View {
    func dockFont(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        role: DockFontRole = .text,
        maxScale: CGFloat = 1.25
    ) -> some View {
        modifier(DockFontModifier(size: size, weight: weight, role: role, maxScale: maxScale))
    }
}

struct DockCardModifier: ViewModifier {
    let isActive: Bool
    var cornerRadius: CGFloat = 12
    var padding: CGFloat = 12

    private var cardBg: Color {
        isActive
            ? Color(nsColor: .controlBackgroundColor).opacity(0.86)
            : Color.primary.opacity(0.06)
    }

    private var borderGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(isActive ? 0.16 : 0.12),
                Color.primary.opacity(isActive ? 0.08 : 0.05),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(cardBg)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderGradient, lineWidth: 0.6)
            )
    }
}

struct HoverRowModifier: ViewModifier {
    var cornerRadius: CGFloat = 6
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.05) : Color.clear)
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

extension View {
    func dockCard(isActive: Bool, cornerRadius: CGFloat = 12, padding: CGFloat = 12) -> some View {
        modifier(DockCardModifier(isActive: isActive, cornerRadius: cornerRadius, padding: padding))
    }

    func hoverRowHighlight(cornerRadius: CGFloat = 6) -> some View {
        modifier(HoverRowModifier(cornerRadius: cornerRadius))
    }
}

struct DockPillPicker<Option: Identifiable & Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let isVisuallyActive: Bool
    var horizontalPadding: CGFloat = 8
    var verticalPadding: CGFloat = 3.5
    var fontSize: CGFloat = 10.5
    let label: (Option) -> String

    @State private var hoveredOption: Option? = nil

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = selection == option
                let hovered = hoveredOption == option
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        selection = option
                    }
                } label: {
                    Text(label(option))
                        .dockFont(fontSize, weight: selected ? .semibold : .medium, maxScale: 1.15)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, verticalPadding)
                        .background(
                            Capsule()
                                .fill(
                                    selected
                                        ? Color.primary.opacity(isVisuallyActive ? 0.16 : 0.22)
                                        : (hovered ? Color.primary.opacity(0.07) : Color.clear)
                                )
                        )
                        .contentShape(Capsule())
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .onHover { isOver in
                    hoveredOption = isOver ? option : (hoveredOption == option ? nil : hoveredOption)
                }
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06))
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct ExactDetailStrip: View {
    let totals: TokenTotals
    let includeCalls: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            if includeCalls {
                detailRow(
                    dotColor: Color(red: 0.95, green: 0.60, blue: 0.29),
                    title: "调用次数",
                    value: TokenFormat.exactInt(totals.calls)
                )
            }
            detailRow(
                dotColor: Color(red: 0.24, green: 0.76, blue: 0.52),
                title: "新输入",
                value: TokenFormat.exact(totals.inputTokens)
            )
            detailRow(
                dotColor: Color(red: 0.15, green: 0.71, blue: 0.81),
                title: "缓存读取（\(TokenFormat.percent(totals.cacheHitRate))）",
                value: TokenFormat.exact(totals.cacheReadTokens)
            )
            detailRow(
                dotColor: Color(red: 0.95, green: 0.60, blue: 0.29),
                title: "输出",
                value: TokenFormat.exact(totals.outputTokens)
            )
            Divider().opacity(0.14).padding(.vertical, 1)
            detailRow(
                dotColor: Color(red: 0.31, green: 0.65, blue: 0.99),
                title: "总计",
                value: TokenFormat.exact(totals.totalTokens),
                bold: true
            )
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func detailRow(dotColor: Color, title: String, value: String, bold: Bool = false) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 5, height: 5)
            Text(title)
                .fontWeight(bold ? .semibold : .regular)
                .foregroundStyle(bold ? .primary : .secondary)
            Spacer()
            Text(value)
                .fontWeight(bold ? .semibold : .regular)
                .foregroundStyle(bold ? .primary : .secondary)
                .monospacedDigit()
        }
        .dockFont(10.5, role: .mono)
    }
}

struct CompactDayDetailStrip: View {
    let label: String
    let totals: TokenTotals

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .dockFont(11, weight: .semibold, role: .mono)
                    .foregroundStyle(.primary)
                Spacer()
                Text("总 \(TokenFormat.chineseCompact(totals.totalTokens)) · \(TokenFormat.exactInt(totals.calls)) 次")
                    .dockFont(11, weight: .semibold, role: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

            Divider().opacity(0.14)

            HStack(spacing: 8) {
                metricBadge(
                    dotColor: Color(red: 0.24, green: 0.76, blue: 0.52),
                    title: "新输入",
                    value: TokenFormat.chineseCompact(totals.inputTokens)
                )
                metricBadge(
                    dotColor: Color(red: 0.15, green: 0.71, blue: 0.81),
                    title: "缓存 \(TokenFormat.percent(totals.cacheHitRate))",
                    value: TokenFormat.chineseCompact(totals.cacheReadTokens)
                )
                metricBadge(
                    dotColor: Color(red: 0.95, green: 0.60, blue: 0.29),
                    title: "输出",
                    value: TokenFormat.chineseCompact(totals.outputTokens)
                )
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .help("精确：新输入 \(TokenFormat.exact(totals.inputTokens)) · 缓存 \(TokenFormat.exact(totals.cacheReadTokens))（\(TokenFormat.percent(totals.cacheHitRate))）· 输出 \(TokenFormat.exact(totals.outputTokens))")
    }

    private func metricBadge(dotColor: Color, title: String, value: String) -> some View {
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
}

struct MultiSeriesLineChartView: View {
    let snapshot: MultiLineChartSnapshot
    @Binding var selectedDayKey: String?
    @Environment(\.dockFontScale) private var fontScale

    private var niceMaxY: Int {
        let rawMax = snapshot.series.flatMap(\.values).max() ?? 0
        guard rawMax > 0 else { return 3 }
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

    private var selectedIndex: Int? {
        guard let key = selectedDayKey else { return nil }
        return snapshot.dayKeys.firstIndex(of: key)
    }

    var body: some View {
        let maxY = niceMaxY
        let count = snapshot.dayKeys.count
        let verticalInset: CGFloat = 5
        let plotHeight: CGFloat = 122

        let yAxisWidth = ceil(42 * fontScale)
        let xAxisLeading = yAxisWidth + 6

        VStack(alignment: .leading, spacing: 8) {
            if count == 0 || snapshot.series.isEmpty {
                Text("当前时间范围内暂无记录")
                    .dockFont(11.5)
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
                    .dockFont(9.5, role: .rounded)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.secondary)
                    .frame(width: yAxisWidth, height: plotHeight, alignment: .trailing)

                    // 折线绘图区
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        let usableH = max(10, h - verticalInset * 2)
                        let baseY = h - verticalInset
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
                            .padding(.vertical, verticalInset)

                            if let primary = snapshot.series.first, count > 1 {
                                let primaryColor = ProjectStyle.chartColor(index: primary.colorIndex)
                                Path { path in
                                    path.move(to: CGPoint(x: 0, y: baseY))
                                    for (idx, val) in primary.values.enumerated() {
                                        let x = CGFloat(idx) * stepX
                                        let y = baseY - CGFloat(Double(val) / Double(maxY)) * usableH
                                        path.addLine(to: CGPoint(x: x, y: y))
                                    }
                                    path.addLine(to: CGPoint(x: CGFloat(count - 1) * stepX, y: baseY))
                                    path.closeSubpath()
                                }
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            primaryColor.opacity(0.12),
                                            primaryColor.opacity(0.0),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            }

                            ForEach(snapshot.series) { s in
                                Path { path in
                                    for (idx, val) in s.values.enumerated() {
                                        let x = count > 1 ? CGFloat(idx) * stepX : w / 2
                                        let ratio = Double(val) / Double(maxY)
                                        let y = baseY - CGFloat(ratio) * usableH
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
                                    p.move(to: CGPoint(x: x, y: verticalInset))
                                    p.addLine(to: CGPoint(x: x, y: baseY))
                                }
                                .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                                ForEach(snapshot.series) { s in
                                    let val = sel < s.values.count ? s.values[sel] : 0
                                    let y = baseY - CGFloat(Double(val) / Double(maxY)) * usableH
                                    Circle()
                                        .fill(ProjectStyle.chartColor(index: s.colorIndex))
                                        .frame(width: 6.5, height: 6.5)
                                        .overlay(Circle().stroke(Color.white, lineWidth: 1.1))
                                        .position(x: x, y: y)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { value in
                                    let idx: Int
                                    if count > 1 && w > 0 {
                                        let raw = Int(round((value.location.x / w) * CGFloat(count - 1)))
                                        idx = min(max(0, raw), count - 1)
                                    } else {
                                        idx = 0
                                    }
                                    let tappedKey = snapshot.dayKeys[idx]
                                    selectedDayKey = (selectedDayKey == tappedKey) ? nil : tappedKey
                                }
                        )
                    }
                    .frame(height: plotHeight)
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
                    .dockFont(10)
                    .foregroundStyle(.secondary)
                    .padding(.leading, xAxisLeading)
                }

                if let sel = selectedIndex, sel >= 0, sel < count {
                    let daySum = snapshot.series.reduce(0) { acc, s in
                        acc + (sel < s.values.count ? s.values[sel] : 0)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(snapshot.dayKeys[sel])
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("共 \(TokenFormat.exactInt(daySum))")
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                                .monospacedDigit()
                        }
                        ForEach(snapshot.series) { s in
                            let val = sel < s.values.count ? s.values[sel] : 0
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(ProjectStyle.chartColor(index: s.colorIndex))
                                    .frame(width: 6, height: 6)
                                Text(TokenFormat.compactModelName(s.label))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer()
                                Text(TokenFormat.exactInt(val))
                                    .monospacedDigit()
                            }
                        }
                    }
                    .dockFont(10, role: .mono)
                    .foregroundStyle(.secondary)
                    .padding(7)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                // 底部彩色圆点图例
                let cols = [
                    GridItem(.adaptive(minimum: max(120, round(120 * fontScale))), spacing: 8),
                ]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 5) {
                    ForEach(snapshot.series) { s in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(ProjectStyle.chartColor(index: s.colorIndex))
                                .frame(width: 6.5, height: 6.5)
                            Text(TokenFormat.compactModelName(s.label))
                                .dockFont(10.5)
                                .foregroundStyle(.primary.opacity(0.86))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text("(\(TokenFormat.exactInt(s.total)))")
                                .dockFont(9.5, role: .rounded)
                                .monospacedDigit()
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
