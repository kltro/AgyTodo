import CFNetwork
import CryptoKit
import Foundation
import SwiftUI

struct SyncConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var syncTodos: Bool = true
    var remote: String = "gdrive:AgyDockSync"
    var deviceId: String = ""
    var deviceName: String = ""

    enum CodingKeys: String, CodingKey {
        case enabled
        case syncTodos
        case remote
        case deviceId
        case deviceName
    }

    init(
        enabled: Bool = false,
        syncTodos: Bool = true,
        remote: String = "gdrive:AgyDockSync",
        deviceId: String = "",
        deviceName: String = ""
    ) {
        self.enabled = enabled
        self.syncTodos = syncTodos
        self.remote = remote
        self.deviceId = deviceId
        self.deviceName = deviceName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        syncTodos = try container.decodeIfPresent(Bool.self, forKey: .syncTodos) ?? true
        remote = try container.decodeIfPresent(String.self, forKey: .remote) ?? "gdrive:AgyDockSync"
        deviceId = try container.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
        deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
    }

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

struct SyncUploadState: Codable, Equatable, Sendable {
    var remote: String = ""
    var deviceId: String? = nil
    var tokenDigest: String? = nil
    var todoDigest: String? = nil
}

enum SyncConfigStore {
    nonisolated static let todoDirURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/todo", isDirectory: true)
    nonisolated static let configFileURL = todoDirURL.appendingPathComponent("sync_config.json")
    nonisolated static let syncRootDirURL = todoDirURL.appendingPathComponent("sync", isDirectory: true)
    nonisolated static let devicesDirURL = syncRootDirURL.appendingPathComponent("devices", isDirectory: true)
    nonisolated static let todosDirURL = syncRootDirURL.appendingPathComponent("todos", isDirectory: true)
    nonisolated static let uploadStateFileURL = syncRootDirURL.appendingPathComponent(".upload_state.json")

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
            syncTodos: true,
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
        remoteSnapshots: [DeviceTodoSnapshot],
        localDeviceId: String = "",
        localDeviceName: String = ""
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

        // 建立短 tag -> (deviceId, deviceName) 与 deviceId -> 最新 deviceName 映射
        var tagToDevice: [String: (id: String, name: String)] = [:]
        var latestNameByDeviceId: [String: (updatedAt: String, name: String)] = [:]

        for snap in remoteSnapshots {
            let devId = snap.deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
            let devName = snap.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !devId.isEmpty {
                let tag = SyncConfigStore.shortDeviceTag(for: devId)
                if !tag.isEmpty {
                    tagToDevice[tag] = (devId, devName)
                }
                if !devName.isEmpty {
                    if let prev = latestNameByDeviceId[devId] {
                        if snap.updatedAt >= prev.updatedAt {
                            latestNameByDeviceId[devId] = (snap.updatedAt, devName)
                        }
                    } else {
                        latestNameByDeviceId[devId] = (snap.updatedAt, devName)
                    }
                }
            }
        }

        let trimmedLocalId = localDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLocalName = localDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLocalId.isEmpty {
            let tag = SyncConfigStore.shortDeviceTag(for: trimmedLocalId)
            if !tag.isEmpty {
                tagToDevice[tag] = (trimmedLocalId, trimmedLocalName)
            }
            if !trimmedLocalName.isEmpty {
                // 本机当前配置名称具有最高权威优先级
                latestNameByDeviceId[trimmedLocalId] = ("9999-99-99T99:99:99Z", trimmedLocalName)
            }
        }

        func inferSourceFromID(_ itemId: String) -> (id: String, name: String)? {
            guard itemId.hasPrefix("todo-") else { return nil }
            let rest = itemId.dropFirst(5)
            guard let dashIdx = rest.firstIndex(of: "-") else { return nil }
            let tag = String(rest[..<dashIdx]).lowercased()
            let seqPart = rest[rest.index(after: dashIdx)...]
            guard !tag.isEmpty, !seqPart.isEmpty, seqPart.allSatisfy(\.isNumber) else { return nil }
            return tagToDevice[tag]
        }

        let localIdSet = Set(localItems.map(\.id))
        var remoteIdSet = Set<String>()
        for snap in remoteSnapshots {
            for item in snap.items {
                remoteIdSet.insert(item.id)
            }
        }

        struct Candidate {
            var item: TodoItem
            var sourceDeviceId: String
        }

