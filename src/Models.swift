import Foundation
import SwiftUI

enum TodoPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case urgent
    case high
    case medium
    case low
    case none

    var id: String { rawValue }

    var sortOrder: Int {
        switch self {
        case .urgent: return 0
        case .high: return 1
        case .medium: return 2
        case .low: return 3
        case .none: return 4
        }
    }

    var label: String {
        switch self {
        case .urgent: return "紧急"
        case .high: return "高"
        case .medium: return "中"
        case .low: return "低"
        case .none: return "普通"
        }
    }

    var color: Color {
        switch self {
        case .urgent: return Color(red: 0.94, green: 0.31, blue: 0.31)
        case .high: return Color(red: 0.96, green: 0.60, blue: 0.19)
        case .medium: return Color(red: 0.25, green: 0.63, blue: 0.98)
        case .low: return Color(red: 0.56, green: 0.62, blue: 0.68)
        case .none: return Color.secondary
        }
    }
}

struct ChecklistItem: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var text: String
    var done: Bool
}

struct ExternalLink: Codable, Identifiable, Equatable, Sendable {
    var id: String { "\(title)|\(url)" }
    var title: String
    var url: String
}

struct TodoItem: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var project: String
    var title: String
    var priority: TodoPriority
    var completed: Bool
    var summary: String
    var checklist: [ChecklistItem]
    var notes: String
    var conversationId: String
    var conversationTitle: String
    var externalLinks: [ExternalLink]
    var tags: [String]
    var sourceDeviceId: String
    var sourceDeviceName: String
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case project
        case title
        case priority
        case completed
        case summary
        case checklist
        case notes
        case conversationId
        case conversationTitle
        case externalLinks
        case tags
        case sourceDeviceId
        case sourceDeviceName
        case createdAt
        case updatedAt
    }

    init(
        id: String,
        project: String,
        title: String,
        priority: TodoPriority,
        completed: Bool,
        summary: String,
        checklist: [ChecklistItem],
        notes: String,
        conversationId: String,
        conversationTitle: String,
        externalLinks: [ExternalLink],
        tags: [String],
        sourceDeviceId: String = "",
        sourceDeviceName: String = "",
        createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.project = project
        self.title = title
        self.priority = priority
        self.completed = completed
        self.summary = summary
        self.checklist = checklist
        self.notes = notes
        self.conversationId = conversationId
        self.conversationTitle = conversationTitle
        self.externalLinks = externalLinks
        self.tags = tags
        self.sourceDeviceId = sourceDeviceId
        self.sourceDeviceName = sourceDeviceName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        project = try container.decode(String.self, forKey: .project)
        title = try container.decode(String.self, forKey: .title)
        priority = try container.decodeIfPresent(TodoPriority.self, forKey: .priority) ?? .none
        completed = try container.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        checklist = try container.decodeIfPresent([ChecklistItem].self, forKey: .checklist) ?? []
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        conversationId = try container.decodeIfPresent(String.self, forKey: .conversationId) ?? ""
        conversationTitle = try container.decodeIfPresent(String.self, forKey: .conversationTitle) ?? ""
        externalLinks = try container.decodeIfPresent([ExternalLink].self, forKey: .externalLinks) ?? []
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        sourceDeviceId = try container.decodeIfPresent(String.self, forKey: .sourceDeviceId) ?? ""
        sourceDeviceName = try container.decodeIfPresent(String.self, forKey: .sourceDeviceName) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }

    var doneCheckCount: Int {
        checklist.filter(\.done).count
    }
}

struct TodoFile: Codable {
    var version: Int
    var items: [TodoItem]
}

enum WindowMode: String, CaseIterable, Identifiable, Sendable {
    case desktop
    case floating
    case normal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .desktop: return "贴桌面层"
        case .floating: return "始终置顶"
        case .normal: return "普通窗口"
        }
    }

    var symbolName: String {
        switch self {
        case .desktop: return "rectangle.on.rectangle.angled"
        case .floating: return "pin.fill"
        case .normal: return "macwindow"
        }
    }

    var next: WindowMode {
        switch self {
        case .desktop: return .floating
        case .floating: return .normal
        case .normal: return .desktop
        }
    }
}

