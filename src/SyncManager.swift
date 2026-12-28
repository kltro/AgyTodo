import CFNetwork
import Foundation
import SwiftUI

struct SyncConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var remote: String = "gdrive:AgyDockSync"
    var deviceId: String = ""
    var deviceName: String = ""

    static func defaultDeviceName() -> String {
        let raw = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !raw.isEmpty {
            return raw
        }
        let host = ProcessInfo.processInfo.hostName
            .replacingOccurrences(of: ".local", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty ? "Mac" : host
    }

    static func generateDeviceID() -> String {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        return "mac-\(suffix)"
    }
}

struct DeviceTokenSnapshot: Codable, Equatable, Sendable {
    var version: Int = 1
    var deviceId: String
    var deviceName: String
    var platform: String
    var updatedAt: String
    var files: [String: CachedTranscriptEntry]
    var titles: [String: String]
    var parents: [String: String]
}

struct DeviceTodoSnapshot: Codable, Equatable, Sendable {
    var version: Int = 1
    var deviceId: String
    var deviceName: String
    var platform: String
    var updatedAt: String
    var items: [TodoItem]
    var tombstones: [String: String]
}

struct SyncedDeviceInfo: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var platform: String
    var updatedAt: String
    var conversationCount: Int
    var isLocal: Bool
}

struct TodoMergeResult: Sendable {
    var items: [TodoItem]
    var tombstones: [String: String]
    var changed: Bool
}

enum SyncConfigStore {
    nonisolated static let todoDirURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/todo", isDirectory: true)
    nonisolated static let configFileURL = todoDirURL.appendingPathComponent("sync_config.json")
    nonisolated static let syncRootDirURL = todoDirURL.appendingPathComponent("sync", isDirectory: true)
    nonisolated static let devicesDirURL = syncRootDirURL.appendingPathComponent("devices", isDirectory: true)
    nonisolated static let todosDirURL = syncRootDirURL.appendingPathComponent("todos", isDirectory: true)

    nonisolated static func loadOrCreate() -> SyncConfig {
        if let data = try? Data(contentsOf: configFileURL),
           var decoded = try? JSONDecoder().decode(SyncConfig.self, from: data) {
            var updated = false
            if decoded.deviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                decoded.deviceId = SyncConfig.generateDeviceID()
                updated = true
            }
            if decoded.deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                decoded.deviceName = SyncConfig.defaultDeviceName()
                updated = true
            }
            if decoded.remote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                decoded.remote = "gdrive:AgyDockSync"
                updated = true
            }
            if updated {
                save(decoded)
            }
            return decoded
        }

        let created = SyncConfig(
            enabled: false,
            remote: "gdrive:AgyDockSync",
            deviceId: SyncConfig.generateDeviceID(),
            deviceName: SyncConfig.defaultDeviceName()
        )
        save(created)
        return created
    }

    nonisolated static func save(_ config: SyncConfig) {
        let fm = FileManager.default
        try? fm.createDirectory(at: todoDirURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let encoded = try? encoder.encode(config) else { return }
        let tmpURL = todoDirURL.appendingPathComponent(".sync_config.\(ProcessInfo.processInfo.processIdentifier).tmp")
        do {
            try encoded.write(to: tmpURL, options: .atomic)
            _ = try fm.replaceItemAt(configFileURL, withItemAt: tmpURL)
        } catch {
            try? encoded.write(to: configFileURL, options: .atomic)
            try? fm.removeItem(at: tmpURL)
        }
    }

    nonisolated static func ensureSyncDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: devicesDirURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: todosDirURL, withIntermediateDirectories: true)
    }

    nonisolated static func shortDeviceTag(for deviceId: String) -> String {
        let alnum = deviceId.filter { $0.isLetter || $0.isNumber }
        return String(alnum.suffix(4)).lowercased()
    }
}

