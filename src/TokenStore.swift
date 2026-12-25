import Foundation
import SwiftUI

struct DayTokenBucket: Codable, Equatable {
    var totals: TokenTotals = TokenTotals()
    var byModel: [String: TokenTotals] = [:]
    var userMessages: Int = 0
    var toolCalls: [String: Int] = [:]
}

struct CachedTranscriptEntry: Codable, Equatable {
    var mtime: Double
    var fileSize: UInt64
    var activeSeconds: Double
    var byDay: [String: DayTokenBucket]
}

struct TokenCacheFile: Codable {
    var version: Int
    var files: [String: CachedTranscriptEntry]
}

private struct ConversationMeta: Decodable {
    let conversation_id: String
    let title: String?
    let parent_conversation_id: String?
}

final class TokenStore: ObservableObject {
    static let brainDirURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
    static let summaryDBURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity/conversation_summaries.db")
    static let cacheDirURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/todo", isDirectory: true)
    static let cacheFileURL = cacheDirURL.appendingPathComponent("token_cache.json")

    private static let cacheVersion = 3
    private static let maxActiveGapSeconds: TimeInterval = 1800 // 相邻事件间隔 > 30 分钟不计入活跃时长

    @Published var subTab: TokenSubTab = .stats
    @Published var selectedRange: TokenRange = .last7Days {
        didSet {
            if selectedRange != oldValue {
                rebuildRangeSnapshot()
            }
        }
    }
    @Published var metricMode: TokenMetricMode = .total
    @Published var activityMode: TokenActivityViewMode = .daily
    @Published var analysisWindow: TokenAnalysisWindow = .days7 {
        didSet {
            if analysisWindow != oldValue {
                windowOffset = 0
                rebuildAnalysis()
            }
        }
    }
    @Published var analysisDimension: TokenAnalysisDimension = .source {
        didSet {
            if analysisDimension != oldValue {
                rebuildAnalysis()
            }
        }
    }
    @Published var windowOffset: Int = 0
    @Published var toolWindow: TokenAnalysisWindow = .days7 {
        didSet {
            if toolWindow != oldValue {
                rebuildToolChart()
            }
        }
    }
    @Published var messageWindow: TokenAnalysisWindow = .days7 {
        didSet {
            if messageWindow != oldValue {
                rebuildMessageChart()
            }
        }
    }
    @Published var messageDimension: MessageChartDimension = .model {
        didSet {
            if messageDimension != oldValue {
                rebuildMessageChart()
            }
        }
    }

    @Published var isScanning: Bool = false
    @Published var lastError: String? = nil
    @Published var lastUpdatedAt: Date? = nil

    @Published var snapshot: TokenSnapshot = .empty(range: .last7Days)
    @Published var overview: TokenOverviewStats = TokenOverviewStats()
    @Published var heatmapWeeks: [HeatmapWeekColumn] = []
    @Published var weeklyBars: [WeeklyTokenBar] = []
    @Published var cumulativePoints: [CumulativePoint] = []
    @Published var analysis: TokenAnalysisSnapshot = TokenAnalysisSnapshot()
    @Published var weeklyGroups: [WeeklyUsageGroup] = []
    @Published var toolActivityChart: MultiLineChartSnapshot = MultiLineChartSnapshot()
    @Published var messageActivityChart: MultiLineChartSnapshot = MultiLineChartSnapshot()

    private var cachedFiles: [String: CachedTranscriptEntry] = [:]
    private var conversationTitles: [String: String] = [:]
    private var conversationParents: [String: String] = [:]
    private var hasLoadedOnce = false
    private let scanQueue = DispatchQueue(label: "com.agydock.token-scanner", qos: .utility)

