import Foundation
import SwiftUI

struct DayTokenBucket: Codable, Equatable {
    var totals: TokenTotals = TokenTotals()
    var byModel: [String: TokenTotals] = [:]
}

struct CachedTranscriptEntry: Codable, Equatable {
    var mtime: Double
    var fileSize: UInt64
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

    @Published var selectedRange: TokenRange = .last7Days {
        didSet {
            if selectedRange != oldValue {
                rebuildSnapshot()
            }
        }
    }
    @Published var metricMode: TokenMetricMode = .total
    @Published var isScanning: Bool = false
    @Published var lastError: String? = nil
    @Published var snapshot: TokenSnapshot = .empty(range: .last7Days)
    @Published var lastUpdatedAt: Date? = nil

    private var cachedFiles: [String: CachedTranscriptEntry] = [:]
    private var conversationTitles: [String: String] = [:]
    private var conversationParents: [String: String] = [:]
    private var hasLoadedOnce = false
    private let scanQueue = DispatchQueue(label: "com.agydock.token-scanner", qos: .utility)

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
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
                self.rebuildSnapshot()
            }
        }
    }

    var lastUpdatedText: String {
        guard let date = lastUpdatedAt else { return "尚未扫描" }
        return "更新于 \(Self.timeFormatter.string(from: date))"
    }

    func buildSummaryText() -> String {
        let s = snapshot
        var lines: [String] = []
        lines.append("Antigravity Token 统计（\(s.range.label)）")
        lines.append("- 总 Token：\(TokenFormat.exact(s.totals.totalTokens))（\(TokenFormat.compact(s.totals.totalTokens))）")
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

    private func rebuildSnapshot() {
        snapshot = Self.aggregate(
            files: cachedFiles,
            titles: conversationTitles,
            parents: conversationParents,
            range: selectedRange,
            updatedAt: lastUpdatedAt
        )
    }

    static func runVerificationDump() {
        let t0 = CFAbsoluteTimeGetCurrent()
        let result = performScan(forceFullRescan: false)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let allSnap = aggregate(
            files: result.files,
            titles: result.titles,
            parents: result.parents,
            range: .all,
            updatedAt: Date()
        )
        let weekSnap = aggregate(
            files: result.files,
            titles: result.titles,
            parents: result.parents,
            range: .last7Days,
            updatedAt: Date()
        )
        print(String(format: "SCAN_MS=%.1f FILES=%d RESCANNED=%d", elapsedMs, result.files.count, result.rescannedCount))
        print("ALL calls=\(allSnap.totals.calls) in=\(allSnap.totals.inputTokens) cache=\(allSnap.totals.cacheReadTokens) out=\(allSnap.totals.outputTokens) total=\(allSnap.totals.totalTokens)")
        print("LAST7 calls=\(weekSnap.totals.calls) in=\(weekSnap.totals.inputTokens) cache=\(weekSnap.totals.cacheReadTokens) out=\(weekSnap.totals.outputTokens) total=\(weekSnap.totals.totalTokens) active_convs=\(weekSnap.activeConversationCount)")
        for row in weekSnap.dailyRows {
            print("  DAY \(row.day) calls=\(row.totals.calls) in=\(row.totals.inputTokens) cache=\(row.totals.cacheReadTokens) out=\(row.totals.outputTokens) total=\(row.totals.totalTokens)")
        }
        print("TOP_MODELS:")
        for m in allSnap.modelRows.prefix(6) {
            print("  MODEL \(m.model) calls=\(m.totals.calls) total=\(m.totals.totalTokens)")
        }
        print("TOP_CONVS_7D:")
        for c in weekSnap.topConversations.prefix(5) {
            print("  CONV \(c.conversationId) total=\(c.totals.totalTokens) title=\(c.title)")
        }
    }

    private struct ScanResult {
        var files: [String: CachedTranscriptEntry]
        var titles: [String: String]
        var parents: [String: String]
        var rescannedCount: Int
    }

    private static func loadCache() -> [String: CachedTranscriptEntry] {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let decoded = try? JSONDecoder().decode(TokenCacheFile.self, from: data),
              decoded.version == 1 else {
            return [:]
        }
        return decoded.files
    }

    private static func saveCache(_ files: [String: CachedTranscriptEntry]) {
        try? FileManager.default.createDirectory(at: cacheDirURL, withIntermediateDirectories: true)
        let payload = TokenCacheFile(version: 1, files: files)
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
                    let byDay = parseTranscriptFile(atPath: logURL.path)
                    nextCache[convId] = CachedTranscriptEntry(
                        mtime: mtime,
                        fileSize: fileSize,
                        byDay: byDay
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

    private static func parseTranscriptFile(atPath path: String) -> [String: DayTokenBucket] {
        guard let file = fopen(path, "r") else { return [:] }
        defer { fclose(file) }

        var byDay: [String: DayTokenBucket] = [:]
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
            if !isPlanner && !isCheckpoint {
                continue
            }

            let data = Data(bytesNoCopy: ptr, count: length, deallocator: .none)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String,
                  type == "PLANNER_RESPONSE" || type == "CHECKPOINT" else {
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

            let dayKey: String
            if let ts = obj["created_at"] as? String, let parsed = parseISODate(ts) {
                dayKey = dayFormatter.string(from: parsed)
            } else {
                dayKey = "unknown"
            }

            var bucket = byDay[dayKey] ?? DayTokenBucket()
            bucket.totals.add(input: inp, cacheRead: cache, output: out)
            var modelTotals = bucket.byModel[model] ?? TokenTotals()
            modelTotals.add(input: inp, cacheRead: cache, output: out)
            bucket.byModel[model] = modelTotals
            byDay[dayKey] = bucket
        }

        return byDay
    }

    private static func int64Value(_ raw: Any?) -> Int64 {
        if let n = raw as? NSNumber {
            return n.int64Value
        }
        if let i = raw as? Int64 {
            return i
        }
        if let i = raw as? Int {
            return Int64(i)
        }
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

    private static func aggregate(
        files: [String: CachedTranscriptEntry],
        titles: [String: String],
        parents: [String: String],
        range: TokenRange,
        updatedAt: Date?
    ) -> TokenSnapshot {
        let minDayKey: String?
        if let days = range.dayCount {
            let cal = Calendar(identifier: .gregorian)
            let todayStart = cal.startOfDay(for: Date())
            if let startDate = cal.date(byAdding: .day, value: -(days - 1), to: todayStart) {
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
}