        var bestById: [String: Candidate] = [:]
        for var item in localItems {
            if item.sourceDeviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let inferred = inferSourceFromID(item.id) {
                    item.sourceDeviceId = inferred.id
                    if item.sourceDeviceName.isEmpty {
                        item.sourceDeviceName = inferred.name
                    }
                } else if !remoteIdSet.contains(item.id), !trimmedLocalId.isEmpty {
                    item.sourceDeviceId = trimmedLocalId
                    item.sourceDeviceName = trimmedLocalName
                }
            }
            bestById[item.id] = Candidate(item: item, sourceDeviceId: trimmedLocalId)
        }

        for snap in remoteSnapshots {
            let snapDevId = snap.deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
            let snapDevName = snap.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            for var item in snap.items {
                if item.sourceDeviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let inferred = inferSourceFromID(item.id) {
                        item.sourceDeviceId = inferred.id
                        if item.sourceDeviceName.isEmpty {
                            item.sourceDeviceName = inferred.name
                        }
                    } else if !localIdSet.contains(item.id), !snapDevId.isEmpty {
                        item.sourceDeviceId = snapDevId
                        item.sourceDeviceName = snapDevName
                    }
                }
                if let existing = bestById[item.id] {
                    if isNewerCandidate(item: item, sourceDeviceId: snapDevId, than: existing.item, existingDeviceId: existing.sourceDeviceId) {
                        if item.sourceDeviceId.isEmpty, !existing.item.sourceDeviceId.isEmpty {
                            item.sourceDeviceId = existing.item.sourceDeviceId
                            item.sourceDeviceName = existing.item.sourceDeviceName
                        }
                        bestById[item.id] = Candidate(item: item, sourceDeviceId: snapDevId)
                    } else if existing.item.sourceDeviceId.isEmpty, !item.sourceDeviceId.isEmpty {
                        var patched = existing.item
                        patched.sourceDeviceId = item.sourceDeviceId
                        patched.sourceDeviceName = item.sourceDeviceName
                        bestById[item.id] = Candidate(item: patched, sourceDeviceId: existing.sourceDeviceId)
                    }
                } else {
                    bestById[item.id] = Candidate(item: item, sourceDeviceId: snapDevId)
                }
            }
        }

        var finalItems: [TodoItem] = []
        for (id, cand) in bestById {
            if let deletedAt = mergedTombstones[id], deletedAt >= cand.item.updatedAt {
                continue
            }
            var item = cand.item
            if !item.sourceDeviceId.isEmpty,
               let latest = latestNameByDeviceId[item.sourceDeviceId],
               !latest.name.isEmpty {
                item.sourceDeviceName = latest.name
            }
            finalItems.append(item)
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
        if item.sourceDeviceId.isEmpty != existing.sourceDeviceId.isEmpty {
            return !item.sourceDeviceId.isEmpty
        }
        let lhs = item.sourceDeviceId.isEmpty ? sourceDeviceId : item.sourceDeviceId
        let rhs = existing.sourceDeviceId.isEmpty ? existingDeviceId : existing.sourceDeviceId
        return lhs > rhs
    }
}

@MainActor
final class SyncManager: ObservableObject {
    @Published var config: SyncConfig
    @Published var isSyncing: Bool = false {
        didSet { onSyncStateChanged?() }
    }
    @Published var lastSyncedAt: Date? = nil {
        didSet { onSyncStateChanged?() }
    }
    @Published var lastSyncError: String? = nil {
        didSet { onSyncStateChanged?() }
    }
    @Published var rclonePath: String? = nil
    @Published var configuredRemotes: [String] = []

    var onSyncStateChanged: (() -> Void)?

    private nonisolated static let autoSyncInterval: TimeInterval = 60
    private let syncQueue = DispatchQueue(label: "com.agydock.cloud-sync", qos: .utility)
    private var needsFollowUpSync = false
    private var needsFollowUpForce = false
    private var needsFollowUpRefreshTokens = false
    private var needsFollowUpForceUpload = false
    private weak var boundTodoStore: TodoStore?
    private weak var boundTokenStore: TokenStore?

    init() {
        self.config = SyncConfigStore.loadOrCreate()
        refreshRcloneEnvironment()
    }