enum ProjectStyle {
    private static let palette: [Color] = [
        Color(red: 0.31, green: 0.65, blue: 0.99),
        Color(red: 0.95, green: 0.60, blue: 0.29),
        Color(red: 0.15, green: 0.71, blue: 0.81),
        Color(red: 0.92, green: 0.34, blue: 0.34),
        Color(red: 0.66, green: 0.45, blue: 0.96),
        Color(red: 0.24, green: 0.76, blue: 0.52),
        Color(red: 0.96, green: 0.76, blue: 0.22),
        Color(red: 0.91, green: 0.42, blue: 0.73),
    ]

    static let chartPalette: [Color] = [
        Color(red: 0.37, green: 0.66, blue: 1.00), // #5EA8FF 天蓝
        Color(red: 0.96, green: 0.62, blue: 0.34), // #F59E56 暖橙
        Color(red: 0.36, green: 0.84, blue: 0.52), // #5CD685 薄荷绿
        Color(red: 0.96, green: 0.45, blue: 0.71), // #F472B6 洋红
        Color(red: 0.65, green: 0.55, blue: 0.98), // #A78BFA 柔紫
        Color(red: 0.22, green: 0.74, blue: 0.97), // #38BDF8 青蓝
    ]

    static func color(for project: String, index: Int? = nil) -> Color {
        if let idx = index, idx >= 0 {
            return palette[idx % palette.count]
        }
        var hash: UInt64 = 5381
        for b in project.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(b)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    static func chartColor(index: Int) -> Color {
        chartPalette[abs(index) % chartPalette.count]
    }
}

enum DockSection: String, CaseIterable, Identifiable {
    case todo
    case token

    var id: String { rawValue }

    var label: String {
        switch self {
        case .todo: return "待办"
        case .token: return "Token"
        }
    }
}

enum TokenSubTab: String, CaseIterable, Identifiable {
    case stats
    case overview
    case analysis

    var id: String { rawValue }

    var label: String {
        switch self {
        case .stats: return "统计"
        case .overview: return "概览"
        case .analysis: return "分析"
        }
    }
}

enum TokenRange: String, CaseIterable, Identifiable {
    case today
    case last7Days
    case last30Days
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: return "今日"
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .all: return "全部"
        }
    }

    var dayCount: Int? {
        switch self {
        case .today: return 1
        case .last7Days: return 7
        case .last30Days: return 30
        case .all: return nil
        }
    }
}

enum TokenMetricMode: String, CaseIterable, Identifiable {
    case total
    case net

    var id: String { rawValue }

    var label: String {
        switch self {
        case .total: return "总计"
        case .net: return "去缓存"
        }
    }
}

enum TokenActivityViewMode: String, CaseIterable, Identifiable {
    case daily
    case weekly
    case cumulative

    var id: String { rawValue }

    var label: String {
        switch self {
        case .daily: return "每日"
        case .weekly: return "每周"
        case .cumulative: return "累计"
        }
    }
}

enum TokenAnalysisWindow: Int, CaseIterable, Identifiable {
    case days7 = 7
    case days30 = 30

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .days7: return "7 天"
        case .days30: return "30 天"
        }
    }
}

enum TokenAnalysisDimension: String, CaseIterable, Identifiable {
    case source
    case model
    case tokenType

    var id: String { rawValue }

    var label: String {
        switch self {
        case .source: return "按来源"
        case .model: return "按模型"
        case .tokenType: return "按类型"
        }
    }
}

enum MessageChartDimension: String, CaseIterable, Identifiable {
    case model
    case source

    var id: String { rawValue }

    var label: String {
        switch self {
        case .model: return "按模型"
        case .source: return "按来源"
        }
    }
}