enum TodoSyncMerger {
    nonisolated static func merge(
        localItems: [TodoItem],
        localTombstones: [String: String],
        remoteSnapshots: [DeviceTodoSnapshot]
    ) -> TodoMergeResult {
        var mergedTombstones = localTombstones
        for snap in remoteSnapshots {
            for (id, ts) in snap.tombstones {
                if let existing = mergedTombstones[id] {
                    if ts > existing {
                        mergedTombstones[id] = ts
                    }
                } else {
                    mergedTombstones[id] = ts
                }
            }
        }

        struct Candidate {
            var item: TodoItem
            var sourceDeviceId: String
        }

        var bestById: [String: Candidate] = [:]
        for item in localItems {
            bestById[item.id] = Candidate(item: item, sourceDeviceId: "")
        }

        for snap in remoteSnapshots {
            for item in snap.items {
                if let existing = bestById[item.id] {
                    if isNewerCandidate(item: item, sourceDeviceId: snap.deviceId, than: existing.item, existingDeviceId: existing.sourceDeviceId) {
                        bestById[item.id] = Candidate(item: item, sourceDeviceId: snap.deviceId)
                    }
                } else {
                    bestById[item.id] = Candidate(item: item, sourceDeviceId: snap.deviceId)
                }
            }
        }

        var finalItems: [TodoItem] = []
        for (id, cand) in bestById {
            if let deletedAt = mergedTombstones[id], deletedAt >= cand.item.updatedAt {
                continue
            }
            finalItems.append(cand.item)
        }

        finalItems.sort { a, b in
            if a.createdAt != b.createdAt {
                return a.createdAt < b.createdAt
            }
            return a.id < b.id
        }

        let localMap = Dictionary(localItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let finalMap = Dictionary(finalItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let changed = (localMap != finalMap) || (mergedTombstones != localTombstones)

        return TodoMergeResult(items: finalItems, tombstones: mergedTombstones, changed: changed)
    }

    private nonisolated static func isNewerCandidate(
        item: TodoItem,
        sourceDeviceId: String,
        than existing: TodoItem,
        existingDeviceId: String
    ) -> Bool {
        if item.updatedAt != existing.updatedAt {
            return item.updatedAt > existing.updatedAt
        }
        if item.completed != existing.completed {
            return item.completed && !existing.completed
        }
        return sourceDeviceId > existingDeviceId
    }
}

@MainActor
final class SyncManager: ObservableObject {
    @Published var config: SyncConfig
    @Published var isSyncing: Bool = false
    @Published var lastSyncedAt: Date? = nil
    @Published var lastSyncError: String? = nil
    @Published var rclonePath: String? = nil
    @Published var configuredRemotes: [String] = []

    private nonisolated static let autoSyncInterval: TimeInterval = 60
    private let syncQueue = DispatchQueue(label: "com.agydock.cloud-sync", qos: .utility)
    private var needsFollowUpSync = false
    private weak var boundTodoStore: TodoStore?
    private weak var boundTokenStore: TokenStore?

    init() {
        self.config = SyncConfigStore.loadOrCreate()
        refreshRcloneEnvironment()
    }

    func bind(todoStore: TodoStore, tokenStore: TokenStore) {
        self.boundTodoStore = todoStore
        self.boundTokenStore = tokenStore
    }

    func refreshRcloneEnvironment() {
        let detected = Self.detectRcloneExecutable()
        self.rclonePath = detected
        guard let exe = detected else {
            self.configuredRemotes = []
            return
        }
        syncQueue.async { [weak self] in
            let remotes = Self.listRemotes(rcloneExecutable: exe)
            Task { @MainActor [weak self] in
                self?.configuredRemotes = remotes
            }
        }
    }

    func saveConfigAndSyncIfEnabled() {
        config.remote = config.remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.remote.isEmpty {
            config.remote = "gdrive:AgyDockSync"
        }
        config.deviceName = config.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.deviceName.isEmpty {
            config.deviceName = SyncConfig.defaultDeviceName()
        }
        SyncConfigStore.save(config)
        if config.enabled {
            syncNow(force: true)
        } else {
            boundTokenStore?.reloadRemoteDeviceSnapshots()
        }
    }

    func syncIfNeeded(minInterval: TimeInterval = SyncManager.autoSyncInterval) {
        guard config.enabled else { return }
        if isSyncing {
            needsFollowUpSync = true
            return
        }
        if let last = lastSyncedAt, Date().timeIntervalSince(last) < minInterval {
            return
        }
        syncNow(force: false)
    }

    func markLocalTodoMutated() {
        guard config.enabled else { return }
        syncNow(force: true)
    }

    func syncNow(force: Bool = true) {
        guard config.enabled || force else { return }
        guard let todoStore = boundTodoStore, let tokenStore = boundTokenStore else { return }
        if isSyncing {
            needsFollowUpSync = true
            return
        }
        guard let exe = rclonePath ?? Self.detectRcloneExecutable() else {
            lastSyncError = "未检测到 rclone，请先执行 brew install rclone 并完成 Google Drive 授权"
            return
        }
        rclonePath = exe
        let trimmedRemote = config.remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRemote.isEmpty else {
            lastSyncError = "远端同步路径不能为空（例如 gdrive:AgyDockSync）"
            return
        }

        isSyncing = true
        lastSyncError = nil
        needsFollowUpSync = false

        let currentConfig = config
        let localItems = todoStore.items
        let localTombstones = todoStore.tombstones
        let localTokenPayload = tokenStore.exportLocalDeviceSnapshot(config: currentConfig)

        syncQueue.async { [weak self] in
            let outcome = Self.performBidirectionalSync(
                rcloneExecutable: exe,
                config: currentConfig,
                localItems: localItems,
                localTombstones: localTombstones,
                localTokenSnapshot: localTokenPayload
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let merge = outcome.mergeResult, merge.changed {
                    self.boundTodoStore?.applySyncedState(items: merge.items, tombstones: merge.tombstones)
                }
                self.boundTokenStore?.reloadRemoteDeviceSnapshots()
                self.isSyncing = false
                if let err = outcome.error {
                    self.lastSyncError = err
                } else {
                    self.lastSyncError = nil
                    self.lastSyncedAt = Date()
                }
                if self.needsFollowUpSync {
                    self.needsFollowUpSync = false
                    self.syncNow(force: true)
                }
            }
        }
    }

    var lastSyncedText: String {
        guard let date = lastSyncedAt else { return "尚未云同步" }
        let formatted = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        return "云同步于 \(formatted)"
    }

    // MARK: - 后台 rclone 执行与代理透传

    private struct SyncOutcome: Sendable {
        var mergeResult: TodoMergeResult?
        var error: String?
    }

    private nonisolated static func performBidirectionalSync(
        rcloneExecutable: String,
        config: SyncConfig,
        localItems: [TodoItem],
        localTombstones: [String: String],
        localTokenSnapshot: DeviceTokenSnapshot
    ) -> SyncOutcome {
        SyncConfigStore.ensureSyncDirectories()
        let remoteBase = config.remote.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        let localTokenURL = SyncConfigStore.devicesDirURL.appendingPathComponent("\(config.deviceId).json")
        let localTodoURL = SyncConfigStore.todosDirURL.appendingPathComponent("\(config.deviceId).json")

        let nowISO = Date().ISO8601Format()
        let localTodoSnapshot = DeviceTodoSnapshot(
            version: 1,
            deviceId: config.deviceId,
            deviceName: config.deviceName,
            platform: "macOS",
            updatedAt: nowISO,
            items: localItems,
            tombstones: localTombstones
        )

        guard writeJSONAtomically(localTokenSnapshot, to: localTokenURL),
              writeJSONAtomically(localTodoSnapshot, to: localTodoURL) else {
            return SyncOutcome(mergeResult: nil, error: "写入本地同步快照失败")
        }

        // 1. 上传本机 Token 快照
        if let err = runRclone(
            executable: rcloneExecutable,
            args: ["copyto", localTokenURL.path, "\(remoteBase)/devices/\(config.deviceId).json"]
        ) {
            return SyncOutcome(mergeResult: nil, error: err)
        }

        // 2. 拉取其他设备 Token 快照
        if let err = runRclone(
            executable: rcloneExecutable,
            args: ["copy", "\(remoteBase)/devices", SyncConfigStore.devicesDirURL.path, "--exclude", "\(config.deviceId).json"]
        ) {
            return SyncOutcome(mergeResult: nil, error: err)
        }

        // 3. 上传本机待办快照
        if let err = runRclone(
            executable: rcloneExecutable,
            args: ["copyto", localTodoURL.path, "\(remoteBase)/todos/\(config.deviceId).json"]
        ) {
            return SyncOutcome(mergeResult: nil, error: err)
        }

        // 4. 拉取其他设备待办快照
        if let err = runRclone(
            executable: rcloneExecutable,
            args: ["copy", "\(remoteBase)/todos", SyncConfigStore.todosDirURL.path, "--exclude", "\(config.deviceId).json"]
        ) {
            return SyncOutcome(mergeResult: nil, error: err)
        }

        // 5. 读取并合并全设备待办
        let remoteTodos = loadRemoteTodoSnapshots(excluding: config.deviceId)
        let mergeResult = TodoSyncMerger.merge(
            localItems: localItems,
            localTombstones: localTombstones,
            remoteSnapshots: remoteTodos
        )

        // 如果合并产生更新，回写云端我方待办终态快照，便于其余设备下次直取
        if mergeResult.changed {
            let updatedSnapshot = DeviceTodoSnapshot(
                version: 1,
                deviceId: config.deviceId,
                deviceName: config.deviceName,
                platform: "macOS",
                updatedAt: Date().ISO8601Format(),
                items: mergeResult.items,
                tombstones: mergeResult.tombstones
            )
            if writeJSONAtomically(updatedSnapshot, to: localTodoURL) {
                _ = runRclone(
                    executable: rcloneExecutable,
                    args: ["copyto", localTodoURL.path, "\(remoteBase)/todos/\(config.deviceId).json"]
                )
            }
        }

        return SyncOutcome(mergeResult: mergeResult, error: nil)
    }

    private nonisolated static func loadRemoteTodoSnapshots(excluding selfDeviceId: String) -> [DeviceTodoSnapshot] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: SyncConfigStore.todosDirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let decoder = JSONDecoder()
        var out: [DeviceTodoSnapshot] = []
        for url in urls where url.pathExtension.lowercased() == "json" {
            let stem = url.deletingPathExtension().lastPathComponent
            if stem == selfDeviceId {
                continue
            }
            if let data = try? Data(contentsOf: url),
               let snap = try? decoder.decode(DeviceTodoSnapshot.self, from: data) {
                out.append(snap)
            }
        }
        return out
    }

    private nonisolated static func writeJSONAtomically<T: Encodable>(_ value: T, to targetURL: URL) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return false }
        let tmpURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".\(targetURL.lastPathComponent).\(ProcessInfo.processInfo.processIdentifier).tmp")
        do {
            try data.write(to: tmpURL, options: .atomic)
            _ = try fm.replaceItemAt(targetURL, withItemAt: tmpURL)
            return true
        } catch {
            try? data.write(to: targetURL, options: .atomic)
            try? fm.removeItem(at: tmpURL)
            return FileManager.default.fileExists(atPath: targetURL.path)
        }
    }

    nonisolated static func detectRcloneExecutable() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/rclone",
            "/usr/local/bin/rclone",
            "\(home)/.local/bin/rclone",
            "/usr/bin/rclone",
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/rclone"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    private nonisolated static func listRemotes(rcloneExecutable: String) -> [String] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: rcloneExecutable)
        proc.arguments = ["listremotes"]
        proc.environment = environmentWithSystemProxy()
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8) else {
            return []
        }
        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private nonisolated static func runRclone(executable: String, args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args + ["--contimeout", "15s", "--timeout", "30s", "--retries", "2"]
        proc.environment = environmentWithSystemProxy()
        let errPipe = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return "启动 rclone 失败：\(error.localizedDescription)"
        }

        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let rawErr = (String(data: errData, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if rawErr.contains("didn't find section in config file") {
                return "未在 rclone 中找到远端配置，请先运行 rclone config 创建同名 Google Drive 远端"
            }
            if rawErr.isEmpty {
                return "rclone 同步失败（退出码 \(proc.terminationStatus)）"
            }
            let firstLine = rawErr.components(separatedBy: .newlines).last ?? rawErr
            return "rclone 同步失败：\(firstLine)"
        }
        return nil
    }

    nonisolated static func environmentWithSystemProxy() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let hasHTTPS = !(env["HTTPS_PROXY"]?.isEmpty ?? true) || !(env["https_proxy"]?.isEmpty ?? true)
        let hasHTTP = !(env["HTTP_PROXY"]?.isEmpty ?? true) || !(env["http_proxy"]?.isEmpty ?? true)
        if hasHTTPS && hasHTTP {
            return env
        }

        guard let cfDict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return env
        }

        if !hasHTTPS,
           let enabled = cfDict[kCFNetworkProxiesHTTPSEnable as String] as? Int, enabled == 1,
           let host = cfDict[kCFNetworkProxiesHTTPSProxy as String] as? String, !host.isEmpty,
           let port = cfDict[kCFNetworkProxiesHTTPSPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTPS_PROXY"] = url
            env["https_proxy"] = url
        }

        if !hasHTTP,
           let enabled = cfDict[kCFNetworkProxiesHTTPEnable as String] as? Int, enabled == 1,
           let host = cfDict[kCFNetworkProxiesHTTPProxy as String] as? String, !host.isEmpty,
           let port = cfDict[kCFNetworkProxiesHTTPPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTP_PROXY"] = url
            env["http_proxy"] = url
        }

        if (env["ALL_PROXY"]?.isEmpty ?? true),
           let enabled = cfDict[kCFNetworkProxiesSOCKSEnable as String] as? Int, enabled == 1,
           let host = cfDict[kCFNetworkProxiesSOCKSProxy as String] as? String, !host.isEmpty,
           let port = cfDict[kCFNetworkProxiesSOCKSPort as String] as? Int, port > 0 {
            let url = "socks5://\(host):\(port)"
            env["ALL_PROXY"] = url
            env["all_proxy"] = url
            if env["HTTPS_PROXY"]?.isEmpty ?? true {
                env["HTTPS_PROXY"] = url
                env["https_proxy"] = url
            }
        }

        if let exceptions = cfDict[kCFNetworkProxiesExceptionsList as String] as? [String],
           !exceptions.isEmpty,
           (env["NO_PROXY"]?.isEmpty ?? true) {
            let joined = exceptions.joined(separator: ",")
            env["NO_PROXY"] = joined
            env["no_proxy"] = joined
        }

        return env
    }
}
