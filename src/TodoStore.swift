import AppKit
import Foundation
import SwiftUI

@MainActor
final class TodoStore: ObservableObject {
    static let dataDirURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/todo", isDirectory: true)
    static let dataFileURL = dataDirURL.appendingPathComponent("todos.json")
    static let tombstonesFileURL = dataDirURL.appendingPathComponent("todo_tombstones.json")
    static let antigravityBundleID = "com.google.antigravity"
    static let modeDefaultsKey = "AgyTodoWindowMode"
    static let desktopIdleOpacityKey = "AgyTodoDesktopIdleOpacity"
    static let activeOpacityKey = "AgyTodoActiveOpacity"
    static let fontScaleKey = "AgyDockFontScale"
    static let fontChoiceKey = "AgyDockFontChoice"
    static let showRemoteTodosKey = "AgyDockShowRemoteTodos"

    static let installedFontFamilies: [String] = {
        NSFontManager.shared.availableFontFamilies.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }()

    static let preferredFontFamilies: [String] = {
        let candidates = [
            "PingFang SC",
            "Hiragino Sans GB",
            "Songti SC",
            "Kaiti SC",
            "Heiti SC",
            "SF Pro Text",
            "SF Mono",
            "Menlo",
            "Monaco",
            "Helvetica Neue",
            "Avenir Next",
            "Georgia",
        ]
        let installed = Set(installedFontFamilies)
        return candidates.filter { installed.contains($0) }
    }()

    @Published var items: [TodoItem] = [] {
        didSet {
            rebuildDerivedCache()
        }
    }
    @Published var selectedProject: String? = nil
    @Published var showCompleted: Bool = false {
        didSet {
            rebuildDerivedCache()
        }
    }
    @Published var bannerMessage: String? = nil
    @Published var windowMode: WindowMode {
        didSet {
            UserDefaults.standard.set(windowMode.rawValue, forKey: Self.modeDefaultsKey)
            onWindowModeChanged?(windowMode)
        }
    }
    @Published var desktopIdleOpacity: Double {
        didSet {
            let clamped = min(1.0, max(0.20, desktopIdleOpacity))
            if clamped != desktopIdleOpacity {
                desktopIdleOpacity = clamped
                return
            }
            onOpacityChanged?()
        }
    }
    @Published var activeOpacity: Double {
        didSet {
            let clamped = min(1.0, max(0.40, activeOpacity))
            if clamped != activeOpacity {
                activeOpacity = clamped
                return
            }
            onOpacityChanged?()
        }
    }
    var previewOpacity: Double? = nil {
        didSet {
            onOpacityChanged?()
        }
    }
    @Published var fontScale: Double {
        didSet {
            let clamped = min(1.25, max(0.85, (fontScale * 20).rounded() / 20))
            if abs(clamped - fontScale) > 0.0001 {
                fontScale = clamped
            }
        }
    }
    @Published var fontChoice: String
    @Published var currentDeviceId: String = "" {
        didSet {
            if oldValue != currentDeviceId {
                rebuildDerivedCache()
                onCountChanged?(openCount)
            }
        }
    }
    @Published var showRemoteTodos: Bool {
        didSet {
            UserDefaults.standard.set(showRemoteTodos, forKey: Self.showRemoteTodosKey)
            rebuildDerivedCache()
            onCountChanged?(openCount)
        }
    }
    @Published var activeSection: DockSection = .todo
    @Published var isVisuallyActive: Bool = false

    private(set) var projects: [String] = []
    private(set) var openCount: Int = 0
    private(set) var remoteItemCount: Int = 0
    private(set) var remoteOpenCount: Int = 0
    var hasRemoteTodos: Bool { remoteItemCount > 0 }
    private var openCountByProject: [String: Int] = [:]
    private var visibleItemsByProject: [String: [TodoItem]] = [:]