    func bind(todoStore: TodoStore, tokenStore: TokenStore) {
        self.boundTodoStore = todoStore
        self.boundTokenStore = tokenStore
        todoStore.currentDeviceId = config.deviceId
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

    func setSyncTodos(_ enabled: Bool) {
        config.syncTodos = enabled
        saveConfigAndSyncIfEnabled(triggerSyncIfEnabled: enabled)
    }

    func saveConfigAndSyncIfEnabled(triggerSyncIfEnabled: Bool = true) {
        config.remote = config.remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.remote.isEmpty {
            config.remote = "gdrive:AgyDockSync"
        }
        config.deviceName = config.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.deviceName.isEmpty {
            config.deviceName = SyncConfig.defaultDeviceName()
        }
        SyncConfigStore.save(config)
        boundTodoStore?.currentDeviceId = config.deviceId
        boundTokenStore?.reloadRemoteDeviceSnapshots()
        if config.enabled && triggerSyncIfEnabled {
            syncNow(force: true)
        }
    }

    func syncIfNeeded(minInterval: TimeInterval = SyncManager.autoSyncInterval) {
        guard config.enabled else { return }
        if isSyncing {
            return
        }
        if let last = lastSyncedAt, Date().timeIntervalSince(last) < minInterval {
            return
        }
        syncNow(force: false)
    }

    func markLocalTodoMutated() {
        guard config.enabled && config.syncTodos else { return }
        syncNow(force: true, refreshLocalTokensFirst: false, forceUpload: false)
    }

    func syncNow(force: Bool = true, refreshLocalTokensFirst: Bool? = nil, forceUpload: Bool? = nil) {
        guard config.enabled || force else { return }
        guard boundTodoStore != nil, let tokenStore = boundTokenStore else { return }
        let effectiveRefresh = (refreshLocalTokensFirst ?? force) || !tokenStore.hasCompletedInitialScan
        let effectiveForceUpload = forceUpload ?? force
        if isSyncing {
            needsFollowUpSync = true
            needsFollowUpForce = needsFollowUpForce || force
            needsFollowUpRefreshTokens = needsFollowUpRefreshTokens || effectiveRefresh
            needsFollowUpForceUpload = needsFollowUpForceUpload || effectiveForceUpload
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
        needsFollowUpForce = false
        needsFollowUpRefreshTokens = false
        needsFollowUpForceUpload = false

        if effectiveRefresh || tokenStore.isScanning {
            tokenStore.refresh(forceFullRescan: false) { [weak self] in
                self?.executeSyncPipeline(executable: exe, forceUpload: effectiveForceUpload)
            }
        } else {
            executeSyncPipeline(executable: exe, forceUpload: effectiveForceUpload)
        }
    }

    private func executeSyncPipeline(executable: String, forceUpload: Bool) {
        guard let todoStore = boundTodoStore, let tokenStore = boundTokenStore else {
            isSyncing = false
            return
        }
        let currentConfig = config
        let localItems = todoStore.items
        let localTombstones = todoStore.tombstones
        let localTokenPayload = tokenStore.exportLocalDeviceSnapshot(config: currentConfig)

        syncQueue.async { [weak self] in
            let outcome = Self.performBidirectionalSync(
                rcloneExecutable: executable,
                config: currentConfig,
                forceUpload: forceUpload,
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
                    let nextForce = self.needsFollowUpForce
                    let nextRefreshTokens = self.needsFollowUpRefreshTokens
                    let nextForceUpload = self.needsFollowUpForceUpload
                    self.needsFollowUpSync = false
                    self.needsFollowUpForce = false
                    self.needsFollowUpRefreshTokens = false
                    self.needsFollowUpForceUpload = false
                    self.syncNow(
                        force: nextForce,
                        refreshLocalTokensFirst: nextRefreshTokens,
                        forceUpload: nextForceUpload
                    )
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

    private struct TokenContentFingerprintPayload: Encodable {
        var deviceId: String
        var deviceName: String
        var platform: String
        var files: [String: CachedTranscriptEntry]
        var titles: [String: String]
        var parents: [String: String]
    }

    private struct TodoContentFingerprintPayload: Encodable {
        var deviceId: String
        var deviceName: String
        var platform: String
        var items: [TodoItem]
        var tombstones: [String: String]
    }

    nonisolated static func tokenContentDigest(for snapshot: DeviceTokenSnapshot) -> String {
        let payload = TokenContentFingerprintPayload(
            deviceId: snapshot.deviceId,
            deviceName: snapshot.deviceName,
            platform: snapshot.platform,
            files: snapshot.files,
            titles: snapshot.titles,
            parents: snapshot.parents
        )
        return sha256Hex(of: payload)
    }

    nonisolated static func todoContentDigest(for snapshot: DeviceTodoSnapshot) -> String {
        let payload = TodoContentFingerprintPayload(
            deviceId: snapshot.deviceId,
            deviceName: snapshot.deviceName,
            platform: snapshot.platform,
            items: snapshot.items,
            tombstones: snapshot.tombstones
        )
        return sha256Hex(of: payload)
    }

    private nonisolated static func sha256Hex<T: Encodable>(of value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else {
            return UUID().uuidString
        }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func loadUploadState(
        from stateURL: URL = SyncConfigStore.uploadStateFileURL
    ) -> SyncUploadState {
        guard let data = try? Data(contentsOf: stateURL.resolvingSymlinksInPath()),
              let state = try? JSONDecoder().decode(SyncUploadState.self, from: data) else {
            return SyncUploadState()
        }
        return state
    }

    private nonisolated static func saveUploadState(
        _ state: SyncUploadState,
        to stateURL: URL = SyncConfigStore.uploadStateFileURL
    ) {
        _ = writeJSONAtomically(state, to: stateURL)
    }

    private final class ParallelSyncAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var errors: [String] = []
        private var tokenUploadSucceeded = false
        private var todoUploadSucceeded = false

        func recordTokenUpload(_ error: String?) {
            lock.lock()
            if let error {
                errors.append(error)
            } else {
                tokenUploadSucceeded = true
            }
            lock.unlock()
        }

        func recordTodoUpload(_ error: String?) {
            lock.lock()
            if let error {
                errors.append(error)
            } else {
                todoUploadSucceeded = true
            }
            lock.unlock()
        }

        func recordDownload(_ error: String?) {
            guard let error else { return }
            lock.lock()
            errors.append(error)
            lock.unlock()
        }

        func snapshot() -> (errors: [String], tokenUploadSucceeded: Bool, todoUploadSucceeded: Bool) {
            lock.lock()
            defer { lock.unlock() }
            return (errors, tokenUploadSucceeded, todoUploadSucceeded)
        }
    }

    private nonisolated static func performBidirectionalSync(
        rcloneExecutable: String,
        config: SyncConfig,
        forceUpload: Bool,
        localItems: [TodoItem],
        localTombstones: [String: String],
        localTokenSnapshot: DeviceTokenSnapshot
    ) -> SyncOutcome {
        SyncConfigStore.ensureSyncDirectories()
        let fm = FileManager.default
        let remoteBase = config.remote.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        var uploadState = loadUploadState()
        if uploadState.remote != remoteBase || uploadState.deviceId != config.deviceId {
            uploadState = SyncUploadState(remote: remoteBase, deviceId: config.deviceId, tokenDigest: nil, todoDigest: nil)
        }

        let needsTokenBootstrap = (uploadState.tokenDigest == nil)
        let needsTodoBootstrap = config.syncTodos && (uploadState.todoDigest == nil)

        let localTokenURL = SyncConfigStore.devicesDirURL.appendingPathComponent("\(config.deviceId).json")
        let tokenDigest = tokenContentDigest(for: localTokenSnapshot)
        let shouldUploadToken = forceUpload
            || needsTokenBootstrap
            || uploadState.tokenDigest != tokenDigest
            || !fm.fileExists(atPath: localTokenURL.path)

        if shouldUploadToken {
            guard writeJSONAtomically(localTokenSnapshot, to: localTokenURL) else {
                return SyncOutcome(mergeResult: nil, error: "写入本地 Token 快照失败")
            }
        }

        let localTodoURL = SyncConfigStore.todosDirURL.appendingPathComponent("\(config.deviceId).json")
        var todoDigest: String? = nil
        var shouldUploadTodo = false
        if config.syncTodos {
            let localTodoSnapshot = DeviceTodoSnapshot(
                version: 1,
                deviceId: config.deviceId,
                deviceName: config.deviceName,
                platform: "macOS",
                updatedAt: Date().ISO8601Format(),
                items: localItems,
                tombstones: localTombstones
            )
            let digest = todoContentDigest(for: localTodoSnapshot)
            todoDigest = digest
            shouldUploadTodo = forceUpload
                || needsTodoBootstrap
                || uploadState.todoDigest != digest
                || !fm.fileExists(atPath: localTodoURL.path)

            if shouldUploadTodo {
                guard writeJSONAtomically(localTodoSnapshot, to: localTodoURL) else {
                    return SyncOutcome(mergeResult: nil, error: "写入本地待办快照失败")
                }
            }
        }

        // 冷启动/切换远端/首次开启待办同步时，先顺序执行一次 copyto 引导建目录，
        // 避免与 rclone copy 并发触发 "directory not found" 或 Google Drive 同名重复文件夹竞态。
        var tokenAlreadyUploaded = false
        var todoAlreadyUploaded = false

        if needsTokenBootstrap {
            if let err = runRclone(
                executable: rcloneExecutable,
                args: ["copyto", localTokenURL.path, "\(remoteBase)/devices/\(config.deviceId).json"]
            ) {
                return SyncOutcome(mergeResult: nil, error: err)
            }
            uploadState.tokenDigest = tokenDigest
            saveUploadState(uploadState)
            tokenAlreadyUploaded = true
        }

        if needsTodoBootstrap, let todoDigest {
            if let err = runRclone(
                executable: rcloneExecutable,
                args: ["copyto", localTodoURL.path, "\(remoteBase)/todos/\(config.deviceId).json"]
            ) {
                return SyncOutcome(mergeResult: nil, error: err)
            }
            uploadState.todoDigest = todoDigest
            saveUploadState(uploadState)
            todoAlreadyUploaded = true
        }

        // 常规同步并行执行互不重叠文件的 rclone 上传与拉取
        let parallelQueue = DispatchQueue(
            label: "com.agydock.rclone-parallel",
            qos: .utility,
            attributes: .concurrent
        )
        let group = DispatchGroup()
        let accumulator = ParallelSyncAccumulator()

        if shouldUploadToken && !tokenAlreadyUploaded {
            group.enter()
            parallelQueue.async {
                let err = runRclone(
                    executable: rcloneExecutable,
                    args: ["copyto", localTokenURL.path, "\(remoteBase)/devices/\(config.deviceId).json"]
                )
                accumulator.recordTokenUpload(err)
                group.leave()
            }
        }

        group.enter()
        parallelQueue.async {
            let err = runRclone(
                executable: rcloneExecutable,
                args: ["copy", "\(remoteBase)/devices", SyncConfigStore.devicesDirURL.path, "--exclude", "\(config.deviceId).json"]
            )
            accumulator.recordDownload(err)
            group.leave()
        }

        if config.syncTodos {
            if shouldUploadTodo && !todoAlreadyUploaded {
                group.enter()
                parallelQueue.async {
                    let err = runRclone(
                        executable: rcloneExecutable,
                        args: ["copyto", localTodoURL.path, "\(remoteBase)/todos/\(config.deviceId).json"]
                    )
                    accumulator.recordTodoUpload(err)
                    group.leave()
                }
            }

            group.enter()
            parallelQueue.async {
                let err = runRclone(
                    executable: rcloneExecutable,
                    args: ["copy", "\(remoteBase)/todos", SyncConfigStore.todosDirURL.path, "--exclude", "\(config.deviceId).json"]
                )
                accumulator.recordDownload(err)
                group.leave()
            }
        }

        group.wait()

        let result = accumulator.snapshot()
        if result.tokenUploadSucceeded {
            uploadState.tokenDigest = tokenDigest
        }
        if result.todoUploadSucceeded, let todoDigest {
            uploadState.todoDigest = todoDigest
        }
        if result.tokenUploadSucceeded || result.todoUploadSucceeded {
            saveUploadState(uploadState)
        }

        if let firstErr = result.errors.first {
            return SyncOutcome(mergeResult: nil, error: firstErr)
        }

        // 若关闭了待办同步，仅同步 Token 用量后直接返回
        if !config.syncTodos {
            return SyncOutcome(mergeResult: nil, error: nil)
        }

        // 读取并合并全设备待办
        let remoteTodos = loadRemoteTodoSnapshots(excluding: config.deviceId)
        let mergeResult = TodoSyncMerger.merge(
            localItems: localItems,
            localTombstones: localTombstones,
            remoteSnapshots: remoteTodos,
            localDeviceId: config.deviceId,
            localDeviceName: config.deviceName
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
                if runRclone(
                    executable: rcloneExecutable,
                    args: ["copyto", localTodoURL.path, "\(remoteBase)/todos/\(config.deviceId).json"]
                ) == nil {
                    uploadState.todoDigest = todoContentDigest(for: updatedSnapshot)
                    saveUploadState(uploadState)
                }
            }
        }

        return SyncOutcome(mergeResult: mergeResult, error: nil)
    }

    private nonisolated static func loadRemoteTodoSnapshots(excluding selfDeviceId: String) -> [DeviceTodoSnapshot] {
        let fm = FileManager.default
        let resolvedDir = SyncConfigStore.todosDirURL.resolvingSymlinksInPath()
        guard let urls = try? fm.contentsOfDirectory(
            at: resolvedDir,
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
