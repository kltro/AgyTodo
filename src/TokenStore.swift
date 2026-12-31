import Foundation
import SwiftUI

struct DayTokenBucket: Codable, Equatable, Sendable {
    var totals: TokenTotals = TokenTotals()
    var byModel: [String: TokenTotals] = [:]
    var userMessages: Int = 0
    var toolCalls: [String: Int] = [:]
    var activeIntervals: [ActiveInterval] = []
}

struct CachedTranscriptEntry: Codable, Equatable, Sendable {
    var mtime: Double
    var fileSize: UInt64
    var byDay: [String: DayTokenBucket]
}

struct TranscriptScanCursor: Codable, Equatable, Sendable {
    var offset: UInt64
    var lastEventTimestamp: Double?
    var inode: UInt64?
}

struct TokenCacheFile: Codable {
    var version: Int
    var files: [String: CachedTranscriptEntry]
    var cursors: [String: TranscriptScanCursor]? = nil
}

private struct ConversationMeta: Decodable {
    let conversation_id: String
    let title: String?
    let parent_conversation_id: String?
}

private struct DateCodec {
    let calendar: Calendar
    let dayFormatter: DateFormatter
    let slashDayFormatter: DateFormatter
    let cnShortDayFormatter: DateFormatter
    let isoWithFrac: ISO8601DateFormatter
    let isoBasic: ISO8601DateFormatter

    init() {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2 // 周一
        cal.timeZone = .current
        self.calendar = cal

        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"
        self.dayFormatter = df

        let sf = DateFormatter()
        sf.calendar = Calendar(identifier: .gregorian)
        sf.locale = Locale(identifier: "en_US_POSIX")
        sf.timeZone = .current
        sf.dateFormat = "yyyy/MM/dd"
        self.slashDayFormatter = sf

        let cn = DateFormatter()
        cn.calendar = Calendar(identifier: .gregorian)
        cn.locale = Locale(identifier: "zh_CN")
        cn.timeZone = .current
        cn.dateFormat = "M月d日"
        self.cnShortDayFormatter = cn

        let i1 = ISO8601DateFormatter()
        i1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.isoWithFrac = i1

        let i2 = ISO8601DateFormatter()
        i2.formatOptions = [.withInternetDateTime]
        self.isoBasic = i2
    }

    func parseISODate(_ value: String) -> Date? {
        if let d = isoWithFrac.date(from: value) {
            return d
        }
        return isoBasic.date(from: value)
    }
}

@MainActor
final class TokenStore: ObservableObject {
    nonisolated static let brainDirURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
    nonisolated static let summaryDBURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity/conversation_summaries.db")
    nonisolated static let cacheDirURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/todo", isDirectory: true)
    nonisolated static let cacheFileURL = cacheDirURL.appendingPathComponent("token_cache.json")
    static let selectedDeviceIdKey = "AgyDockSelectedDeviceId"

    private nonisolated static let cacheVersion = 4
    private nonisolated static let maxActiveGapSeconds: TimeInterval = 1800 // 相邻事件间隔 > 30 分钟不计入活跃时长
    private nonisolated static let autoRefreshInterval: TimeInterval = 30 // 交互触发自动增量刷新的最小节流间隔（秒）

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
    @Published var availableDevices: [SyncedDeviceInfo] = []
    @Published var selectedDeviceId: String? = nil {
        didSet {
            let trimmed = selectedDeviceId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let clean = (trimmed?.isEmpty == false) ? trimmed : nil
            if selectedDeviceId != clean {
                selectedDeviceId = clean
                return
            }
            guard selectedDeviceId != oldValue else { return }
            if let clean {
                UserDefaults.standard.set(clean, forKey: Self.selectedDeviceIdKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.selectedDeviceIdKey)
            }
            if !isSyncingSelectedDeviceFallback {
                windowOffset = 0
                rebuildAll()
            }
        }
    }

    @Published var snapshot: TokenSnapshot = .empty(range: .last7Days)
    @Published var overview: TokenOverviewStats = TokenOverviewStats()
    @Published var heatmapWeeks: [HeatmapWeekColumn] = []
    @Published var weeklyBars: [WeeklyTokenBar] = []
    @Published var cumulativePoints: [CumulativePoint] = []
    @Published var analysis: TokenAnalysisSnapshot = TokenAnalysisSnapshot()
    @Published var weeklyGroups: [WeeklyUsageGroup] = []
    @Published var toolActivityChart: MultiLineChartSnapshot = MultiLineChartSnapshot()
    @Published var messageActivityChart: MultiLineChartSnapshot = MultiLineChartSnapshot()
    @Published private(set) var globalPreview: GlobalTokenPreviewBundle = .empty

    var onGlobalPreviewChanged: ((GlobalTokenPreviewBundle) -> Void)?

    private var localFiles: [String: CachedTranscriptEntry] = [:]
    private var localTitles: [String: String] = [:]
    private var localParents: [String: String] = [:]
    private var remoteSnapshots: [DeviceTokenSnapshot] = []
    private var activeFiles: [String: CachedTranscriptEntry] = [:]
    private var activeTitles: [String: String] = [:]
    private var activeParents: [String: String] = [:]
    private var activeOrigins: [String: (name: String, isLocal: Bool)] = [:]
    private(set) var hasCompletedInitialScan = false
    private var isSyncingSelectedDeviceFallback = false
    private var pendingScanCompletions: [() -> Void] = []
    private let scanQueue = DispatchQueue(label: "com.agydock.token-scanner", qos: .utility)

    init() {
        if let saved = UserDefaults.standard.string(forKey: Self.selectedDeviceIdKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            selectedDeviceId = saved
        } else {
            selectedDeviceId = nil
        }
    }

    func refreshIfNeeded(minInterval: TimeInterval = TokenStore.autoRefreshInterval, completion: (() -> Void)? = nil) {
        if isScanning {
            if let completion {
                pendingScanCompletions.append(completion)
            }
            return
        }
        if !hasCompletedInitialScan {
            refresh(forceFullRescan: false, completion: completion)
            return
        }
        if let updated = lastUpdatedAt, Date().timeIntervalSince(updated) < minInterval {
            completion?()
            return
        }
        refresh(forceFullRescan: false, completion: completion)
    }