    private static let gregorianCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2 // 周一
        cal.timeZone = .current
        return cal
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let slashDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy/MM/dd"
        return f
    }()

    private static let cnShortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .current
        f.dateFormat = "M月d日"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let isoWithFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    func refreshIfNeeded() {
        guard !hasLoadedOnce else { return }
        hasLoadedOnce = true
        refresh(forceFullRescan: false)
    }

    func refresh(forceFullRescan: Bool = false) {
        guard !isScanning else { return }
        isScanning = true
        lastError = nil
        hasLoadedOnce = true

        scanQueue.async { [weak self] in
            guard let self else { return }
            let result = Self.performScan(forceFullRescan: forceFullRescan)
            DispatchQueue.main.async {
                self.cachedFiles = result.files
                self.conversationTitles = result.titles
                self.conversationParents = result.parents
                self.lastUpdatedAt = Date()
                self.isScanning = false
                self.rebuildAll()
            }
        }
    }

    func stepWindow(delta: Int) {
        // delta = +1 往前翻（更早），delta = -1 往后翻（更近）
        let next = max(0, windowOffset + delta)
        if next != windowOffset {
            windowOffset = next
            rebuildAnalysis()
        }
    }

    var lastUpdatedText: String {
        guard let date = lastUpdatedAt else { return "尚未扫描" }
        return "更新于 \(Self.timeFormatter.string(from: date))"
    }

    func buildSummaryText() -> String {
        if subTab == .stats {
            let s = snapshot
            var lines: [String] = []
            lines.append("Antigravity Token 统计（\(s.range.label)）")
            lines.append("- 总 Token：\(TokenFormat.exact(s.totals.totalTokens))（\(TokenFormat.chineseCompact(s.totals.totalTokens))）")
            lines.append("- 净消耗（新输入+输出）：\(TokenFormat.exact(s.totals.netTokens))（入 \(TokenFormat.exact(s.totals.inputTokens)) · 出 \(TokenFormat.exact(s.totals.outputTokens))）")
            lines.append("- 缓存读取：\(TokenFormat.exact(s.totals.cacheReadTokens))（命中率 \(TokenFormat.percent(s.totals.cacheHitRate))）")
            lines.append("- 调用次数：\(TokenFormat.exactInt(s.totals.calls)) · 覆盖会话：\(s.activeConversationCount)（本地共 \(s.totalConversationCount)）")

            if !s.dailyRows.isEmpty {
                lines.append("")
                lines.append("每日明细：")
                for row in s.dailyRows.prefix(7) {
                    lines.append("- \(row.day)：总 \(TokenFormat.exact(row.totals.totalTokens)) | 入 \(TokenFormat.exact(row.totals.inputTokens)) | 缓存 \(TokenFormat.exact(row.totals.cacheReadTokens)) | 出 \(TokenFormat.exact(row.totals.outputTokens)) | \(TokenFormat.exactInt(row.totals.calls)) 次")
                }
            }

            if !s.modelRows.isEmpty {
                lines.append("")
                lines.append("模型分布（Top 6）：")
                for row in s.modelRows.prefix(6) {
                    lines.append("- \(row.model)：\(TokenFormat.exact(row.totals.totalTokens))（\(TokenFormat.percent(row.share))）")
                }
            }
            return lines.joined(separator: "\n")
        }

        let o = overview
        var lines: [String] = []
        lines.append("Antigravity 使用统计（本地 \(o.totalConversations) 个会话）")
        lines.append("- 累计 Token：\(TokenFormat.chineseCompact(o.totalTokens))（\(TokenFormat.exact(o.totalTokens))）")
        lines.append("- 净消耗（新输入+输出）：\(TokenFormat.chineseCompact(o.netTokens))（入 \(TokenFormat.chineseCompact(o.inputTokens)) · 出 \(TokenFormat.chineseCompact(o.outputTokens))）")
        lines.append("- 峰值日：\(o.peakDay)（\(TokenFormat.chineseCompact(o.peakDayTokens))）")
        lines.append("- 最长聊天时长：\(TokenFormat.duration(o.longestActiveSeconds))")
        lines.append("- 连续天数：当前 \(o.currentStreakDays) 天 / 最长 \(o.longestStreakDays) 天")
        lines.append("- 缓存命中率：\(TokenFormat.percent(o.cacheHitRate))（共 \(TokenFormat.exactInt(o.totalCalls)) 次调用）")

        if !analysis.startDateLabel.isEmpty {
            lines.append("")
            lines.append("当前分析窗口（\(analysis.startDateLabel) – \(analysis.endDateLabel)）：\(TokenFormat.chineseCompact(analysis.windowTotals.totalTokens))")
            for item in analysis.legend.prefix(6) {
                lines.append("- \(item.category)：\(TokenFormat.sharePercent(item.share))（\(TokenFormat.chineseCompact(item.tokens))）")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func rebuildAll() {
        rebuildRangeSnapshot()
        let built = Self.buildOverviewBundle(
            files: cachedFiles,
            titles: conversationTitles,
            parents: conversationParents
        )
        overview = built.overview
        heatmapWeeks = built.heatmapWeeks
        weeklyBars = built.weeklyBars
        cumulativePoints = built.cumulativePoints
        weeklyGroups = Self.buildWeeklyGroups(files: cachedFiles, parents: conversationParents)
        rebuildAnalysis()
        rebuildToolChart()
        rebuildMessageChart()
    }

    private func rebuildRangeSnapshot() {
        snapshot = Self.aggregateRange(
            files: cachedFiles,
            titles: conversationTitles,
            parents: conversationParents,
            range: selectedRange,
            updatedAt: lastUpdatedAt
        )
    }

    private func rebuildAnalysis() {
        analysis = Self.buildAnalysisSnapshot(
            files: cachedFiles,
            titles: conversationTitles,
            parents: conversationParents,
            window: analysisWindow,
            offset: windowOffset,
            dimension: analysisDimension
        )
    }

    private func rebuildToolChart() {
        toolActivityChart = Self.buildToolActivityChart(files: cachedFiles, window: toolWindow)
    }

    private func rebuildMessageChart() {
        messageActivityChart = Self.buildMessageActivityChart(
            files: cachedFiles,
            parents: conversationParents,
            window: messageWindow,
            dimension: messageDimension
        )
    }

    static func runVerificationDump() {
        let t0 = CFAbsoluteTimeGetCurrent()
        let result = performScan(forceFullRescan: false)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let built = buildOverviewBundle(files: result.files, titles: result.titles, parents: result.parents)
        let snap7 = buildAnalysisSnapshot(
            files: result.files,
            titles: result.titles,
            parents: result.parents,
            window: .days7,
            offset: 0,
            dimension: .source
        )
        let weeks = buildWeeklyGroups(files: result.files, parents: result.parents)
        let tool7 = buildToolActivityChart(files: result.files, window: .days7)
        let msg7 = buildMessageActivityChart(files: result.files, parents: result.parents, window: .days7, dimension: .model)
        let o = built.overview
        print(String(format: "SCAN_MS=%.1f FILES=%d RESCANNED=%d", elapsedMs, result.files.count, result.rescannedCount))
        print("OVERVIEW total=\(o.totalTokens) (\(TokenFormat.chineseCompact(o.totalTokens))) calls=\(o.totalCalls) peak=\(o.peakDay):\(o.peakDayTokens) (\(TokenFormat.chineseCompact(o.peakDayTokens)))")
        print("STREAK current=\(o.currentStreakDays) longest=\(o.longestStreakDays) hit=\(TokenFormat.percent(o.cacheHitRate))")
        print("LONGEST_CHAT duration=\(TokenFormat.duration(o.longestActiveSeconds)) title=\(o.longestConversationTitle)")
        print("HEATMAP weeks=\(built.heatmapWeeks.count) weeklyBars=\(built.weeklyBars.count) cumPoints=\(built.cumulativePoints.count)")
        print("ANALYSIS_7D \(snap7.startDateLabel)-\(snap7.endDateLabel) total=\(snap7.windowTotals.totalTokens)")
        for item in snap7.legend {
            print("  SOURCE \(item.category) \(TokenFormat.sharePercent(item.share)) tokens=\(item.tokens)")
        }
        print("WEEKLY_GROUPS count=\(weeks.count)")
        if let latestWeek = weeks.first {
            print("  LATEST_WEEK \(latestWeek.rangeLabel) tokens=\(latestWeek.totalTokens) calls=\(latestWeek.totalCalls) tools=\(latestWeek.toolCallCount) msgs=\(latestWeek.userMessages)")
        }
        print("TOOL_7D total=\(tool7.totalCount) series=\(tool7.series.map { "\($0.label):\($0.total)" }.joined(separator: ", "))")
        print("MSG_7D total=\(msg7.totalCount) (\(msg7.subtitleCountText)) series=\(msg7.series.map { "\($0.label):\($0.total)" }.joined(separator: ", "))")
    }

    private struct ScanResult {
        var files: [String: CachedTranscriptEntry]
        var titles: [String: String]
        var parents: [String: String]
        var rescannedCount: Int
    }

    private struct OverviewBundle {
        var overview: TokenOverviewStats
        var heatmapWeeks: [HeatmapWeekColumn]
        var weeklyBars: [WeeklyTokenBar]
        var cumulativePoints: [CumulativePoint]
    }

    private static func loadCache() -> [String: CachedTranscriptEntry] {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let decoded = try? JSONDecoder().decode(TokenCacheFile.self, from: data),
              decoded.version == cacheVersion else {
            return [:]
        }
        return decoded.files
    }

    private static func saveCache(_ files: [String: CachedTranscriptEntry]) {
        try? FileManager.default.createDirectory(at: cacheDirURL, withIntermediateDirectories: true)
        let payload = TokenCacheFile(version: cacheVersion, files: files)
        guard let encoded = try? JSONEncoder().encode(payload) else { return }
        let tmpURL = cacheDirURL.appendingPathComponent(".token_cache.\(ProcessInfo.processInfo.processIdentifier).tmp")
        do {
            try encoded.write(to: tmpURL, options: .atomic)
            _ = try FileManager.default.replaceItemAt(cacheFileURL, withItemAt: tmpURL)
        } catch {
            try? encoded.write(to: cacheFileURL, options: .atomic)
            try? FileManager.default.removeItem(at: tmpURL)
        }
    }

    private static func performScan(forceFullRescan: Bool) -> ScanResult {
        let fm = FileManager.default
        let previousCache = forceFullRescan ? [:] : loadCache()
        var nextCache: [String: CachedTranscriptEntry] = [:]
        var rescanned = 0
        var didChange = forceFullRescan

        if let convDirs = try? fm.contentsOfDirectory(
            at: brainDirURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dirURL in convDirs {
                let convId = dirURL.lastPathComponent
                let logURL = dirURL
                    .appendingPathComponent(".system_generated", isDirectory: true)
                    .appendingPathComponent("logs", isDirectory: true)
                    .appendingPathComponent("transcript.jsonl")

                guard let attrs = try? fm.attributesOfItem(atPath: logURL.path) else {
                    continue
                }
                let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0

                if let cached = previousCache[convId],
                   cached.fileSize == fileSize,
                   abs(cached.mtime - mtime) < 0.001 {
                    nextCache[convId] = cached
                } else {
                    let parsed = parseTranscriptFile(atPath: logURL.path)
                    nextCache[convId] = CachedTranscriptEntry(
                        mtime: mtime,
                        fileSize: fileSize,
                        activeSeconds: parsed.activeSeconds,
                        byDay: parsed.byDay
                    )
                    rescanned += 1
                    didChange = true
                }
            }
        }

        if nextCache.count != previousCache.count {
            didChange = true
        }
        if didChange {
            saveCache(nextCache)
        }

        let (titles, parents) = loadConversationMetadata()
        return ScanResult(files: nextCache, titles: titles, parents: parents, rescannedCount: rescanned)
    }

    private static func parseTranscriptFile(atPath path: String) -> (byDay: [String: DayTokenBucket], activeSeconds: Double) {
        guard let file = fopen(path, "r") else { return ([:], 0) }
        defer { fclose(file) }

        var byDay: [String: DayTokenBucket] = [:]
        var activeSeconds: Double = 0
        var lastEventDate: Date? = nil
        var linePtr: UnsafeMutablePointer<CChar>? = nil
        var capacity: Int = 0
        defer {
            if let ptr = linePtr {
                free(ptr)
            }
        }

        while true {
            let length = getline(&linePtr, &capacity, file)
            if length <= 0 {
                break
            }
            guard let ptr = linePtr else { continue }
            let isPlanner = strstr(ptr, "\"PLANNER_RESPONSE\"") != nil
            let isCheckpoint = !isPlanner && strstr(ptr, "\"CHECKPOINT\"") != nil
            let isUserInput = !isPlanner && !isCheckpoint && strstr(ptr, "\"USER_INPUT\"") != nil
            if !isPlanner && !isCheckpoint && !isUserInput {
                continue
            }

            let data = Data(bytesNoCopy: ptr, count: length, deallocator: .none)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String,
                  type == "PLANNER_RESPONSE" || type == "CHECKPOINT" || type == "USER_INPUT" else {
                continue
            }

            let dayKey: String
            if let ts = obj["created_at"] as? String, let parsed = parseISODate(ts) {
                dayKey = dayFormatter.string(from: parsed)
                if type != "USER_INPUT" {
                    if let prev = lastEventDate {
                        let gap = parsed.timeIntervalSince(prev)
                        if gap > 0 && gap <= maxActiveGapSeconds {
                            activeSeconds += gap
                        }
                    }
                    if lastEventDate == nil || parsed > lastEventDate! {
                        lastEventDate = parsed
                    }
                }
            } else {
                dayKey = "unknown"
            }

            var bucket = byDay[dayKey] ?? DayTokenBucket()

            if type == "USER_INPUT" {
                bucket.userMessages += 1
                byDay[dayKey] = bucket
                continue
            }

            let inp = int64Value(obj["input_tokens"])
            let cache = int64Value(obj["cache_read_tokens"])
            let out = int64Value(obj["output_tokens"])

            let rawModel = (obj["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let model: String
            if !rawModel.isEmpty {
                model = rawModel
            } else if type == "CHECKPOINT" {
                model = "(checkpoint)"
            } else {
                model = "(unknown)"
            }

            bucket.totals.add(input: inp, cacheRead: cache, output: out)
            var modelTotals = bucket.byModel[model] ?? TokenTotals()
            modelTotals.add(input: inp, cacheRead: cache, output: out)
            bucket.byModel[model] = modelTotals

            if type == "PLANNER_RESPONSE", let toolCalls = obj["tool_calls"] as? [[String: Any]] {
                for call in toolCalls {
                    if let name = (call["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !name.isEmpty {
                        bucket.toolCalls[name, default: 0] += 1
                    }
                }
            }

            byDay[dayKey] = bucket
        }

        return (byDay, activeSeconds)
    }

    private static func int64Value(_ raw: Any?) -> Int64 {
        if let n = raw as? NSNumber { return n.int64Value }
        if let i = raw as? Int64 { return i }
        if let i = raw as? Int { return Int64(i) }
        return 0
    }

    private static func parseISODate(_ value: String) -> Date? {
        if let d = isoWithFrac.date(from: value) {
            return d
        }
        return isoBasic.date(from: value)
    }

    private static func loadConversationMetadata() -> ([String: String], [String: String]) {
        guard FileManager.default.fileExists(atPath: summaryDBURL.path) else {
            return ([:], [:])
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        proc.arguments = [
            "-cmd", ".timeout 5000",
            "-cmd", "PRAGMA query_only = ON;",
            "-json",
            summaryDBURL.path,
            "SELECT conversation_id, title, parent_conversation_id FROM conversation_summaries;"
        ]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()

        do {
            try proc.run()
        } catch {
            return ([:], [:])
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              !data.isEmpty,
              let rows = try? JSONDecoder().decode([ConversationMeta].self, from: data) else {
            return ([:], [:])
        }

        var titles: [String: String] = [:]
        var parents: [String: String] = [:]
        for row in rows {
            if let t = row.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                titles[row.conversation_id] = t
            }
            if let p = row.parent_conversation_id?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
                parents[row.conversation_id] = p
            }
        }
        return (titles, parents)
    }

    private static func resolveRootConversationID(for convId: String, parents: [String: String]) -> String {
        var current = convId
        var visited = Set<String>([current])
        while let parent = parents[current], !parent.isEmpty, visited.insert(parent).inserted {
            current = parent
        }
        return current
    }

    private static func buildOverviewBundle(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String]
    ) -> OverviewBundle {
        var overall = TokenTotals()
        var byDay: [String: TokenTotals] = [:]
        var byModel: [String: TokenTotals] = [:]
        var activeByRoot: [String: Double] = [:]

        for (convId, entry) in files {
            let rootId = resolveRootConversationID(for: convId, parents: parents)
            activeByRoot[rootId, default: 0] += entry.activeSeconds

            for (day, bucket) in entry.byDay {
                overall.add(bucket.totals)
                if day != "unknown" {
                    var dt = byDay[day] ?? TokenTotals()
                    dt.add(bucket.totals)
                    byDay[day] = dt
                }
                for (model, mt) in bucket.byModel {
                    var agg = byModel[model] ?? TokenTotals()
                    agg.add(mt)
                    byModel[model] = agg
                }
            }
        }

        // Peak day
        var peakDay = ""
        var peakTokens: Int64 = 0
        for (day, tot) in byDay where tot.totalTokens > peakTokens {
            peakTokens = tot.totalTokens
            peakDay = day
        }

        // Longest active chat
        var longestId = ""
        var longestSecs: Double = 0
        for (rootId, secs) in activeByRoot where secs > longestSecs {
            longestSecs = secs
            longestId = rootId
        }
        let longestTitle = longestId.isEmpty ? "" : (titles[longestId] ?? String(longestId.prefix(8)))

        // Streaks
        let cal = gregorianCalendar
        let activeDayKeys = Set(byDay.filter { $0.value.totalTokens > 0 }.keys)
        let sortedActiveDates = activeDayKeys.compactMap { dayFormatter.date(from: $0) }.sorted()

        var longestStreak = 0
        var run = 0
        var prevDate: Date? = nil
        for d in sortedActiveDates {
            if let prev = prevDate,
               let diff = cal.dateComponents([.day], from: cal.startOfDay(for: prev), to: cal.startOfDay(for: d)).day,
               diff == 1 {
                run += 1
            } else {
                run = 1
            }
            longestStreak = max(longestStreak, run)
            prevDate = d
        }

        var currentStreak = 0
        let today = cal.startOfDay(for: Date())
        var cursor = today
        if !activeDayKeys.contains(dayFormatter.string(from: cursor)) {
            if let yesterday = cal.date(byAdding: .day, value: -1, to: today) {
                cursor = yesterday
            }
        }
        while activeDayKeys.contains(dayFormatter.string(from: cursor)) {
            currentStreak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        // Top models
        let denom = max(Int64(1), overall.totalTokens)
        let topModels = byModel
            .map { ModelTokenRow(model: $0.key, totals: $0.value, share: Double($0.value.totalTokens) / Double(denom)) }
            .sorted { $0.totals.totalTokens > $1.totals.totalTokens }

        // Heatmap: 26 weeks aligned Monday...Sunday ending this week
        let nonZeroSorted = byDay.values.map(\.totalTokens).filter { $0 > 0 }.sorted()
        let q25 = percentile(nonZeroSorted, p: 0.25)
        let q50 = percentile(nonZeroSorted, p: 0.50)
        let q75 = percentile(nonZeroSorted, p: 0.75)

        func heatLevel(for tokens: Int64) -> Int {
            guard tokens > 0 else { return 0 }
            if tokens <= q25 { return 1 }
            if tokens <= q50 { return 2 }
            if tokens <= q75 { return 3 }
            return 4
        }

        let weekCount = 26
        let currentWeekInterval = cal.dateInterval(of: .weekOfYear, for: today)
        let currentWeekStart = currentWeekInterval?.start ?? today
        var heatmapWeeks: [HeatmapWeekColumn] = []
        var lastLabeledMonth = -1

        for idx in 0..<weekCount {
            let offsetWeeks = idx - (weekCount - 1)
            guard let weekStart = cal.date(byAdding: .weekOfYear, value: offsetWeeks, to: currentWeekStart) else { continue }
            var cells: [HeatmapDayCell?] = []
            var monthLabel: String? = nil

            for dayIdx in 0..<7 {
                guard let date = cal.date(byAdding: .day, value: dayIdx, to: weekStart) else {
                    cells.append(nil)
                    continue
                }
                if date > today {
                    cells.append(nil)
                    continue
                }
                let dayKey = dayFormatter.string(from: date)
                let tot = byDay[dayKey] ?? TokenTotals()
                cells.append(HeatmapDayCell(day: dayKey, date: date, totals: tot, level: heatLevel(for: tot.totalTokens)))

                let m = cal.component(.month, from: date)
                let dom = cal.component(.day, from: date)
                if dom <= 7 && m != lastLabeledMonth && monthLabel == nil {
                    monthLabel = "\(m)月"
                    lastLabeledMonth = m
                }
            }
            if idx == 0 && monthLabel == nil, let firstDate = cells.compactMap({ $0?.date }).first {
                let m = cal.component(.month, from: firstDate)
                monthLabel = "\(m)月"
                lastLabeledMonth = m
            }
            heatmapWeeks.append(HeatmapWeekColumn(index: idx, monthLabel: monthLabel, cells: cells))
        }

        // Weekly bars: last 12 weeks
        var weeklyBars: [WeeklyTokenBar] = []
        for idx in 0..<12 {
            let offsetWeeks = idx - 11
            guard let weekStart = cal.date(byAdding: .weekOfYear, value: offsetWeeks, to: currentWeekStart) else { continue }
            var wTot = TokenTotals()
            for dayIdx in 0..<7 {
                if let date = cal.date(byAdding: .day, value: dayIdx, to: weekStart) {
                    let key = dayFormatter.string(from: date)
                    if let dt = byDay[key] {
                        wTot.add(dt)
                    }
                }
            }
            let startKey = dayFormatter.string(from: weekStart)
            let label = "\(cal.component(.month, from: weekStart))/\(cal.component(.day, from: weekStart))"
            weeklyBars.append(WeeklyTokenBar(weekStart: startKey, label: label, totals: wTot))
        }

        // Cumulative curve across all recorded days (or last 60 days if huge)
        let sortedAllDays = byDay.keys.sorted()
        var running: Int64 = 0
        var cumPoints: [CumulativePoint] = []
        for day in sortedAllDays {
            let dt = byDay[day]?.totalTokens ?? 0
            running += dt
            let short = day.count >= 10 ? String(day.suffix(5)) : day
            cumPoints.append(CumulativePoint(day: day, shortLabel: short, cumulativeTokens: running, dayTokens: dt))
        }

        let overview = TokenOverviewStats(
            totalTokens: overall.totalTokens,
            netTokens: overall.netTokens,
            inputTokens: overall.inputTokens,
            cacheReadTokens: overall.cacheReadTokens,
            outputTokens: overall.outputTokens,
            peakDay: peakDay,
            peakDayTokens: peakTokens,
            longestActiveSeconds: longestSecs,
            longestConversationTitle: longestTitle,
            currentStreakDays: currentStreak,
            longestStreakDays: longestStreak,
            cacheHitRate: overall.cacheHitRate,
            totalCalls: overall.calls,
            totalConversations: files.count,
            topModels: topModels
        )

        return OverviewBundle(
            overview: overview,
            heatmapWeeks: heatmapWeeks,
            weeklyBars: weeklyBars,
            cumulativePoints: cumPoints
        )
    }

    private static func percentile(_ sorted: [Int64], p: Double) -> Int64 {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))
        return sorted[idx]
    }

    private static func buildAnalysisSnapshot(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String],
        window: TokenAnalysisWindow,
        offset: Int,
        dimension: TokenAnalysisDimension
    ) -> TokenAnalysisSnapshot {
        let cal = gregorianCalendar
        let today = cal.startOfDay(for: Date())
        let daysCount = window.rawValue
        guard let endDate = cal.date(byAdding: .day, value: -(offset * daysCount), to: today),
              let startDate = cal.date(byAdding: .day, value: -(daysCount - 1), to: endDate) else {
            return TokenAnalysisSnapshot()
        }

        var dayKeys: [String] = []
        var dayDates: [Date] = []
        for i in 0..<daysCount {
            if let d = cal.date(byAdding: .day, value: i, to: startDate) {
                dayDates.append(d)
                dayKeys.append(dayFormatter.string(from: d))
            }
        }
        let dayKeySet = Set(dayKeys)

        var windowTotals = TokenTotals()
        var dayTotalsMap: [String: TokenTotals] = [:]
        var categoryByDay: [String: [String: Int64]] = [:]
        var categoryTotals: [String: Int64] = [:]

        var convTotals: [String: TokenTotals] = [:]
        var convActive: [String: Double] = [:]
        var convModels: [String: [String: Int64]] = [:]

        for (convId, entry) in files {
            let hasParent = !(parents[convId]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let rootId = resolveRootConversationID(for: convId, parents: parents)
            var touchedInWindow = false

            for (day, bucket) in entry.byDay where dayKeySet.contains(day) {
                touchedInWindow = true
                windowTotals.add(bucket.totals)

                var dt = dayTotalsMap[day] ?? TokenTotals()
                dt.add(bucket.totals)
                dayTotalsMap[day] = dt

                var ct = convTotals[rootId] ?? TokenTotals()
                ct.add(bucket.totals)
                convTotals[rootId] = ct

                var dayCats = categoryByDay[day] ?? [:]

                switch dimension {
                case .source:
                    for (model, mt) in bucket.byModel {
                        let cat: String
                        if model == "(checkpoint)" {
                            cat = "上下文压缩"
                        } else if hasParent {
                            cat = "子智能体"
                        } else {
                            cat = "聊天"
                        }
                        let v = mt.totalTokens
                        dayCats[cat, default: 0] += v
                        categoryTotals[cat, default: 0] += v
                    }
                case .model:
                    for (model, mt) in bucket.byModel {
                        let v = mt.totalTokens
                        dayCats[model, default: 0] += v
                        categoryTotals[model, default: 0] += v
                    }
                case .tokenType:
                    dayCats["缓存读取", default: 0] += bucket.totals.cacheReadTokens
                    dayCats["新输入", default: 0] += bucket.totals.inputTokens
                    dayCats["输出", default: 0] += bucket.totals.outputTokens
                    categoryTotals["缓存读取", default: 0] += bucket.totals.cacheReadTokens
                    categoryTotals["新输入", default: 0] += bucket.totals.inputTokens
                    categoryTotals["输出", default: 0] += bucket.totals.outputTokens
                }

                categoryByDay[day] = dayCats

                var cm = convModels[rootId] ?? [:]
                for (model, mt) in bucket.byModel {
                    cm[model, default: 0] += mt.totalTokens
                }
                convModels[rootId] = cm
            }

            if touchedInWindow {
                convActive[rootId, default: 0] += entry.activeSeconds
            }
        }

        // Fixed category order for source & tokenType; top 5 + 其他 for model
        let orderedCategories: [String]
        let remapOther: Bool
        switch dimension {
        case .source:
            orderedCategories = ["聊天", "子智能体", "上下文压缩"]
            remapOther = false
        case .tokenType:
            orderedCategories = ["缓存读取", "新输入", "输出"]
            remapOther = false
        case .model:
            let sortedModels = categoryTotals.sorted { $0.value > $1.value }.map(\.key)
            if sortedModels.count > 5 {
                orderedCategories = Array(sortedModels.prefix(5)) + ["其他"]
                remapOther = true
            } else {
                orderedCategories = sortedModels
                remapOther = false
            }
        }

        let topModelSet = Set(orderedCategories.filter { $0 != "其他" })
        var finalCatTotals: [String: Int64] = [:]
        for cat in orderedCategories {
            finalCatTotals[cat] = 0
        }
        for (cat, val) in categoryTotals {
            if remapOther && !topModelSet.contains(cat) {
                finalCatTotals["其他", default: 0] += val
            } else {
                finalCatTotals[cat, default: 0] += val
            }
        }

        let denom = max(Int64(1), windowTotals.totalTokens)
        let legend: [AnalysisLegendItem] = orderedCategories.enumerated().compactMap { idx, cat in
            let val = finalCatTotals[cat] ?? 0
            if dimension == .model && val == 0 { return nil }
            return AnalysisLegendItem(
                id: cat,
                category: cat,
                tokens: val,
                share: Double(val) / Double(denom),
                colorIndex: idx
            )
        }

        let columns: [StackedDayColumn] = zip(dayKeys, dayDates).map { key, date in
            let dt = dayTotalsMap[key] ?? TokenTotals()
            let rawCats = categoryByDay[key] ?? [:]
            var mergedCats: [String: Int64] = [:]
            for (cat, val) in rawCats {
                if remapOther && !topModelSet.contains(cat) {
                    mergedCats["其他", default: 0] += val
                } else {
                    mergedCats[cat, default: 0] += val
                }
            }
            let segments: [StackedBarSegment] = orderedCategories.enumerated().compactMap { idx, cat in
                let val = mergedCats[cat] ?? 0
                guard val > 0 else { return nil }
                return StackedBarSegment(id: "\(key)-\(cat)", category: cat, tokens: val, colorIndex: idx)
            }
            return StackedDayColumn(
                day: key,
                shortLabel: cnShortDayFormatter.string(from: date),
                totalTokens: dt.totalTokens,
                totals: dt,
                segments: segments
            )
        }

        let conversations: [ConversationUsageRow] = convTotals
            .map { rootId, totals in
                let title = titles[rootId] ?? String(rootId.prefix(8))
                let topModels = (convModels[rootId] ?? [:])
                    .sorted { $0.value > $1.value }
                    .prefix(3)
                    .map { ModelSharePair(model: $0.key, tokens: $0.value) }
                return ConversationUsageRow(
                    conversationId: rootId,
                    title: title,
                    totals: totals,
                    share: Double(totals.totalTokens) / Double(denom),
                    activeSeconds: convActive[rootId] ?? 0,
                    topModels: topModels
                )
            }
            .sorted { $0.totals.totalTokens > $1.totals.totalTokens }

        return TokenAnalysisSnapshot(
            startDateLabel: slashDayFormatter.string(from: startDate),
            endDateLabel: slashDayFormatter.string(from: endDate),
            canGoNext: offset > 0,
            windowTotals: windowTotals,
            columns: columns,
            legend: legend,
            conversations: conversations
        )
    }

    private static func aggregateRange(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String],
        range: TokenRange,
        updatedAt: Date?
    ) -> TokenSnapshot {
        let minDayKey: String?
        if let days = range.dayCount {
            let todayStart = gregorianCalendar.startOfDay(for: Date())
            if let startDate = gregorianCalendar.date(byAdding: .day, value: -(days - 1), to: todayStart) {
                minDayKey = dayFormatter.string(from: startDate)
            } else {
                minDayKey = nil
            }
        } else {
            minDayKey = nil
        }

        var overall = TokenTotals()
        var byDay: [String: TokenTotals] = [:]
        var byModel: [String: TokenTotals] = [:]
        var byRootConv: [String: TokenTotals] = [:]
        var activeConvs = Set<String>()

        for (convId, entry) in files {
            var convTouched = false
            let rootId = resolveRootConversationID(for: convId, parents: parents)
            for (day, bucket) in entry.byDay {
                if let cutoff = minDayKey {
                    if day == "unknown" || day < cutoff {
                        continue
                    }
                }
                convTouched = true
                overall.add(bucket.totals)

                var dayTot = byDay[day] ?? TokenTotals()
                dayTot.add(bucket.totals)
                byDay[day] = dayTot

                for (model, mTot) in bucket.byModel {
                    var agg = byModel[model] ?? TokenTotals()
                    agg.add(mTot)
                    byModel[model] = agg
                }

                var cTot = byRootConv[rootId] ?? TokenTotals()
                cTot.add(bucket.totals)
                byRootConv[rootId] = cTot
            }
            if convTouched {
                activeConvs.insert(convId)
            }
        }

        let sortedDays = byDay.keys
            .filter { $0 != "unknown" }
            .sorted(by: >)
        let dailyRows: [DailyTokenRow] = sortedDays.map { day in
            let short = day.count >= 10 ? String(day.suffix(5)) : day
            return DailyTokenRow(day: day, shortLabel: short, totals: byDay[day] ?? TokenTotals())
        }

        let denom = max(Int64(1), overall.totalTokens)
        let modelRows: [ModelTokenRow] = byModel
            .map { model, totals in
                ModelTokenRow(model: model, totals: totals, share: Double(totals.totalTokens) / Double(denom))
            }
            .sorted { a, b in
                if a.totals.totalTokens != b.totals.totalTokens {
                    return a.totals.totalTokens > b.totals.totalTokens
                }
                return a.model < b.model
            }

        let topConversations: [ConversationTokenRow] = byRootConv
            .map { rootId, totals in
                let title = titles[rootId] ?? String(rootId.prefix(8))
                return ConversationTokenRow(conversationId: rootId, title: title, totals: totals)
            }
            .sorted { a, b in
                a.totals.totalTokens > b.totals.totalTokens
            }
            .prefix(5)
            .map { $0 }

        return TokenSnapshot(
            range: range,
            totals: overall,
            activeConversationCount: activeConvs.count,
            totalConversationCount: files.count,
            dailyRows: dailyRows,
            modelRows: modelRows,
            topConversations: topConversations,
            updatedAt: updatedAt
        )
    }

    private static func makeDayWindow(daysCount: Int, offset: Int = 0) -> (keys: [String], labels: [String]) {
        let cal = gregorianCalendar
        let today = cal.startOfDay(for: Date())
        guard let endDate = cal.date(byAdding: .day, value: -(offset * daysCount), to: today),
              let startDate = cal.date(byAdding: .day, value: -(daysCount - 1), to: endDate) else {
            return ([], [])
        }
        var keys: [String] = []
        var labels: [String] = []
        for i in 0..<daysCount {
            if let d = cal.date(byAdding: .day, value: i, to: startDate) {
                keys.append(dayFormatter.string(from: d))
                labels.append(cnShortDayFormatter.string(from: d))
            }
        }
        return (keys, labels)
    }

    private static func buildWeeklyGroups(
        files: [String: CachedTranscriptEntry],
        parents: [String: String]
    ) -> [WeeklyUsageGroup] {
        let cal = gregorianCalendar
        let today = cal.startOfDay(for: Date())
        guard let currentWeekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start else {
            return []
        }

        var groups: [WeeklyUsageGroup] = []
        for wIdx in 0..<6 {
            guard let weekStart = cal.date(byAdding: .weekOfYear, value: -wIdx, to: currentWeekStart),
                  let weekEnd = cal.date(byAdding: .day, value: 6, to: weekStart) else {
                continue
            }
            var weekKeys = Set<String>()
            for d in 0..<7 {
                if let date = cal.date(byAdding: .day, value: d, to: weekStart) {
                    weekKeys.insert(dayFormatter.string(from: date))
                }
            }

            var totalTokens: Int64 = 0
            var totalCalls = 0
            var userMsgs = 0
            var toolCount = 0
            var maxDayInWeek = ""
            var bySource: [String: Int64] = [:]
            var byModel: [String: Int64] = [:]

            for (convId, entry) in files {
                let hasParent = !(parents[convId]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                for (day, bucket) in entry.byDay where weekKeys.contains(day) {
                    totalTokens += bucket.totals.totalTokens
                    totalCalls += bucket.totals.calls
                    userMsgs += bucket.userMessages
                    for c in bucket.toolCalls.values {
                        toolCount += c
                    }
                    if bucket.totals.totalTokens > 0 && day > maxDayInWeek {
                        maxDayInWeek = day
                    }
                    for (model, mt) in bucket.byModel {
                        let src: String
                        if model == "(checkpoint)" {
                            src = "上下文压缩"
                        } else if hasParent {
                            src = "子智能体"
                        } else {
                            src = "聊天"
                        }
                        bySource[src, default: 0] += mt.totalTokens
                        byModel[model, default: 0] += mt.totalTokens
                    }
                }
            }

            let startStr = "\(cal.component(.month, from: weekStart))/\(cal.component(.day, from: weekStart))"
            let endStr = "\(cal.component(.month, from: weekEnd))/\(cal.component(.day, from: weekEnd))"
            let rangeLabel = "\(startStr) – \(endStr)"

            let cutoffLabel: String
            if let d = dayFormatter.date(from: maxDayInWeek) {
                cutoffLabel = "截至 \(cnShortDayFormatter.string(from: d))"
            } else {
                cutoffLabel = "该周期"
            }
            let subtitle = "\(cutoffLabel) · \(TokenFormat.exactInt(totalCalls)) 次调用 · \(TokenFormat.exactInt(toolCount)) 次工具 · \(TokenFormat.exactInt(userMsgs)) 条提问"

            let denom = max(Int64(1), totalTokens)
            var items: [WeeklyBreakdownItem] = []
            for src in ["聊天", "子智能体", "上下文压缩"] {
                let val = bySource[src] ?? 0
                if val > 0 {
                    items.append(WeeklyBreakdownItem(
                        id: "src-\(src)",
                        label: src,
                        share: Double(val) / Double(denom),
                        tokens: val,
                        extraText: nil
                    ))
                }
            }
            for (model, val) in byModel.sorted(by: { $0.value > $1.value }).prefix(4) where val > 0 {
                items.append(WeeklyBreakdownItem(
                    id: "model-\(model)",
                    label: model,
                    share: Double(val) / Double(denom),
                    tokens: val,
                    extraText: nil
                ))
            }

            groups.append(WeeklyUsageGroup(
                id: dayFormatter.string(from: weekStart),
                rangeLabel: rangeLabel,
                subtitle: subtitle,
                totalTokens: totalTokens,
                totalCalls: totalCalls,
                userMessages: userMsgs,
                toolCallCount: toolCount,
                items: items
            ))
        }
        return groups
    }

    private static func buildToolActivityChart(
        files: [String: CachedTranscriptEntry],
        window: TokenAnalysisWindow
    ) -> MultiLineChartSnapshot {
        let (keys, labels) = makeDayWindow(daysCount: window.rawValue)
        let keySet = Set(keys)

        var toolTotals: [String: Int] = [:]
        var dailyByTool: [String: [String: Int]] = [:]
        var grandTotal = 0

        for entry in files.values {
            for (day, bucket) in entry.byDay where keySet.contains(day) {
                for (tool, cnt) in bucket.toolCalls where cnt > 0 {
                    toolTotals[tool, default: 0] += cnt
                    var map = dailyByTool[day] ?? [:]
                    map[tool, default: 0] += cnt
                    dailyByTool[day] = map
                    grandTotal += cnt
                }
            }
        }

        let sortedTools = toolTotals.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key < $1.key
        }.map(\.key)

        let topTools = Array(sortedTools.prefix(3))
        let topSet = Set(topTools)
        let hasOther = sortedTools.count > 3

        var series: [LineChartSeries] = []
        for (idx, tool) in topTools.enumerated() {
            let vals = keys.map { dailyByTool[$0]?[tool] ?? 0 }
            series.append(LineChartSeries(
                id: tool,
                label: tool,
                colorIndex: idx,
                values: vals,
                total: vals.reduce(0, +)
            ))
        }
        if hasOther {
            let vals = keys.map { day in
                (dailyByTool[day] ?? [:])
                    .filter { !topSet.contains($0.key) }
                    .values.reduce(0, +)
            }
            let sum = vals.reduce(0, +)
            if sum > 0 {
                series.append(LineChartSeries(
                    id: "__other__",
                    label: "其他",
                    colorIndex: 3,
                    values: vals,
                    total: sum
                ))
            }
        }

        return MultiLineChartSnapshot(
            totalCount: grandTotal,
            subtitleCountText: "工具调用 \(TokenFormat.exactInt(grandTotal)) 次",
            dayKeys: keys,
            dayLabels: labels,
            series: series
        )
    }

    private static func buildMessageActivityChart(
        files: [String: CachedTranscriptEntry],
        parents: [String: String],
        window: TokenAnalysisWindow,
        dimension: MessageChartDimension
    ) -> MultiLineChartSnapshot {
        let (keys, labels) = makeDayWindow(daysCount: window.rawValue)
        let keySet = Set(keys)

        var dailyUserMsgs: [String: Int] = [:]
        var dailyByCat: [String: [String: Int]] = [:]
        var catTotals: [String: Int] = [:]
        var totalUserMsgs = 0
        var totalModelCalls = 0

        for (convId, entry) in files {
            let hasParent = !(parents[convId]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            for (day, bucket) in entry.byDay where keySet.contains(day) {
                if bucket.userMessages > 0 {
                    dailyUserMsgs[day, default: 0] += bucket.userMessages
                    totalUserMsgs += bucket.userMessages
                }
                for (model, mt) in bucket.byModel where mt.calls > 0 {
                    totalModelCalls += mt.calls
                    let cat: String
                    switch dimension {
                    case .model:
                        cat = model
                    case .source:
                        if model == "(checkpoint)" {
                            cat = "上下文压缩"
                        } else if hasParent {
                            cat = "子智能体"
                        } else {
                            cat = "聊天回复"
                        }
                    }
                    var map = dailyByCat[day] ?? [:]
                    map[cat, default: 0] += mt.calls
                    dailyByCat[day] = map
                    catTotals[cat, default: 0] += mt.calls
                }
            }
        }

        var series: [LineChartSeries] = []
        switch dimension {
        case .model:
            let sortedModels = catTotals.sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.key < $1.key
            }.map(\.key)
            let topModels = Array(sortedModels.prefix(4))
            let topSet = Set(topModels)
            for (idx, m) in topModels.enumerated() {
                let vals = keys.map { dailyByCat[$0]?[m] ?? 0 }
                series.append(LineChartSeries(
                    id: m,
                    label: m,
                    colorIndex: idx,
                    values: vals,
                    total: vals.reduce(0, +)
                ))
            }
            if sortedModels.count > 4 {
                let vals = keys.map { day in
                    (dailyByCat[day] ?? [:]).filter { !topSet.contains($0.key) }.values.reduce(0, +)
                }
                let sum = vals.reduce(0, +)
                if sum > 0 {
                    series.append(LineChartSeries(
                        id: "__other_models__",
                        label: "其他",
                        colorIndex: 4,
                        values: vals,
                        total: sum
                    ))
                }
            }
        case .source:
            let userVals = keys.map { dailyUserMsgs[$0] ?? 0 }
            series.append(LineChartSeries(
                id: "用户提问",
                label: "用户提问",
                colorIndex: 0,
                values: userVals,
                total: totalUserMsgs
            ))
            for (idx, src) in ["聊天回复", "子智能体", "上下文压缩"].enumerated() {
                let vals = keys.map { dailyByCat[$0]?[src] ?? 0 }
                let sum = vals.reduce(0, +)
                if sum > 0 {
                    series.append(LineChartSeries(
                        id: src,
                        label: src,
                        colorIndex: idx + 1,
                        values: vals,
                        total: sum
                    ))
                }
            }
        }

        let grandTotal = totalUserMsgs + totalModelCalls
        return MultiLineChartSnapshot(
            totalCount: grandTotal,
            subtitleCountText: "含用户提问 \(TokenFormat.exactInt(totalUserMsgs)) 条 · 模型调用 \(TokenFormat.exactInt(totalModelCalls)) 次",
            dayKeys: keys,
            dayLabels: labels,
            series: series
        )
    }
}