struct TokenTotals: Codable, Equatable, Sendable {
    var calls: Int = 0
    var inputTokens: Int64 = 0
    var cacheReadTokens: Int64 = 0
    var outputTokens: Int64 = 0

    var netTokens: Int64 {
        inputTokens + outputTokens
    }

    var totalTokens: Int64 {
        inputTokens + cacheReadTokens + outputTokens
    }

    var cacheHitRate: Double {
        let prompt = inputTokens + cacheReadTokens
        guard prompt > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(prompt)
    }

    mutating func add(_ other: TokenTotals) {
        calls += other.calls
        inputTokens += other.inputTokens
        cacheReadTokens += other.cacheReadTokens
        outputTokens += other.outputTokens
    }

    mutating func add(input: Int64, cacheRead: Int64, output: Int64) {
        calls += 1
        inputTokens += input
        cacheReadTokens += cacheRead
        outputTokens += output
    }
}

struct DailyTokenRow: Identifiable, Equatable {
    var day: String
    var shortLabel: String
    var totals: TokenTotals

    var id: String { day }
}

struct ModelTokenRow: Identifiable, Equatable {
    var model: String
    var totals: TokenTotals
    var share: Double

    var id: String { model }
}

struct ConversationTokenRow: Identifiable, Equatable {
    var conversationId: String
    var title: String
    var totals: TokenTotals
    var deviceName: String = ""
    var isLocalDevice: Bool = true

    var id: String { conversationId }
}

struct TokenSnapshot: Equatable {
    var range: TokenRange
    var totals: TokenTotals
    var activeConversationCount: Int
    var totalConversationCount: Int
    var dailyRows: [DailyTokenRow]
    var modelRows: [ModelTokenRow]
    var topConversations: [ConversationTokenRow]
    var updatedAt: Date?

    static func empty(range: TokenRange = .last7Days) -> TokenSnapshot {
        TokenSnapshot(
            range: range,
            totals: TokenTotals(),
            activeConversationCount: 0,
            totalConversationCount: 0,
            dailyRows: [],
            modelRows: [],
            topConversations: [],
            updatedAt: nil
        )
    }
}

struct TokenOverviewStats: Equatable {
    var totalTokens: Int64 = 0
    var netTokens: Int64 = 0
    var inputTokens: Int64 = 0
    var cacheReadTokens: Int64 = 0
    var outputTokens: Int64 = 0
    var peakDay: String = ""
    var peakDayTokens: Int64 = 0
    var longestActiveSeconds: Double = 0
    var longestConversationTitle: String = ""
    var currentStreakDays: Int = 0
    var longestStreakDays: Int = 0
    var cacheHitRate: Double = 0
    var totalCalls: Int = 0
    var totalConversations: Int = 0
    var topModels: [ModelTokenRow] = []
}

struct HeatmapDayCell: Identifiable, Equatable {
    var day: String
    var date: Date
    var totals: TokenTotals
    var level: Int // 0...4

    var id: String { day }
}

struct HeatmapWeekColumn: Identifiable, Equatable {
    var index: Int
    var monthLabel: String?
    var cells: [HeatmapDayCell?] // 7 rows (Mon...Sun)

    var id: Int { index }
}

struct WeeklyTokenBar: Identifiable, Equatable {
    var weekStart: String
    var label: String
    var totals: TokenTotals

    var id: String { weekStart }
}

struct CumulativePoint: Identifiable, Equatable {
    var day: String
    var shortLabel: String
    var cumulativeTokens: Int64
    var dayTokens: Int64

    var id: String { day }
}

struct StackedBarSegment: Identifiable, Equatable {
    var id: String
    var category: String
    var tokens: Int64
    var colorIndex: Int
}

struct StackedDayColumn: Identifiable, Equatable {
    var day: String
    var shortLabel: String
    var totalTokens: Int64
    var totals: TokenTotals
    var segments: [StackedBarSegment]

