import Foundation
import SwiftUI

enum TodoPriority: String, Codable, CaseIterable, Identifiable {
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

struct ChecklistItem: Codable, Identifiable, Equatable {
    var id: String
    var text: String
    var done: Bool
}

struct ExternalLink: Codable, Identifiable, Equatable {
    var id: String { "\(title)|\(url)" }
    var title: String
    var url: String
}

struct TodoItem: Codable, Identifiable, Equatable {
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
    var createdAt: String
    var updatedAt: String

    var doneCheckCount: Int {
        checklist.filter(\.done).count
    }
}

struct TodoFile: Codable {
    var version: Int
    var items: [TodoItem]
}

enum WindowMode: String, CaseIterable {
    case desktop
    case floating
    case normal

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

struct TokenTotals: Codable, Equatable {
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

enum TokenFormat {
    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f
    }()

    static func exact(_ value: Int64) -> String {
        numberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func exactInt(_ value: Int) -> String {
        numberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func compact(_ value: Int64) -> String {
        let absVal = abs(Double(value))
        let sign = value < 0 ? "-" : ""
        if absVal >= 1_000_000_000 {
            return String(format: "%@%.2fB", sign, absVal / 1_000_000_000.0)
        }
        if absVal >= 1_000_000 {
            return String(format: "%@%.1fM", sign, absVal / 1_000_000.0)
        }
        if absVal >= 1_000 {
            return String(format: "%@%.1fK", sign, absVal / 1_000.0)
        }
        return "\(value)"
    }

    static func percent(_ ratio: Double) -> String {
        String(format: "%.1f%%", ratio * 100.0)
    }
}