    func refresh(forceFullRescan: Bool = false, completion: (() -> Void)? = nil) {
        if let completion {
            pendingScanCompletions.append(completion)
        }
        guard !isScanning else { return }
        isScanning = true
        lastError = nil

        scanQueue.async { [weak self] in
            let result = Self.performScan(forceFullRescan: forceFullRescan)
            let syncConfig = SyncConfigStore.loadOrCreate()
            let remotes = syncConfig.enabled ? Self.loadRemoteDeviceSnapshots(excluding: syncConfig.deviceId) : []
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.localFiles = result.files
                self.localTitles = result.titles
                self.localParents = result.parents
                self.remoteSnapshots = remotes
                self.lastError = result.errorMessage
                self.lastUpdatedAt = Date()
                self.hasCompletedInitialScan = true
                self.isScanning = false
                self.rebuildAll()
                let completions = self.pendingScanCompletions
                self.pendingScanCompletions.removeAll()
                for cb in completions {
                    cb()
                }
            }
        }
    }

    func exportLocalDeviceSnapshot(config: SyncConfig) -> DeviceTokenSnapshot {
        if !hasCompletedInitialScan && localFiles.isEmpty {
            let result = Self.performScan(forceFullRescan: false)
            localFiles = result.files
            localTitles = result.titles
            localParents = result.parents
            lastError = result.errorMessage
            lastUpdatedAt = Date()
            hasCompletedInitialScan = true
            rebuildAll()
        }
        return DeviceTokenSnapshot(
            version: 1,
            deviceId: config.deviceId,
            deviceName: config.deviceName,
            platform: "macOS",
            updatedAt: Date().ISO8601Format(),
            files: localFiles,
            titles: localTitles,
            parents: localParents
        )
    }

    func reloadRemoteDeviceSnapshots() {
        let syncConfig = SyncConfigStore.loadOrCreate()
        remoteSnapshots = syncConfig.enabled ? Self.loadRemoteDeviceSnapshots(excluding: syncConfig.deviceId) : []
        rebuildAll()
    }

    func stepWindow(delta: Int) {
        // delta = +1 往前翻（更早），delta = -1 往后翻（更近）
        if delta > 0 && !analysis.canGoPrev {
            return
        }
        let next = max(0, windowOffset + delta)
        if next != windowOffset {
            windowOffset = next
            rebuildAnalysis()
        }
    }

    var lastUpdatedText: String {
        guard let date = lastUpdatedAt else { return "尚未扫描" }
        let formatted = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        return "更新于 \(formatted)"
    }

    var scopeBadgeText: String {
        if availableDevices.count <= 1 {
            return "本地 \(overview.totalConversations) 会话"
        }
        if let sel = selectedDeviceId,
           let dev = availableDevices.first(where: { $0.id == sel }) {
            return "\(dev.name) · \(overview.totalConversations) 会话"
        }
        return "全部 \(availableDevices.count) 台设备 · \(overview.totalConversations) 会话"
    }

    var analysisSubtitleText: String {
        if availableDevices.count <= 1 {
            return "查看本地 Antigravity 的 Token 用量与构成"
        }
        if let sel = selectedDeviceId,
           let dev = availableDevices.first(where: { $0.id == sel }) {
            return "查看「\(dev.name)」的 Token 用量与构成"
        }
        return "查看全部 \(availableDevices.count) 台设备的 Token 用量与构成"
    }

    func capsuleValueText(metric: CapsuleTokenMetric) -> String {
        if !hasCompletedInitialScan && globalPreview.all.totals.calls == 0 {
            return "—"
        }
        let value: Int64
        switch metric {
        case .todayTotal:
            value = globalPreview.today.totals.totalTokens
        case .allTotal:
            value = globalPreview.all.totals.totalTokens
        case .todayNet:
            value = globalPreview.today.totals.netTokens
        }
        return TokenFormat.chineseCompact(value)
    }

    func buildSummaryText() -> String {
        let scopeTitle: String = {
            if availableDevices.count <= 1 {
                return "Antigravity"
            }
            if let sel = selectedDeviceId,
               let dev = availableDevices.first(where: { $0.id == sel }) {
                return "Antigravity（\(dev.name)）"
            }
            return "Antigravity（全部 \(availableDevices.count) 台设备）"
        }()

        if subTab == .stats {
            let s = snapshot
            var lines: [String] = []
            lines.append("\(scopeTitle) Token 统计（\(s.range.label)）")
            lines.append("- 总 Token：\(TokenFormat.exact(s.totals.totalTokens))（\(TokenFormat.chineseCompact(s.totals.totalTokens))）")
            lines.append("- 净消耗（新输入+输出）：\(TokenFormat.exact(s.totals.netTokens))（入 \(TokenFormat.exact(s.totals.inputTokens)) · 出 \(TokenFormat.exact(s.totals.outputTokens))）")
            lines.append("- 缓存读取：\(TokenFormat.exact(s.totals.cacheReadTokens))（命中率 \(TokenFormat.percent(s.totals.cacheHitRate))）")
            lines.append("- 调用次数：\(TokenFormat.exactInt(s.totals.calls)) · 覆盖会话：\(s.activeConversationCount)（共 \(s.totalConversationCount)）")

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
        lines.append("\(scopeTitle) 使用统计（共 \(o.totalConversations) 个会话）")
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

        if subTab == .analysis {
            if let latestWeek = weeklyGroups.first(where: { $0.totalTokens > 0 }) {
                lines.append("")
                lines.append("本周用量（\(latestWeek.rangeLabel)）：\(TokenFormat.chineseCompact(latestWeek.totalTokens))（\(latestWeek.subtitle)）")
            }
            if !toolActivityChart.series.isEmpty {
                lines.append("")
                lines.append("工具活动（\(toolWindow.label)，共 \(TokenFormat.exactInt(toolActivityChart.totalCount)) 次）：")
                for s in toolActivityChart.series {
                    lines.append("- \(s.label)：\(TokenFormat.exactInt(s.total)) 次")
                }
            }
            if !messageActivityChart.series.isEmpty {
                lines.append("")
                lines.append("消息与调用（\(messageWindow.label) · \(messageDimension.label)，\(messageActivityChart.subtitleCountText)）：")
                for s in messageActivityChart.series {
                    lines.append("- \(s.label)：\(TokenFormat.exactInt(s.total))")
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    private func rebuildAll() {
        let syncConfig = SyncConfigStore.loadOrCreate()
        var effectiveDeviceId = selectedDeviceId
        var merged = Self.mergeDeviceData(
            localFiles: localFiles,
            localTitles: localTitles,
            localParents: localParents,
            remoteSnapshots: syncConfig.enabled ? remoteSnapshots : [],
            selfConfig: syncConfig,
            selectedDeviceId: effectiveDeviceId,
            localUpdatedAt: lastUpdatedAt
        )
        if let sel = effectiveDeviceId, !merged.devices.contains(where: { $0.id == sel }) {
            effectiveDeviceId = nil
            if hasCompletedInitialScan {
                isSyncingSelectedDeviceFallback = true
                selectedDeviceId = nil
                isSyncingSelectedDeviceFallback = false
            }
            merged = Self.mergeDeviceData(
                localFiles: localFiles,
                localTitles: localTitles,
                localParents: localParents,
                remoteSnapshots: syncConfig.enabled ? remoteSnapshots : [],
                selfConfig: syncConfig,
                selectedDeviceId: nil,
                localUpdatedAt: lastUpdatedAt
            )
        }
        availableDevices = merged.devices
        activeFiles = merged.files
        activeTitles = merged.titles
        activeParents = merged.parents
        activeOrigins = merged.originByRoot

        rebuildRangeSnapshot()
        let built = Self.buildOverviewBundle(
            files: activeFiles,
            titles: activeTitles,
            parents: activeParents
        )
        overview = built.overview
        heatmapWeeks = built.heatmapWeeks
        weeklyBars = built.weeklyBars
        cumulativePoints = built.cumulativePoints
        weeklyGroups = Self.buildWeeklyGroups(files: activeFiles, parents: activeParents)
        rebuildAnalysis()
        rebuildToolChart()
        rebuildMessageChart()

        let bundle = Self.buildPreviewBundle(
            files: merged.files,
            titles: merged.titles,
            parents: merged.parents,
            origins: merged.originByRoot,
            devices: merged.devices,
            selectedDeviceId: effectiveDeviceId,
            selfDeviceName: syncConfig.deviceName,
            updatedAt: lastUpdatedAt
        )
        globalPreview = bundle
        onGlobalPreviewChanged?(bundle)
    }

    nonisolated static func resolveScopeLabel(
        devices: [SyncedDeviceInfo],
        selectedDeviceId: String?,
        selfDeviceName: String
    ) -> String {
        if let sel = selectedDeviceId,
           let dev = devices.first(where: { $0.id == sel }) {
            let trimmed = dev.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "本机" : trimmed
        }
        if devices.count > 1 {
            return "全部 \(devices.count) 台设备"
        }
        let trimmedSelf = selfDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedSelf.isEmpty ? "本机" : trimmedSelf
    }

    nonisolated static func buildPreviewBundle(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String],
        origins: [String: (name: String, isLocal: Bool)],
        devices: [SyncedDeviceInfo],
        selectedDeviceId: String?,
        selfDeviceName: String,
        updatedAt: Date?
    ) -> GlobalTokenPreviewBundle {
        let scopeLabel = resolveScopeLabel(
            devices: devices,
            selectedDeviceId: selectedDeviceId,
            selfDeviceName: selfDeviceName
        )
        return GlobalTokenPreviewBundle(
            today: aggregateRange(
                files: files,
                titles: titles,
                parents: parents,
                origins: origins,
                range: .today,
                updatedAt: updatedAt
            ),
            last7Days: aggregateRange(
                files: files,
                titles: titles,
                parents: parents,
                origins: origins,
                range: .last7Days,
                updatedAt: updatedAt
            ),
            all: aggregateRange(
                files: files,
                titles: titles,
                parents: parents,
                origins: origins,
                range: .all,
                updatedAt: updatedAt
            ),
            deviceCount: devices.count,
            scopeLabel: scopeLabel
        )
    }

    private func rebuildRangeSnapshot() {
        snapshot = Self.aggregateRange(
            files: activeFiles,
            titles: activeTitles,
            parents: activeParents,
            origins: activeOrigins,
            range: selectedRange,
            updatedAt: lastUpdatedAt
        )
    }

    private func rebuildAnalysis() {
        analysis = Self.buildAnalysisSnapshot(
            files: activeFiles,
            titles: activeTitles,
            parents: activeParents,
            origins: activeOrigins,
            window: analysisWindow,
            offset: windowOffset,
            dimension: analysisDimension
        )
    }

    private func rebuildToolChart() {
        toolActivityChart = Self.buildToolActivityChart(files: activeFiles, window: toolWindow)
    }

    private func rebuildMessageChart() {
        messageActivityChart = Self.buildMessageActivityChart(
            files: activeFiles,
            parents: activeParents,
            window: messageWindow,
            dimension: messageDimension
        )
    }

    nonisolated static func runVerificationDump() {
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
        let msgModel7 = buildMessageActivityChart(files: result.files, parents: result.parents, window: .days7, dimension: .model)
        let msgSource7 = buildMessageActivityChart(files: result.files, parents: result.parents, window: .days7, dimension: .source)
        let o = built.overview
        print(String(format: "SCAN_MS=%.1f FILES=%d RESCANNED=%d ERR=%@", elapsedMs, result.files.count, result.rescannedCount, result.errorMessage ?? "none"))
        print("OVERVIEW total=\(o.totalTokens) (\(TokenFormat.chineseCompact(o.totalTokens))) calls=\(o.totalCalls) peak=\(o.peakDay):\(o.peakDayTokens) (\(TokenFormat.chineseCompact(o.peakDayTokens)))")
        print("STREAK current=\(o.currentStreakDays) longest=\(o.longestStreakDays) hit=\(TokenFormat.percent(o.cacheHitRate))")
        print("LONGEST_CHAT duration=\(TokenFormat.duration(o.longestActiveSeconds)) title=\(o.longestConversationTitle)")
        print("HEATMAP weeks=\(built.heatmapWeeks.count) weeklyBars=\(built.weeklyBars.count) cumPoints=\(built.cumulativePoints.count)")
        print("ANALYSIS_7D \(snap7.startDateLabel)-\(snap7.endDateLabel) canPrev=\(snap7.canGoPrev) total=\(snap7.windowTotals.totalTokens)")
        for item in snap7.legend {
            print("  SOURCE \(item.category) \(TokenFormat.sharePercent(item.share)) tokens=\(item.tokens)")
        }
        print("WEEKLY_GROUPS count=\(weeks.count)")
        if let latestWeek = weeks.first {
            print("  LATEST_WEEK \(latestWeek.rangeLabel) tokens=\(latestWeek.totalTokens) calls=\(latestWeek.totalCalls) tools=\(latestWeek.toolCallCount) msgs=\(latestWeek.userMessages) sources=\(latestWeek.sourceItems.count) models=\(latestWeek.modelItems.count)")
        }
        print("TOOL_7D total=\(tool7.totalCount) series=\(tool7.series.map { "\($0.label):\($0.total)" }.joined(separator: ", "))")
        let modelSum = msgModel7.series.reduce(0) { $0 + $1.total }
        let sourceSum = msgSource7.series.reduce(0) { $0 + $1.total }
        print("MSG_MODEL_7D total=\(msgModel7.totalCount) seriesSum=\(modelSum) (\(msgModel7.subtitleCountText))")
        print("MSG_SOURCE_7D total=\(msgSource7.totalCount) seriesSum=\(sourceSum) (\(msgSource7.subtitleCountText))")
    }

    struct ScanResult: Sendable {
        var files: [String: CachedTranscriptEntry]
        var titles: [String: String]
        var parents: [String: String]
        var rescannedCount: Int
        var errorMessage: String?
    }

    private struct OverviewBundle {
        var overview: TokenOverviewStats
        var heatmapWeeks: [HeatmapWeekColumn]
        var weeklyBars: [WeeklyTokenBar]
        var cumulativePoints: [CumulativePoint]
    }

    private nonisolated static func loadCache(from cacheURL: URL = TokenStore.cacheFileURL) -> (files: [String: CachedTranscriptEntry], cursors: [String: TranscriptScanCursor]) {
        guard let data = try? Data(contentsOf: cacheURL.resolvingSymlinksInPath()),
              let decoded = try? JSONDecoder().decode(TokenCacheFile.self, from: data),
              decoded.version == cacheVersion else {
            return ([:], [:])
        }
        return (decoded.files, decoded.cursors ?? [:])
    }

    private nonisolated static func saveCache(
        _ files: [String: CachedTranscriptEntry],
        cursors: [String: TranscriptScanCursor],
        to cacheURL: URL = TokenStore.cacheFileURL
    ) {
        let dirURL = cacheURL.deletingLastPathComponent().resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let resolvedCacheURL = dirURL.appendingPathComponent(cacheURL.lastPathComponent)
        let payload = TokenCacheFile(version: cacheVersion, files: files, cursors: cursors)
        guard let encoded = try? JSONEncoder().encode(payload) else { return }
        let tmpURL = dirURL.appendingPathComponent(".token_cache.\(ProcessInfo.processInfo.processIdentifier).tmp")
        do {
            try encoded.write(to: tmpURL, options: .atomic)
            _ = try FileManager.default.replaceItemAt(resolvedCacheURL, withItemAt: tmpURL)
        } catch {
            try? encoded.write(to: resolvedCacheURL, options: .atomic)
            try? FileManager.default.removeItem(at: tmpURL)
        }
    }

    nonisolated static func performScan(
        forceFullRescan: Bool,
        brainRootURL: URL = TokenStore.brainDirURL,
        summaryDBURL: URL = TokenStore.summaryDBURL,
        cacheFileURL: URL = TokenStore.cacheFileURL
    ) -> ScanResult {
        let fm = FileManager.default
        let codec = DateCodec()
        let previous = forceFullRescan ? (files: [String: CachedTranscriptEntry](), cursors: [String: TranscriptScanCursor]()) : loadCache(from: cacheFileURL)
        var nextCache: [String: CachedTranscriptEntry] = [:]
        var nextCursors: [String: TranscriptScanCursor] = [:]
        var rescanned = 0
        var didChange = forceFullRescan
        var errorMessages: [String] = []

        // 解析符号链接，确保 brain 软链接到外置卷时 contentsOfDirectory 不会触发 ENOTDIR
        let resolvedBrainDir = brainRootURL.resolvingSymlinksInPath()
        var isBrainDir: ObjCBool = false
        if fm.fileExists(atPath: resolvedBrainDir.path, isDirectory: &isBrainDir), isBrainDir.boolValue {
            do {
                let convDirs = try fm.contentsOfDirectory(
                    at: resolvedBrainDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
                for dirURL in convDirs {
                    let convId = dirURL.lastPathComponent
                    let resolvedDir = dirURL.resolvingSymlinksInPath()
                    let logURL = resolvedDir
                        .appendingPathComponent(".system_generated", isDirectory: true)
                        .appendingPathComponent("logs", isDirectory: true)
                        .appendingPathComponent("transcript.jsonl")
                        .resolvingSymlinksInPath()

                    guard let attrs = try? fm.attributesOfItem(atPath: logURL.path) else {
                        continue
                    }
                    let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                    let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value

                    if let cached = previous.files[convId],
                       cached.fileSize == fileSize,
                       abs(cached.mtime - mtime) < 0.001 {
                        nextCache[convId] = cached
                        if let cur = previous.cursors[convId] {
                            nextCursors[convId] = cur
                        }
                    } else if !forceFullRescan,
                              let cached = previous.files[convId],
                              let cur = previous.cursors[convId],
                              cur.offset > 0,
                              fileSize > cached.fileSize,
                              fileSize >= cur.offset,
                              (cur.inode == nil || inode == nil || cur.inode == inode) {
                        if let parsed = parseTranscriptFile(
                            atPath: logURL.path,
                            codec: codec,
                            initialByDay: cached.byDay,
                            startOffset: cur.offset,
                            initialLastEventDate: cur.lastEventTimestamp.map { Date(timeIntervalSince1970: $0) },
                            expectedInode: cur.inode
                        ) {
                            nextCache[convId] = CachedTranscriptEntry(
                                mtime: mtime,
                                fileSize: fileSize,
                                byDay: parsed.byDay
                            )
                            nextCursors[convId] = TranscriptScanCursor(
                                offset: parsed.nextOffset,
                                lastEventTimestamp: parsed.lastEventDate?.timeIntervalSince1970,
                                inode: inode
                            )
                            rescanned += 1
                            didChange = true
                        } else {
                            // 临时打开失败时保留旧缓存与旧游标，避免以空结果或错误 fileSize 污染缓存
                            nextCache[convId] = cached
                            nextCursors[convId] = cur
                        }
                    } else {
                        if let parsed = parseTranscriptFile(atPath: logURL.path, codec: codec) {
                            nextCache[convId] = CachedTranscriptEntry(
                                mtime: mtime,
                                fileSize: fileSize,
                                byDay: parsed.byDay
                            )
                            nextCursors[convId] = TranscriptScanCursor(
                                offset: parsed.nextOffset,
                                lastEventTimestamp: parsed.lastEventDate?.timeIntervalSince1970,
                                inode: inode
                            )
                            rescanned += 1
                            didChange = true
                        } else if let cached = previous.files[convId] {
                            nextCache[convId] = cached
                            if let cur = previous.cursors[convId] {
                                nextCursors[convId] = cur
                            }
                        }
                    }
                }
            } catch {
                errorMessages.append("读取对话日志目录失败：\(error.localizedDescription)")
            }
        }

        if nextCache.count != previous.files.count || nextCursors.count != previous.cursors.count {
            didChange = true
        }
        if didChange {
            saveCache(nextCache, cursors: nextCursors, to: cacheFileURL)
        }

        let metaResult = loadConversationMetadata(dbURL: summaryDBURL)
        if let dbErr = metaResult.error {
            errorMessages.append(dbErr)
        }
        let combinedError = errorMessages.isEmpty ? nil : errorMessages.joined(separator: "；")

        return ScanResult(
            files: nextCache,
            titles: metaResult.titles,
            parents: metaResult.parents,
            rescannedCount: rescanned,
            errorMessage: combinedError
        )
    }

    private nonisolated static func appendActiveInterval(
        _ interval: ActiveInterval,
        into list: inout [ActiveInterval]
    ) {
        guard interval.end > interval.start else { return }
        if var last = list.last, interval.start <= last.end {
            if interval.end > last.end {
                last.end = interval.end
                list[list.count - 1] = last
            }
            return
        }
        list.append(interval)
    }

    nonisolated static func mergedDuration(of intervals: [ActiveInterval]) -> Double {
        guard !intervals.isEmpty else { return 0 }
        let sorted = intervals.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.end < $1.end
        }
        var total: Double = 0
        var curStart = sorted[0].start
        var curEnd = sorted[0].end
        for iv in sorted.dropFirst() {
            if iv.start <= curEnd {
                if iv.end > curEnd {
                    curEnd = iv.end
                }
            } else {
                total += max(0, curEnd - curStart)
                curStart = iv.start
                curEnd = iv.end
            }
        }
        total += max(0, curEnd - curStart)
        return total
    }

    private nonisolated static func parseTranscriptFile(
        atPath path: String,
        codec: DateCodec,
        initialByDay: [String: DayTokenBucket] = [:],
        startOffset: UInt64 = 0,
        initialLastEventDate: Date? = nil,
        expectedInode: UInt64? = nil
    ) -> (byDay: [String: DayTokenBucket], nextOffset: UInt64, lastEventDate: Date?)? {
        guard let file = fopen(path, "r") else {
            return nil
        }
        defer { fclose(file) }

        var byDay = initialByDay
        var lastEventDate = initialLastEventDate
        var committedOffset = startOffset

        if startOffset > 0 {
            var st = stat()
            let fd = fileno(file)
            let fstatOK = (fd >= 0) && (fstat(fd, &st) == 0)
            let sizeOK = fstatOK && st.st_size >= 0 && UInt64(st.st_size) >= startOffset
            let inodeOK = fstatOK && (expectedInode == nil || UInt64(st.st_ino) == expectedInode!)
            let seekPos = off_t(exactly: startOffset)
            if !sizeOK || !inodeOK || seekPos == nil || fseeko(file, seekPos!, SEEK_SET) != 0 {
                rewind(file)
                byDay = [:]
                lastEventDate = nil
                committedOffset = 0
            }
        }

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
            let hasNewline = ptr[length - 1] == CChar(10)

            let isPlanner = strstr(ptr, "\"PLANNER_RESPONSE\"") != nil
            let isCheckpoint = !isPlanner && strstr(ptr, "\"CHECKPOINT\"") != nil
            let isUserInput = !isPlanner && !isCheckpoint && strstr(ptr, "\"USER_INPUT\"") != nil
            if !isPlanner && !isCheckpoint && !isUserInput {
                if hasNewline {
                    committedOffset += UInt64(length)
                    continue
                } else {
                    break
                }
            }

            let data = Data(bytesNoCopy: ptr, count: length, deallocator: .none)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String,
                  type == "PLANNER_RESPONSE" || type == "CHECKPOINT" || type == "USER_INPUT" else {
                if hasNewline {
                    committedOffset += UInt64(length)
                    continue
                } else {
                    break
                }
            }

            committedOffset += UInt64(length)

            let dayKey: String
            var intervalToAdd: ActiveInterval? = nil
            if let ts = obj["created_at"] as? String, let parsed = codec.parseISODate(ts) {
                dayKey = codec.dayFormatter.string(from: parsed)
                if type != "USER_INPUT" {
                    if let prev = lastEventDate {
                        let gap = parsed.timeIntervalSince(prev)
                        if gap > 0 && gap <= maxActiveGapSeconds {
                            intervalToAdd = ActiveInterval(
                                start: prev.timeIntervalSince1970,
                                end: parsed.timeIntervalSince1970
                            )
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

            if let iv = intervalToAdd {
                appendActiveInterval(iv, into: &bucket.activeIntervals)
            }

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

        return (byDay, committedOffset, lastEventDate)
    }

    private nonisolated static func int64Value(_ raw: Any?) -> Int64 {
        if let n = raw as? NSNumber { return n.int64Value }
        if let i = raw as? Int64 { return i }
        if let i = raw as? Int { return Int64(i) }
        return 0
    }

    private nonisolated static func loadConversationMetadata(dbURL: URL = TokenStore.summaryDBURL) -> (titles: [String: String], parents: [String: String], error: String?) {
        let resolvedDB = dbURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: resolvedDB.path) else {
            return ([:], [:], nil)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        proc.arguments = [
            "-cmd", ".timeout 5000",
            "-cmd", "PRAGMA query_only = ON;",
            "-json",
            resolvedDB.path,
            "SELECT conversation_id, title, parent_conversation_id FROM conversation_summaries;"
        ]
        let pipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return ([:], [:], "无法读取会话标题库（\(error.localizedDescription)），已回退显示会话 ID")
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            return ([:], [:], "会话标题库查询返回异常（exit \(proc.terminationStatus)），已回退显示会话 ID")
        }
        guard !data.isEmpty else {
            return ([:], [:], nil)
        }
        guard let rows = try? JSONDecoder().decode([ConversationMeta].self, from: data) else {
            return ([:], [:], "会话标题库解析失败，已回退显示会话 ID")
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
        return (titles, parents, nil)
    }

    private nonisolated static func resolveRootConversationID(for convId: String, parents: [String: String]) -> String {
        var current = convId
        var visited = Set<String>([current])
        while let parent = parents[current], !parent.isEmpty, visited.insert(parent).inserted {
            current = parent
        }
        return current
    }

    private nonisolated static func buildOverviewBundle(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String]
    ) -> OverviewBundle {
        let codec = DateCodec()
        var overall = TokenTotals()
        var byDay: [String: TokenTotals] = [:]
        var byModel: [String: TokenTotals] = [:]
        var intervalsByRoot: [String: [ActiveInterval]] = [:]

        for (convId, entry) in files {
            let rootId = resolveRootConversationID(for: convId, parents: parents)

            for (day, bucket) in entry.byDay {
                overall.add(bucket.totals)
                if !bucket.activeIntervals.isEmpty {
                    intervalsByRoot[rootId, default: []].append(contentsOf: bucket.activeIntervals)
                }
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

        // Longest active chat (merged non-overlapping intervals per root conversation)
        var longestId = ""
        var longestSecs: Double = 0
        for (rootId, intervals) in intervalsByRoot {
            let secs = mergedDuration(of: intervals)
            if secs > longestSecs {
                longestSecs = secs
                longestId = rootId
            }
        }
        let longestTitle = longestId.isEmpty ? "" : (titles[longestId] ?? String(longestId.prefix(8)))

        // Streaks
        let cal = codec.calendar
        let activeDayKeys = Set(byDay.filter { $0.value.totalTokens > 0 }.keys)
        let sortedActiveDates = activeDayKeys.compactMap { codec.dayFormatter.date(from: $0) }.sorted()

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
        if !activeDayKeys.contains(codec.dayFormatter.string(from: cursor)) {
            if let yesterday = cal.date(byAdding: .day, value: -1, to: today) {
                cursor = yesterday
            }
        }
        while activeDayKeys.contains(codec.dayFormatter.string(from: cursor)) {
            currentStreak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        // Top models
        let denom = max(Int64(1), overall.totalTokens)
        let topModels = byModel
            .map { ModelTokenRow(model: $0.key, totals: $0.value, share: Double($0.value.totalTokens) / Double(denom)) }
            .sorted { $0.totals.totalTokens > $1.totals.totalTokens }

        // Heatmap: 52 weeks aligned Monday...Sunday ending this week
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

        let weekCount = 52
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
                let dayKey = codec.dayFormatter.string(from: date)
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
                    let key = codec.dayFormatter.string(from: date)
                    if let dt = byDay[key] {
                        wTot.add(dt)
                    }
                }
            }
            let startKey = codec.dayFormatter.string(from: weekStart)
            let label = "\(cal.component(.month, from: weekStart))/\(cal.component(.day, from: weekStart))"
            weeklyBars.append(WeeklyTokenBar(weekStart: startKey, label: label, totals: wTot))
        }

        // Cumulative curve across all recorded days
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

    private nonisolated static func percentile(_ sorted: [Int64], p: Double) -> Int64 {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))
        return sorted[idx]
    }

    private nonisolated static func loadRemoteDeviceSnapshots(excluding selfDeviceId: String) -> [DeviceTokenSnapshot] {
        let fm = FileManager.default
        let resolvedDir = SyncConfigStore.devicesDirURL.resolvingSymlinksInPath()
        guard let urls = try? fm.contentsOfDirectory(
            at: resolvedDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let decoder = JSONDecoder()
        var out: [DeviceTokenSnapshot] = []
        for url in urls where url.pathExtension.lowercased() == "json" {
            let stem = url.deletingPathExtension().lastPathComponent
            if stem == selfDeviceId {
                continue
            }
            if let data = try? Data(contentsOf: url),
               let snap = try? decoder.decode(DeviceTokenSnapshot.self, from: data) {
                out.append(snap)
            }
        }
        return out
    }

    nonisolated static func mergeDeviceData(
        localFiles: [String: CachedTranscriptEntry],
        localTitles: [String: String],
        localParents: [String: String],
        remoteSnapshots: [DeviceTokenSnapshot],
        selfConfig: SyncConfig,
        selectedDeviceId: String?,
        localUpdatedAt: Date?
    ) -> (
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String],
        originByRoot: [String: (name: String, isLocal: Bool)],
        devices: [SyncedDeviceInfo]
    ) {
        let localUpdatedISO = (localUpdatedAt ?? Date()).ISO8601Format()
        var devices: [SyncedDeviceInfo] = [
            SyncedDeviceInfo(
                id: selfConfig.deviceId,
                name: selfConfig.deviceName,
                platform: "macOS",
                updatedAt: localUpdatedISO,
                conversationCount: localFiles.count,
                isLocal: true
            )
        ]
        for snap in remoteSnapshots.sorted(by: { $0.deviceName.localizedCaseInsensitiveCompare($1.deviceName) == .orderedAscending }) {
            devices.append(
                SyncedDeviceInfo(
                    id: snap.deviceId,
                    name: snap.deviceName,
                    platform: snap.platform,
                    updatedAt: snap.updatedAt,
                    conversationCount: snap.files.count,
                    isLocal: false
                )
            )
        }

        var mergedFiles: [String: CachedTranscriptEntry] = [:]
        var mergedTitles: [String: String] = [:]
        var mergedParents: [String: String] = [:]
        var convOrigin: [String: (name: String, isLocal: Bool, size: UInt64)] = [:]

        func absorb(
            files: [String: CachedTranscriptEntry],
            titles: [String: String],
            parents: [String: String],
            deviceName: String,
            isLocal: Bool
        ) {
            for (k, v) in parents where !v.isEmpty && mergedParents[k] == nil {
                mergedParents[k] = v
            }
            for (k, v) in titles where !v.isEmpty && mergedTitles[k] == nil {
                mergedTitles[k] = v
            }
            for (convId, entry) in files {
                if let existing = mergedFiles[convId] {
                    if entry.fileSize > existing.fileSize {
                        mergedFiles[convId] = entry
                        convOrigin[convId] = (deviceName, isLocal, entry.fileSize)
                        if let t = titles[convId], !t.isEmpty {
                            mergedTitles[convId] = t
                        }
                        if let p = parents[convId], !p.isEmpty {
                            mergedParents[convId] = p
                        }
                    } else if entry.fileSize == existing.fileSize && isLocal {
                        convOrigin[convId] = (deviceName, true, entry.fileSize)
                    }
                } else {
                    mergedFiles[convId] = entry
                    convOrigin[convId] = (deviceName, isLocal, entry.fileSize)
                }
            }
        }

        if let sel = selectedDeviceId {
            if sel == selfConfig.deviceId {
                absorb(
                    files: localFiles,
                    titles: localTitles,
                    parents: localParents,
                    deviceName: selfConfig.deviceName,
                    isLocal: true
                )
            } else if let target = remoteSnapshots.first(where: { $0.deviceId == sel }) {
                absorb(
                    files: target.files,
                    titles: target.titles,
                    parents: target.parents,
                    deviceName: target.deviceName,
                    isLocal: false
                )
            }
        } else {
            absorb(
                files: localFiles,
                titles: localTitles,
                parents: localParents,
                deviceName: selfConfig.deviceName,
                isLocal: true
            )
            for snap in remoteSnapshots {
                absorb(
                    files: snap.files,
                    titles: snap.titles,
                    parents: snap.parents,
                    deviceName: snap.deviceName,
                    isLocal: false
                )
            }
        }

        var originByRoot: [String: (name: String, isLocal: Bool)] = [:]
        for (convId, info) in convOrigin {
            let rootId = resolveRootConversationID(for: convId, parents: mergedParents)
            if let existing = originByRoot[rootId] {
                if !existing.isLocal && info.isLocal {
                    originByRoot[rootId] = (info.name, true)
                }
            } else {
                originByRoot[rootId] = (info.name, info.isLocal)
            }
        }

        return (mergedFiles, mergedTitles, mergedParents, originByRoot, devices)
    }

    private nonisolated static func buildAnalysisSnapshot(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String],
        origins: [String: (name: String, isLocal: Bool)] = [:],
        window: TokenAnalysisWindow,
        offset: Int,
        dimension: TokenAnalysisDimension
    ) -> TokenAnalysisSnapshot {
        let codec = DateCodec()
        let cal = codec.calendar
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
                dayKeys.append(codec.dayFormatter.string(from: d))
            }
        }
        let dayKeySet = Set(dayKeys)
        let startDayKey = dayKeys.first ?? ""

        var earliestDayKey: String? = nil
        var windowTotals = TokenTotals()
        var dayTotalsMap: [String: TokenTotals] = [:]
        var categoryByDay: [String: [String: Int64]] = [:]
        var categoryTotals: [String: Int64] = [:]

        var convTotals: [String: TokenTotals] = [:]
        var convIntervals: [String: [ActiveInterval]] = [:]
        var convModels: [String: [String: Int64]] = [:]

        for (convId, entry) in files {
            let hasParent = !(parents[convId]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let rootId = resolveRootConversationID(for: convId, parents: parents)

            for (day, bucket) in entry.byDay {
                if day != "unknown" && (bucket.totals.totalTokens > 0 || bucket.userMessages > 0) {
                    if earliestDayKey == nil || day < earliestDayKey! {
                        earliestDayKey = day
                    }
                }
                guard dayKeySet.contains(day) else { continue }

                windowTotals.add(bucket.totals)
                if !bucket.activeIntervals.isEmpty {
                    convIntervals[rootId, default: []].append(contentsOf: bucket.activeIntervals)
                }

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
                shortLabel: codec.cnShortDayFormatter.string(from: date),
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
                let activeSecs = mergedDuration(of: convIntervals[rootId] ?? [])
                let origin = origins[rootId]
                return ConversationUsageRow(
                    conversationId: rootId,
                    title: title,
                    totals: totals,
                    share: Double(totals.totalTokens) / Double(denom),
                    activeSeconds: activeSecs,
                    topModels: topModels,
                    deviceName: origin?.name ?? "",
                    isLocalDevice: origin?.isLocal ?? true
                )
            }
            .sorted { $0.totals.totalTokens > $1.totals.totalTokens }

        let canGoPrev: Bool
        if let earliest = earliestDayKey, !startDayKey.isEmpty {
            canGoPrev = startDayKey > earliest
        } else {
            canGoPrev = false
        }

        return TokenAnalysisSnapshot(
            startDateLabel: codec.slashDayFormatter.string(from: startDate),
            endDateLabel: codec.slashDayFormatter.string(from: endDate),
            canGoPrev: canGoPrev,
            canGoNext: offset > 0,
            windowTotals: windowTotals,
            columns: columns,
            legend: legend,
            conversations: conversations
        )
    }

    private nonisolated static func aggregateRange(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String],
        origins: [String: (name: String, isLocal: Bool)] = [:],
        range: TokenRange,
        updatedAt: Date?
    ) -> TokenSnapshot {
        let codec = DateCodec()
        let minDayKey: String?
        if let days = range.dayCount {
            let todayStart = codec.calendar.startOfDay(for: Date())
            if let startDate = codec.calendar.date(byAdding: .day, value: -(days - 1), to: todayStart) {
                minDayKey = codec.dayFormatter.string(from: startDate)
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
                let origin = origins[rootId]
                return ConversationTokenRow(
                    conversationId: rootId,
                    title: title,
                    totals: totals,
                    deviceName: origin?.name ?? "",
                    isLocalDevice: origin?.isLocal ?? true
                )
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

    private nonisolated static func makeDayWindow(daysCount: Int, offset: Int = 0, codec: DateCodec) -> (keys: [String], labels: [String]) {
        let cal = codec.calendar
        let today = cal.startOfDay(for: Date())
        guard let endDate = cal.date(byAdding: .day, value: -(offset * daysCount), to: today),
              let startDate = cal.date(byAdding: .day, value: -(daysCount - 1), to: endDate) else {
            return ([], [])
        }
        var keys: [String] = []
        var labels: [String] = []
        for i in 0..<daysCount {
            if let d = cal.date(byAdding: .day, value: i, to: startDate) {
                keys.append(codec.dayFormatter.string(from: d))
                labels.append(codec.cnShortDayFormatter.string(from: d))
            }
        }
        return (keys, labels)
    }

    private nonisolated static func buildWeeklyGroups(
        files: [String: CachedTranscriptEntry],
        parents: [String: String]
    ) -> [WeeklyUsageGroup] {
        let codec = DateCodec()
        let cal = codec.calendar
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
                    weekKeys.insert(codec.dayFormatter.string(from: date))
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
            if let d = codec.dayFormatter.date(from: maxDayInWeek) {
                cutoffLabel = "截至 \(codec.cnShortDayFormatter.string(from: d))"
            } else {
                cutoffLabel = "该周期"
            }
            let subtitle = "\(cutoffLabel) · \(TokenFormat.exactInt(totalCalls)) 次调用 · \(TokenFormat.exactInt(toolCount)) 次工具 · \(TokenFormat.exactInt(userMsgs)) 条提问"

            let denom = max(Int64(1), totalTokens)
            var sourceItems: [WeeklyBreakdownItem] = []
            for src in ["聊天", "子智能体", "上下文压缩"] {
                let val = bySource[src] ?? 0
                if val > 0 {
                    sourceItems.append(WeeklyBreakdownItem(
                        id: "src-\(src)",
                        label: src,
                        share: Double(val) / Double(denom),
                        tokens: val,
                        extraText: nil
                    ))
                }
            }
            let modelItems: [WeeklyBreakdownItem] = byModel
                .sorted { $0.value > $1.value }
                .prefix(4)
                .filter { $0.value > 0 }
                .map { model, val in
                    WeeklyBreakdownItem(
                        id: "model-\(model)",
                        label: model,
                        share: Double(val) / Double(denom),
                        tokens: val,
                        extraText: nil
                    )
                }

            groups.append(WeeklyUsageGroup(
                id: codec.dayFormatter.string(from: weekStart),
                rangeLabel: rangeLabel,
                subtitle: subtitle,
                totalTokens: totalTokens,
                totalCalls: totalCalls,
                userMessages: userMsgs,
                toolCallCount: toolCount,
                sourceItems: sourceItems,
                modelItems: modelItems
            ))
        }
        return groups
    }

    private nonisolated static func buildToolActivityChart(
        files: [String: CachedTranscriptEntry],
        window: TokenAnalysisWindow
    ) -> MultiLineChartSnapshot {
        let codec = DateCodec()
        let (keys, labels) = makeDayWindow(daysCount: window.rawValue, codec: codec)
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
            metricTitle: "工具调用",
            subtitleCountText: "工具调用 \(TokenFormat.exactInt(grandTotal)) 次",
            dayKeys: keys,
            dayLabels: labels,
            series: series
        )
    }

    private nonisolated static func buildMessageActivityChart(
        files: [String: CachedTranscriptEntry],
        parents: [String: String],
        window: TokenAnalysisWindow,
        dimension: MessageChartDimension
    ) -> MultiLineChartSnapshot {
        let codec = DateCodec()
        let (keys, labels) = makeDayWindow(daysCount: window.rawValue, codec: codec)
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
            return MultiLineChartSnapshot(
                totalCount: totalModelCalls,
                metricTitle: "模型调用",
                subtitleCountText: "另含用户提问 \(TokenFormat.exactInt(totalUserMsgs)) 条",
                dayKeys: keys,
                dayLabels: labels,
                series: series
            )

        case .source:
            let userVals = keys.map { dailyUserMsgs[$0] ?? 0 }
            if totalUserMsgs > 0 {
                series.append(LineChartSeries(
                    id: "用户提问",
                    label: "用户提问",
                    colorIndex: 0,
                    values: userVals,
                    total: totalUserMsgs
                ))
            }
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
            let grandTotal = totalUserMsgs + totalModelCalls
            return MultiLineChartSnapshot(
                totalCount: grandTotal,
                metricTitle: "消息与调用",
                subtitleCountText: "用户提问 \(TokenFormat.exactInt(totalUserMsgs)) 条 · 模型调用 \(TokenFormat.exactInt(totalModelCalls)) 次",
                dayKeys: keys,
                dayLabels: labels,
                series: series
            )
        }
    }
}