    var id: String { day }
}

struct AnalysisLegendItem: Identifiable, Equatable {
    var id: String
    var category: String
    var tokens: Int64
    var share: Double
    var colorIndex: Int
}

struct ModelSharePair: Identifiable, Equatable {
    var model: String
    var tokens: Int64

    var id: String { model }
}

struct ConversationUsageRow: Identifiable, Equatable {
    var conversationId: String
    var title: String
    var totals: TokenTotals
    var share: Double
    var activeSeconds: Double
    var topModels: [ModelSharePair]
    var deviceName: String = ""
    var isLocalDevice: Bool = true

    var id: String { conversationId }
}

struct TokenAnalysisSnapshot: Equatable {
    var startDateLabel: String = ""
    var endDateLabel: String = ""
    var canGoPrev: Bool = false
    var canGoNext: Bool = false
    var windowTotals: TokenTotals = TokenTotals()
    var columns: [StackedDayColumn] = []
    var legend: [AnalysisLegendItem] = []
    var conversations: [ConversationUsageRow] = []
}

struct WeeklyBreakdownItem: Identifiable, Equatable {
    var id: String
    var label: String
    var share: Double
    var tokens: Int64
    var extraText: String?
}

struct WeeklyUsageGroup: Identifiable, Equatable {
    var id: String // 周起始日 yyyy-MM-dd
    var rangeLabel: String // e.g. 12/21 – 12/27
    var subtitle: String
    var totalTokens: Int64
    var totalCalls: Int
    var userMessages: Int
    var toolCallCount: Int
    var sourceItems: [WeeklyBreakdownItem]
    var modelItems: [WeeklyBreakdownItem]
}

struct LineChartSeries: Identifiable, Equatable {
    var id: String
    var label: String
    var colorIndex: Int
    var values: [Int]
    var total: Int
}

struct MultiLineChartSnapshot: Equatable {
    var totalCount: Int = 0
    var metricTitle: String = ""
    var subtitleCountText: String = ""
    var dayKeys: [String] = []
    var dayLabels: [String] = []
    var series: [LineChartSeries] = []
}

struct ActiveInterval: Codable, Equatable, Sendable {
    var start: Double
    var end: Double
}

enum TokenFormat {
    static func exact(_ value: Int64) -> String {
        value.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    static func exactInt(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    static func chineseCompact(_ value: Int64) -> String {
        let absVal = abs(Double(value))
        let sign = value < 0 ? "-" : ""
        if absVal >= 100_000_000 {
            return String(format: "%@%.1f 亿", sign, absVal / 100_000_000.0)
        }
        if absVal >= 10_000 {
            let wan = absVal / 10_000.0
            if wan >= 100 {
                return String(format: "%@%.0f 万", sign, wan)
            }
            return String(format: "%@%.1f 万", sign, wan)
        }
        return exact(value)
    }

    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total == 0 {
            return "0 分"
        }
        if total < 60 {
            return "< 1 分"
        }
        if total >= 86_400 {
            let days = total / 86_400
            let hours = (total % 86_400) / 3_600
            return hours > 0 ? "\(days) 天 \(hours) 小时" : "\(days) 天"
        }
        if total >= 3_600 {
            let hours = total / 3_600
            let mins = (total % 3_600) / 60
            return mins > 0 ? "\(hours) 小时 \(mins) 分" : "\(hours) 小时"
        }
        return "\(total / 60) 分"
    }

    static func percent(_ ratio: Double) -> String {
        String(format: "%.1f%%", ratio * 100.0)
    }

    static func sharePercent(_ ratio: Double) -> String {
        if ratio <= 0 {
            return "0%"
        }
        if ratio < 0.001 {
            return "<0.1%"
        }
        return String(format: "%.1f%%", ratio * 100.0)
    }

    static func compactModelName(_ raw: String) -> String {
        if raw.hasPrefix("gemini-") {
            return String(raw.dropFirst("gemini-".count))
        }
        return raw
    }
}

enum DockFontRole: Sendable {
    case text
    case rounded
    case mono
}

enum DockFontPreset: String, CaseIterable, Identifiable, Sendable {
    case system
    case rounded
    case serif
    case mono

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "系统"
        case .rounded: return "圆润"
        case .serif: return "衬线"
        case .mono: return "等宽"
        }
    }
}