    var onCountChanged: ((Int) -> Void)?
    var onWindowModeChanged: ((WindowMode) -> Void)?
    var onOpacityChanged: (() -> Void)?
    var onLocalTodoMutated: (() -> Void)?

    private(set) var tombstones: [String: String] = [:]
    private var lastKnownData: Data?
    private var lastFileSignature: (mtime: TimeInterval, size: UInt64)?
    private var dirSource: DispatchSourceFileSystemObject?

    init() {
        if let raw = UserDefaults.standard.string(forKey: Self.modeDefaultsKey),
           let saved = WindowMode(rawValue: raw) {
            windowMode = saved
        } else {
            windowMode = .desktop
        }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.desktopIdleOpacityKey) != nil {
            desktopIdleOpacity = min(1.0, max(0.20, defaults.double(forKey: Self.desktopIdleOpacityKey)))
        } else {
            desktopIdleOpacity = 0.58
        }
        if defaults.object(forKey: Self.activeOpacityKey) != nil {
            activeOpacity = min(1.0, max(0.40, defaults.double(forKey: Self.activeOpacityKey)))
        } else {
            activeOpacity = 1.0
        }
        if defaults.object(forKey: Self.fontScaleKey) != nil {
            fontScale = min(1.25, max(0.85, defaults.double(forKey: Self.fontScaleKey)))
        } else {
            fontScale = 1.0
        }
        if let savedChoice = defaults.string(forKey: Self.fontChoiceKey), !savedChoice.isEmpty {
            if let family = DockTypography.customFamilyName(from: savedChoice),
               !Self.installedFontFamilies.contains(family) {
                fontChoice = DockFontPreset.system.rawValue
            } else if DockTypography.customFamilyName(from: savedChoice) != nil || DockFontPreset(rawValue: savedChoice) != nil {
                fontChoice = savedChoice
            } else {
                fontChoice = DockFontPreset.system.rawValue
            }
        } else {
            fontChoice = DockFontPreset.system.rawValue
        }
        if defaults.object(forKey: Self.showRemoteTodosKey) != nil {
            showRemoteTodos = defaults.bool(forKey: Self.showRemoteTodosKey)
        } else {
            showRemoteTodos = true
        }
        currentDeviceId = SyncConfigStore.loadOrCreate().deviceId
        ensureStorageDirectory()
        reloadFromDisk()
        startDirectoryWatcher()
    }

    func commitOpacitySettings() {
        let defaults = UserDefaults.standard
        defaults.set(desktopIdleOpacity, forKey: Self.desktopIdleOpacityKey)
        defaults.set(activeOpacity, forKey: Self.activeOpacityKey)
    }

    func commitAppearanceSettings() {
        commitOpacitySettings()
        let defaults = UserDefaults.standard
        defaults.set(fontScale, forKey: Self.fontScaleKey)
        defaults.set(fontChoice, forKey: Self.fontChoiceKey)
    }

    func resetOpacityDefaults() {
        previewOpacity = nil
        desktopIdleOpacity = 0.58
        activeOpacity = 1.0
        commitOpacitySettings()
    }

    func resetAppearanceDefaults() {
        previewOpacity = nil
        desktopIdleOpacity = 0.58
        activeOpacity = 1.0
        fontScale = 1.0
        fontChoice = DockFontPreset.system.rawValue
        commitAppearanceSettings()
    }

    deinit {
        dirSource?.cancel()
        dirSource = nil
    }

    func openCount(for project: String) -> Int {
        openCountByProject[project] ?? 0
    }

    func visibleItems(for project: String) -> [TodoItem] {
        visibleItemsByProject[project] ?? []
    }

    func isLocalItem(_ item: TodoItem) -> Bool {
        let devId = item.sourceDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        if devId.isEmpty || currentDeviceId.isEmpty {
            return true
        }
        return devId == currentDeviceId
    }

    private func rebuildDerivedCache() {
        var totalRemote = 0
        var openRemote = 0
        for item in items where !isLocalItem(item) {
            totalRemote += 1
            if !item.completed {
                openRemote += 1
            }
        }
        remoteItemCount = totalRemote
        remoteOpenCount = openRemote

        let displayPool = showRemoteTodos ? items : items.filter { isLocalItem($0) }

        var seenProjects = Set<String>()
        var orderedProjects: [String] = []
        var totalOpen = 0
        var counts: [String: Int] = [:]
        var groupedVisible: [String: [TodoItem]] = [:]

        for item in displayPool {
            if seenProjects.insert(item.project).inserted {
                orderedProjects.append(item.project)
            }
            if !item.completed {
                totalOpen += 1
                counts[item.project, default: 0] += 1
            }
            if showCompleted || !item.completed {
                groupedVisible[item.project, default: []].append(item)
            }
        }

        for proj in groupedVisible.keys {
            groupedVisible[proj]?.sort { a, b in
                if a.completed != b.completed {
                    return !a.completed
                }
                if a.priority.sortOrder != b.priority.sortOrder {
                    return a.priority.sortOrder < b.priority.sortOrder
                }
                return a.id < b.id
            }
        }

        projects = orderedProjects
        openCount = totalOpen
        openCountByProject = counts
        visibleItemsByProject = groupedVisible

        if let selected = selectedProject, !seenProjects.contains(selected) {
            selectedProject = nil
        }
    }

    private func ensureStorageDirectory() {
        try? FileManager.default.createDirectory(at: Self.dataDirURL, withIntermediateDirectories: true)
    }

    private func startDirectoryWatcher() {
        let fd = open(Self.dataDirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.reloadFromDisk()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        dirSource = source
        source.resume()
    }

    func reloadFromDisk() {
        reloadTombstonesFromDisk()
        let path = Self.dataFileURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            if !items.isEmpty || lastKnownData != nil || lastFileSignature != nil {
                lastKnownData = nil
                lastFileSignature = nil
                items = []
                onCountChanged?(0)
            }
            return
        }

        let resolvedDataPath = Self.dataFileURL.resolvingSymlinksInPath().path
        let currentSig: (mtime: TimeInterval, size: UInt64)?
        if let attrs = try? FileManager.default.attributesOfItem(atPath: resolvedDataPath) {
            let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            currentSig = (mtime, size)
            if let prev = lastFileSignature, prev.size == size, abs(prev.mtime - mtime) < 0.001 {
                return
            }
        } else {
            currentSig = nil
        }

        guard let data = try? Data(contentsOf: Self.dataFileURL) else {
            return
        }
        if data == lastKnownData {
            lastFileSignature = currentSig
            return
        }
        let decoder = JSONDecoder()
        guard let decoded = try? decoder.decode(TodoFile.self, from: data) else {
            return
        }
        lastKnownData = data
        lastFileSignature = currentSig
        items = decoded.items
        if let selected = selectedProject, !projects.contains(selected) {
            selectedProject = nil
        }
        onCountChanged?(openCount)
    }

    private func persist() {
        ensureStorageDirectory()
        let file = TodoFile(version: 1, items: items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let encoded = try? encoder.encode(file) else { return }
        lastKnownData = encoded
        let tmpURL = Self.dataDirURL.appendingPathComponent(".todos.app.\(ProcessInfo.processInfo.processIdentifier).tmp")
        do {
            try encoded.write(to: tmpURL, options: .atomic)
            _ = try FileManager.default.replaceItemAt(Self.dataFileURL, withItemAt: tmpURL)
        } catch {
            try? encoded.write(to: Self.dataFileURL, options: .atomic)
            try? FileManager.default.removeItem(at: tmpURL)
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: Self.dataFileURL.resolvingSymlinksInPath().path) {
            let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            lastFileSignature = (mtime, size)
        }
        onCountChanged?(openCount)
    }

    private func reloadTombstonesFromDisk() {
        guard let data = try? Data(contentsOf: Self.tombstonesFileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return
        }
        tombstones = decoded
    }

    private func persistTombstones() {
        ensureStorageDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let encoded = try? encoder.encode(tombstones) else { return }
        let tmpURL = Self.dataDirURL.appendingPathComponent(".todo_tombstones.\(ProcessInfo.processInfo.processIdentifier).tmp")
        do {
            try encoded.write(to: tmpURL, options: .atomic)
            _ = try FileManager.default.replaceItemAt(Self.tombstonesFileURL, withItemAt: tmpURL)
        } catch {
            try? encoded.write(to: Self.tombstonesFileURL, options: .atomic)
            try? FileManager.default.removeItem(at: tmpURL)
        }
    }

    func applySyncedState(items newItems: [TodoItem], tombstones newTombstones: [String: String]) {
        tombstones = newTombstones
        persistTombstones()
        items = newItems
        persist()
    }

    private func nowString() -> String {
        Date().ISO8601Format()
    }

    private func nextItemID() -> String {
        let syncCfg = SyncConfigStore.loadOrCreate()
        if syncCfg.enabled && syncCfg.syncTodos && !syncCfg.deviceId.isEmpty {
            let tag = SyncConfigStore.shortDeviceTag(for: syncCfg.deviceId)
            let prefix = "todo-\(tag)-"
            var maxNum = 0
            for item in items where item.id.hasPrefix(prefix) {
                if let n = Int(item.id.dropFirst(prefix.count)) {
                    maxNum = max(maxNum, n)
                }
            }
            var candidateNum = maxNum + 1
            let existing = Set(items.map(\.id))
            while existing.contains(String(format: "%@%03d", prefix, candidateNum)) ||
                  tombstones[String(format: "%@%03d", prefix, candidateNum)] != nil {
                candidateNum += 1
            }
            return String(format: "%@%03d", prefix, candidateNum)
        }

        var maxNum = 0
        for item in items where item.id.hasPrefix("todo-") {
            if let n = Int(item.id.dropFirst(5)) {
                maxNum = max(maxNum, n)
            }
        }
        return String(format: "todo-%03d", maxNum + 1)
    }

    func toggleCompleted(id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].completed.toggle()
        items[idx].updatedAt = nowString()
        persist()
        onLocalTodoMutated?()
    }

    func toggleChecklistItem(todoID: String, checkID: String) {
        guard let todoIdx = items.firstIndex(where: { $0.id == todoID }),
              let checkIdx = items[todoIdx].checklist.firstIndex(where: { $0.id == checkID }) else {
            return
        }
        items[todoIdx].checklist[checkIdx].done.toggle()
        items[todoIdx].updatedAt = nowString()
        persist()
        onLocalTodoMutated?()
    }

    func addItem(
        project: String,
        title: String,
        priority: TodoPriority,
        summary: String,
        checklistTexts: [String],
        notes: String,
        conversationTitle: String,
        conversationId: String
    ) {
        let trimmedProject = project.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedProject.isEmpty, !trimmedTitle.isEmpty else { return }

        let now = nowString()
        let checks = checklistTexts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .enumerated()
            .map { ChecklistItem(id: "c\($0.offset + 1)", text: $0.element, done: false) }

        let syncCfg = SyncConfigStore.loadOrCreate()
        let newItem = TodoItem(
            id: nextItemID(),
            project: trimmedProject,
            title: trimmedTitle,
            priority: priority,
            completed: false,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
            checklist: checks,
            notes: notes,
            conversationId: conversationId.trimmingCharacters(in: .whitespacesAndNewlines),
            conversationTitle: conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            externalLinks: [],
            tags: [],
            sourceDeviceId: syncCfg.deviceId,
            sourceDeviceName: syncCfg.deviceName,
            createdAt: now,
            updatedAt: now
        )
        items.append(newItem)
        persist()
        onLocalTodoMutated?()
    }

    func updateItem(
        id: String,
        project: String,
        title: String,
        priority: TodoPriority,
        summary: String,
        checklistTexts: [String],
        notes: String,
        conversationTitle: String,
        conversationId: String
    ) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let trimmedProject = project.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedProject.isEmpty, !trimmedTitle.isEmpty else { return }

        let existingDoneByText = Dictionary(
            items[idx].checklist.map { ($0.text, $0.done) },
            uniquingKeysWith: { first, _ in first }
        )
        let checks = checklistTexts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .enumerated()
            .map { ChecklistItem(id: "c\($0.offset + 1)", text: $0.element, done: existingDoneByText[$0.element] ?? false) }

        items[idx].project = trimmedProject
        items[idx].title = trimmedTitle
        items[idx].priority = priority
        items[idx].summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        items[idx].checklist = checks
        items[idx].notes = notes
        items[idx].conversationTitle = conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        items[idx].conversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        items[idx].updatedAt = nowString()
        persist()
        onLocalTodoMutated?()
    }

    func deleteItem(id: String) {
        tombstones[id] = nowString()
        persistTombstones()
        items.removeAll { $0.id == id }
        persist()
        onLocalTodoMutated?()
    }

    func jumpToConversation(item: TodoItem, resolvedDeviceName: String? = nil) {
        let isLocal = isLocalItem(item)
        let devName = (resolvedDeviceName?.isEmpty == false) ? (resolvedDeviceName ?? "") : item.sourceDeviceName
        jumpToConversation(
            conversationId: item.conversationId,
            conversationTitle: item.conversationTitle,
            sourceDeviceName: devName,
            isLocal: isLocal
        )
    }

    func jumpToConversation(
        conversationId: String,
        conversationTitle: String,
        sourceDeviceName: String = "",
        isLocal: Bool = true
    ) {
        let copyText = conversationTitle.isEmpty ? conversationId : conversationTitle
        guard !copyText.isEmpty else {
            bannerMessage = "未关联来源对话"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyText, forType: .string)

        if !isLocal {
            let dev = sourceDeviceName.isEmpty ? "其他设备" : sourceDeviceName
            bannerMessage = "已复制「\(copyText)」（该对话记录于 \(dev)）"
            return
        }

        bannerMessage = "已复制「\(copyText)」· 请在 Antigravity 按 ⌘K 粘贴回车定位"

        activateAntigravity()
    }

    func copyTextToClipboard(_ text: String, banner: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        bannerMessage = banner
    }

    private func activateAntigravity() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.antigravityBundleID)
        let targetApp = running.first { $0.activationPolicy == .regular } ?? running.first
        let targetURL = targetApp?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.antigravityBundleID)

        if let app = targetApp {
            NSApp.yieldActivation(to: app)
            if app.isHidden {
                app.unhide()
            }
        }

        if let appURL = targetURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { [weak self] _, error in
                guard error != nil else { return }
                Task { @MainActor [weak self] in
                    let fallbackRunning = NSRunningApplication.runningApplications(withBundleIdentifier: Self.antigravityBundleID)
                    let fallbackApp = fallbackRunning.first { $0.activationPolicy == .regular } ?? fallbackRunning.first
                    if let app = fallbackApp, app.activate(options: [.activateAllWindows]) {
                        return
                    }
                    self?.bannerMessage = "已复制标题，但未能自动切到 Antigravity，请手动切换后按 ⌘K 粘贴"
                }
            }
            return
        }

        if let app = targetApp {
            if !app.activate(options: [.activateAllWindows]) {
                bannerMessage = "已复制标题，但未能自动切到 Antigravity，请手动切换后按 ⌘K 粘贴"
            }
        } else {
            bannerMessage = "已复制标题，但未找到已安装的 Antigravity 应用"
        }
    }

    func copyConversationID(item: TodoItem) {
        guard !item.conversationId.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.conversationId, forType: .string)
        bannerMessage = "已复制 Conversation ID：\(item.conversationId)"
    }
}