enum DockTypography {
    static let customPrefix = "custom:"

    static func customChoiceValue(for family: String) -> String {
        "\(customPrefix)\(family)"
    }

    static func customFamilyName(from choice: String) -> String? {
        guard choice.hasPrefix(customPrefix) else { return nil }
        let name = String(choice.dropFirst(customPrefix.count))
        return name.isEmpty ? nil : name
    }

    static func displayName(for choice: String) -> String {
        if let family = customFamilyName(from: choice) {
            return family
        }
        if let preset = DockFontPreset(rawValue: choice) {
            return preset.label
        }
        return DockFontPreset.system.label
    }

    static func font(
        size: CGFloat,
        weight: Font.Weight = .regular,
        role: DockFontRole = .text,
        scale: CGFloat = 1.0,
        choice: String = DockFontPreset.system.rawValue
    ) -> Font {
        let scaled = (size * scale * 2).rounded() / 2
        if let family = customFamilyName(from: choice) {
            return Font.custom(family, fixedSize: scaled).weight(weight)
        }
        let preset = DockFontPreset(rawValue: choice) ?? .system
        let design: Font.Design
        switch preset {
        case .system:
            switch role {
            case .text: design = .default
            case .rounded: design = .rounded
            case .mono: design = .monospaced
            }
        case .rounded:
            design = (role == .mono) ? .monospaced : .rounded
        case .serif:
            design = (role == .mono) ? .monospaced : .serif
        case .mono:
            design = .monospaced
        }
        return .system(size: scaled, weight: weight, design: design)
    }
}

enum AppMetadata {
    static let version = "2.0.3"
    static let repoURLString = "https://github.com/kltro/AgyTodo"
}

enum CapsuleDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case minimizedOnly
    case always
    case hidden

    var id: String { rawValue }

    var label: String {
        switch self {
        case .minimizedOnly: return "仅最小化显示"
        case .always: return "始终显示"
        case .hidden: return "不显示"
        }
    }

    var shortLabel: String {
        switch self {
        case .minimizedOnly: return "最小化时"
        case .always: return "常驻"
        case .hidden: return "隐藏"
        }
    }
}

enum CapsuleTokenMetric: String, CaseIterable, Identifiable, Sendable {
    case todayTotal
    case allTotal
    case todayNet

    var id: String { rawValue }

    var label: String {
        switch self {
        case .todayTotal: return "今日总 Token"
        case .allTotal: return "累计总 Token"
        case .todayNet: return "今日净消耗"
        }
    }

    var shortLabel: String {
        switch self {
        case .todayTotal: return "今日总"
        case .allTotal: return "累计总"
        case .todayNet: return "今日净"
        }
    }
}

enum HoverTokenPreviewRange: String, CaseIterable, Identifiable, Sendable {
    case today
    case last7Days
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: return "今日"
        case .last7Days: return "近 7 天"
        case .all: return "全部"
        }
    }
}

struct GlobalTokenPreviewBundle: Equatable {
    var today: TokenSnapshot
    var last7Days: TokenSnapshot
    var all: TokenSnapshot
    var deviceCount: Int
    var scopeLabel: String

    static let empty = GlobalTokenPreviewBundle(
        today: .empty(range: .today),
        last7Days: .empty(range: .last7Days),
        all: .empty(range: .all),
        deviceCount: 1,
        scopeLabel: "本机"
    )

    func snapshot(for range: HoverTokenPreviewRange) -> TokenSnapshot {
        switch range {
        case .today: return today
        case .last7Days: return last7Days
        case .all: return all
        }
    }
}
