import AppKit
import CanopyToolWire
import Darwin
import Foundation
import Observation
import UniformTypeIdentifiers

/// 供控制面与隔离测试使用的强类型暂存架操作错误。
struct ShelfAssistantError: Error, LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// 暂存架上的一条。文件用书签重新打开，文本和链接直接留下。
struct ShelfItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case file(bookmark: Data, temporary: Bool)
        case text(String)
        case link(URL)
    }

    var id: String
    var name: String
    var kind: Kind
    /// 用来去重。文件是标准化路径，链接是地址，文本是正文。
    var identity: String

    var symbolName: String {
        switch kind {
        case .file:
            return "doc"
        case .text:
            return "text.alignleft"
        case .link:
            return "link"
        }
    }
}

/// 拖进暂存架的文件、文本和链接。写在应用支持目录里，重启还在。
@MainActor
@Observable
final class ShelfStore {
    static let shared = ShelfStore()
    static let MAX_ITEMS = 200
    static let MAX_TEMPORARY_IMAGE_BYTES = 32 * 1024 * 1024
    private static let MAX_ITEMS_FILE_BYTES = AssistantPayloadLimits.MAX_SHELF_ITEMS_FILE_BYTES
    private static let MAX_TEMPORARY_IMAGE_MB = MAX_TEMPORARY_IMAGE_BYTES / (1024 * 1024)
    private static let LOG_TAG = "ShelfStore"

    private(set) var items: [ShelfItem] = []
    /// 当 `items.json` 加载/隔离失败且拒绝覆写磁盘时，保存供界面展示的可读提示。
    private(set) var loadWarning: String?

    private let directory: URL
    private let temporaryDirectory: URL
    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var mutationGeneration = 0
    private var activeAddTasks: [UUID: Task<Void, Never>] = [:]
    private var loadFailed = false

    /// 仅供隔离测试或宿主构造指定目录实例，默认走 `shared`。
    init(directory: URL, temporaryDirectory: URL? = nil, forceLoadFailed: Bool = false) {
        self.directory = directory
        self.temporaryDirectory = temporaryDirectory ?? directory.appendingPathComponent("Temporary", isDirectory: true)
        self.fileURL = directory.appendingPathComponent("items.json")
        ensureDirectories()
        SafeFileStore.tightenPermissions(directory: directory, filesRecursive: true)
        if forceLoadFailed {
            items = []
            loadFailed = true
            loadWarning = "load failed"
        } else {
            let loaded = load()
            items = loaded.items
            loadFailed = loaded.loadFailed
            loadWarning = loaded.warning
            if loaded.shouldSave {
                save()
            }
            if !loaded.skipSweep {
                sweepOrphanTemporaryFiles()
            }
        }
    }

    private init() {
        directory = CanopySupportPaths.shelfDirectory()
        temporaryDirectory = CanopySupportPaths.shelfTemporaryDirectory()
        fileURL = directory.appendingPathComponent("items.json")
        ensureDirectories()
        SafeFileStore.tightenPermissions(directory: directory, filesRecursive: true)
        let loaded = load()
        items = loaded.items
        loadFailed = loaded.loadFailed
        loadWarning = loaded.warning
        if loaded.shouldSave {
            save()
        }
        // items.json 损坏或异常读取时跳过清扫，避免误删用户尚未恢复的临时文件。
        if !loaded.skipSweep {
            sweepOrphanTemporaryFiles()
        }
    }

    func add(files urls: [URL]) {
        add(urls.compactMap { item(forFile: $0, temporary: false) }, expectedGeneration: mutationGeneration)
    }

    func add(providers: [NSItemProvider]) {
        let generation = mutationGeneration
        let taskID = UUID()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.activeAddTasks.removeValue(forKey: taskID) }

            var incoming: [ShelfItem] = []
            var preRejectedCount = 0

            for provider in providers {
                if Task.isCancelled || generation != self.mutationGeneration {
                    self.cleanupTemporaryItems(incoming)
                    return
                }
                let result = await self.item(
                    from: provider,
                    expectedGeneration: generation,
                    canAcceptMoreImages: { [weak self] in
                        guard let self else { return false }
                        let liveIdentities = Set(self.items.map(\.identity)).union(incoming.map(\.identity))
                        return liveIdentities.count < Self.MAX_ITEMS
                    }
                )
                if Task.isCancelled || generation != self.mutationGeneration {
                    if case .item(let created) = result {
                        self.cleanupTemporaryItems([created])
                    }
                    self.cleanupTemporaryItems(incoming)
                    return
                }
                switch result {
                case .item(let item):
                    incoming.append(item)
                case .rejectedLimit:
                    preRejectedCount += 1
                case .none:
                    continue
                }
            }
            self.add(incoming, expectedGeneration: generation, preRejectedCount: preRejectedCount)
        }
        activeAddTasks[taskID] = task
    }

    func remove(_ item: ShelfItem) {
        let remaining = items.filter { $0.id != item.id }
        if case .failure(let error) = persistItems(remaining) {
            notifyWarning(error.localizedDescription)
            return
        }
        if case .file(let bookmark, true) = item.kind, let resolved = resolve(bookmark) {
            removeTemporaryFile(at: resolved.url)
        }
        items = remaining
    }

    @discardableResult
    func clearAll(alreadyPersisted: Bool = false) -> Int {
        guard !items.isEmpty else {
            mutationGeneration &+= 1
            let pendingTasks = activeAddTasks.values
            activeAddTasks.removeAll()
            for task in pendingTasks {
                task.cancel()
            }
            return 0
        }
        if !alreadyPersisted {
            if case .failure(let error) = persistItems([]) {
                notifyWarning(error.localizedDescription)
                return 0
            }
        }
        mutationGeneration &+= 1
        let pendingTasks = activeAddTasks.values
        activeAddTasks.removeAll()
        for task in pendingTasks {
            task.cancel()
        }
        let removedCount = items.count
        for item in items {
            if case .file(let bookmark, true) = item.kind, let resolved = resolve(bookmark) {
                removeTemporaryFile(at: resolved.url)
            }
        }
        items.removeAll()
        return removedCount
    }

    /// 供控制面调用的暂存架摘要列表（不暴露安全书签二进制，`loadFailed` 时显式报错）。
    func assistantList() -> Result<[ShelfItemSummary], ShelfAssistantError> {
        if loadFailed {
            return .failure(ShelfAssistantError(message: String(localized: "暂存架记录异常，无法读取列表", bundle: .module)))
        }
        return .success(assistantSummaries())
    }

    func assistantSummaries() -> [ShelfItemSummary] {
        items.map { item in
            let safeName = AssistantPayloadLimits.truncateUTF8(item.name, maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES).text
            switch item.kind {
            case .file(let bookmark, let temporary):
                let resolvedPath = resolve(bookmark)?.url.path
                return ShelfItemSummary(
                    id: item.id,
                    name: safeName,
                    type: "file",
                    temporary: temporary,
                    preview: safeName,
                    path: resolvedPath
                )
            case .link(let url):
                let text = url.absoluteString
                let preview = AssistantPayloadLimits.truncateUTF8(text, maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES).text
                return ShelfItemSummary(
                    id: item.id,
                    name: safeName,
                    type: "link",
                    temporary: false,
                    preview: preview,
                    url: text
                )
            case .text(let string):
                let compact = string.replacingOccurrences(of: "\n", with: " ")
                let preview = AssistantPayloadLimits.truncateUTF8(compact, maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES).text
                return ShelfItemSummary(
                    id: item.id,
                    name: safeName,
                    type: "text",
                    temporary: false,
                    preview: preview
                )
            }
        }
    }

    /// 供测试与控制面使用的受保护添加入口：按 UTF-8 字节与 JSON 总大小限流，持 FD 校验防 TOCTOU，先落盘再提交内存。
    func assistantAdd(files: [String], texts: [String], links: [String]) -> Result<ShelfMutationResult, ShelfAssistantError> {
        if loadFailed {
            return .failure(ShelfAssistantError(message: String(localized: "暂存架记录异常，拒绝写入磁盘", bundle: .module)))
        }
        let totalRequested = files.count + texts.count + links.count
        guard totalRequested > 0 else {
            return .failure(ShelfAssistantError(message: String(localized: "至少提供一项文件、文本或链接", bundle: .module)))
        }
        guard totalRequested <= AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS else {
            return .failure(ShelfAssistantError(message: String(localized: "单次最多添加 \(AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS) 项", bundle: .module)))
        }

        var seen = Set(items.map(\.identity))
        var merged = items
        var addedCount = 0
        var skippedCount = 0
        var rejectedReasons: [String] = []

        func appendCandidate(_ candidate: ShelfItem) {
            guard seen.insert(candidate.identity).inserted else {
                skippedCount += 1
                return
            }
            guard merged.count < Self.MAX_ITEMS else {
                rejectedReasons.append("limit reached (\(Self.MAX_ITEMS))")
                return
            }
            merged.append(candidate)
            addedCount += 1
        }

        for rawPath in files {
            // 不裁掉首尾空格，防止篡改合法文件名或匹配到错误文件。
            guard !rawPath.isEmpty,
                  rawPath.hasPrefix("/"),
                  !rawPath.contains("\0"),
                  rawPath.utf8.count <= AssistantPayloadLimits.MAX_SHELF_PATH_BYTES else {
                rejectedReasons.append("invalid file path")
                continue
            }
            guard let created = verifiedFileItem(at: rawPath) else {
                let safePath = AssistantPayloadLimits.truncateUTF8(
                    TerminalTextSanitizer.sanitizeTSVField(rawPath),
                    maxBytes: 256
                ).text
                rejectedReasons.append("not a regular file, symlink, or bookmark failed: \(safePath)")
                continue
            }
            appendCandidate(created)
        }

        for rawText in texts {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                rejectedReasons.append("empty text")
                continue
            }
            guard trimmed.utf8.count <= AssistantPayloadLimits.MAX_SHELF_TEXT_BYTES else {
                rejectedReasons.append("text exceeds \(AssistantPayloadLimits.MAX_SHELF_TEXT_BYTES) bytes")
                continue
            }
            let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
            let name = AssistantPayloadLimits.truncateUTF8(firstLine, maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES).text
            appendCandidate(ShelfItem(
                id: UUID().uuidString,
                name: name,
                kind: .text(trimmed),
                identity: "text://\(trimmed)"
            ))
        }

        for rawLink in links {
            let trimmed = rawLink.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                rejectedReasons.append("empty link")
                continue
            }
            guard trimmed.utf8.count <= AssistantPayloadLimits.MAX_SHELF_LINK_BYTES else {
                rejectedReasons.append("link exceeds \(AssistantPayloadLimits.MAX_SHELF_LINK_BYTES) bytes")
                continue
            }
            guard !Self.containsForbiddenURLScalar(trimmed) else {
                rejectedReasons.append("link contains forbidden control or whitespace characters")
                continue
            }
            guard let url = URL(string: trimmed) else {
                rejectedReasons.append("malformed link")
                continue
            }
            guard url.absoluteString.utf8.count <= AssistantPayloadLimits.MAX_SHELF_LINK_BYTES else {
                rejectedReasons.append("link exceeds \(AssistantPayloadLimits.MAX_SHELF_LINK_BYTES) bytes")
                continue
            }
            guard url.user == nil, url.password == nil else {
                rejectedReasons.append("link with embedded credentials is not allowed")
                continue
            }
            guard let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host,
                  !host.isEmpty else {
                let safeSnippet = AssistantPayloadLimits.truncateUTF8(
                    TerminalTextSanitizer.sanitizeTSVField(trimmed),
                    maxBytes: 128
                ).text
                rejectedReasons.append("invalid http/https link: \(safeSnippet)")
                continue
            }
            let safeName = AssistantPayloadLimits.truncateUTF8(host, maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES).text
            appendCandidate(ShelfItem(
                id: UUID().uuidString,
                name: safeName,
                kind: .link(url),
                identity: "link://\(url.absoluteString)"
            ))
        }

        if addedCount > 0 {
            if case .failure(let error) = persistItems(merged) {
                return .failure(ShelfAssistantError(message: error.localizedDescription))
            }
            items = merged
        }
        if addedCount == 0 && skippedCount == 0 && !rejectedReasons.isEmpty {
            return .failure(ShelfAssistantError(message: rejectedReasons.joined(separator: "; ")))
        }
        return .success(ShelfMutationResult(
            addedCount: addedCount,
            skippedCount: skippedCount,
            removedCount: 0,
            rejectedReasons: rejectedReasons,
            items: assistantSummaries()
        ))
    }

    func assistantRemove(id: String) -> Result<ShelfMutationResult, ShelfAssistantError> {
        if loadFailed {
            return .failure(ShelfAssistantError(message: String(localized: "暂存架记录异常，拒绝写入磁盘", bundle: .module)))
        }
        guard let target = items.first(where: { $0.id == id }) else {
            return .failure(ShelfAssistantError(message: String(localized: "未找到暂存架条目：\(id)", bundle: .module)))
        }
        let remaining = items.filter { $0.id != id }
        if case .failure(let error) = persistItems(remaining) {
            return .failure(ShelfAssistantError(message: error.localizedDescription))
        }
        if case .file(let bookmark, true) = target.kind, let resolved = resolve(bookmark) {
            removeTemporaryFile(at: resolved.url)
        }
        items = remaining
        return .success(ShelfMutationResult(
            addedCount: 0,
            skippedCount: 0,
            removedCount: 1,
            rejectedReasons: [],
            items: assistantSummaries()
        ))
    }

    func assistantClear() -> Result<ShelfMutationResult, ShelfAssistantError> {
        if loadFailed {
            return .failure(ShelfAssistantError(message: String(localized: "暂存架记录异常，拒绝写入磁盘", bundle: .module)))
        }
        if !items.isEmpty {
            if case .failure(let error) = persistItems([]) {
                return .failure(ShelfAssistantError(message: error.localizedDescription))
            }
        }
        let removed = clearAll(alreadyPersisted: true)
        return .success(ShelfMutationResult(
            addedCount: 0,
            skippedCount: 0,
            removedCount: removed,
            rejectedReasons: [],
            items: []
        ))
    }

    func url(for item: ShelfItem) -> URL? {
        switch item.kind {
        case .file(let bookmark, _):
            return resolve(bookmark)?.url
        case .link(let url):
            return url
        case .text:
            return nil
        }
    }

    /// 供拖拽等交互操作点获取目标 URL；仅在此类操作点遇到过期书签时原地续签。
    func resolveCopyURL(for item: ShelfItem) -> URL? {
        switch item.kind {
        case .file(let bookmark, let temporary):
            return resolveAndRefreshIfStale(itemID: item.id, bookmark: bookmark, temporary: temporary)
        case .link(let url):
            return url
        case .text:
            return nil
        }
    }

    func open(_ item: ShelfItem) {
        switch item.kind {
        case .file(let bookmark, let temporary):
            guard let url = resolveAndRefreshIfStale(itemID: item.id, bookmark: bookmark, temporary: temporary) else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            NSWorkspace.shared.open(url)
        case .link(let url):
            NSWorkspace.shared.open(url)
        case .text(let string):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(string, forType: .string)
        }
    }

    func reveal(_ item: ShelfItem) {
        guard case .file(let bookmark, let temporary) = item.kind,
              let url = resolveAndRefreshIfStale(itemID: item.id, bookmark: bookmark, temporary: temporary) else {
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyPath(_ item: ShelfItem) {
        guard case .file(let bookmark, let temporary) = item.kind,
              let url = resolveAndRefreshIfStale(itemID: item.id, bookmark: bookmark, temporary: temporary) else {
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    func icon(for item: ShelfItem) -> NSImage {
        if case .file(let bookmark, _) = item.kind, let resolved = resolve(bookmark) {
            return NSWorkspace.shared.icon(forFile: resolved.url.path)
        }
        let config = NSImage.SymbolConfiguration(pointSize: ShelfMetric.ICON_SIDE, weight: .regular)
        return NSImage(systemSymbolName: item.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
    }

    /// 分享时能交给系统的对象。安全作用域生命周期由 `ShelfShare` 成对管理，此处不提前持有。
    func shareObjects(for item: ShelfItem) -> [Any] {
        switch item.kind {
        case .file(let bookmark, let temporary):
            guard let url = resolveAndRefreshIfStale(itemID: item.id, bookmark: bookmark, temporary: temporary) else {
                return []
            }
            return [url]
        case .link(let url):
            return [url]
        case .text(let string):
            return [string]
        }
    }

    private enum ProviderResolution {
        case item(ShelfItem)
        case rejectedLimit
        case none
    }

    private func add(_ incoming: [ShelfItem], expectedGeneration: Int, preRejectedCount: Int = 0) {
        guard expectedGeneration == mutationGeneration else {
            cleanupTemporaryItems(incoming)
            return
        }
        var seen = Set(items.map(\.identity))
        var merged = items
        var acceptedTempItems: [ShelfItem] = []
        var rejectedCount = preRejectedCount
        for item in incoming {
            guard seen.insert(item.identity).inserted else {
                if case .file(let bookmark, true) = item.kind, let resolved = resolve(bookmark) {
                    removeTemporaryFile(at: resolved.url)
                }
                continue
            }
            if merged.count >= Self.MAX_ITEMS {
                rejectedCount += 1
                if case .file(let bookmark, true) = item.kind, let resolved = resolve(bookmark) {
                    removeTemporaryFile(at: resolved.url)
                }
                continue
            }
            merged.append(item)
            if case .file(_, true) = item.kind {
                acceptedTempItems.append(item)
            }
        }
        if merged.count != items.count {
            if case .failure(let error) = persistItems(merged) {
                cleanupTemporaryItems(acceptedTempItems)
                notifyWarning(error.localizedDescription)
                return
            }
            items = merged
        }
        if rejectedCount > 0 {
            let message = String(
                localized: "暂存架已满（最多 \(Self.MAX_ITEMS) 项），部分内容未加入",
                bundle: .module
            )
            SafeFileStore.logError("暂存架已达上限 \(Self.MAX_ITEMS)，拒绝 \(rejectedCount) 项新内容", tag: Self.LOG_TAG)
            notifyWarning(message)
        }
    }

    private func cleanupTemporaryItems(_ candidates: [ShelfItem]) {
        for item in candidates {
            if case .file(let bookmark, true) = item.kind, let resolved = resolve(bookmark) {
                removeTemporaryFile(at: resolved.url)
            }
        }
    }

    private func item(
        from provider: NSItemProvider,
        expectedGeneration: Int,
        canAcceptMoreImages: @MainActor () -> Bool
    ) async -> ProviderResolution {
        if Task.isCancelled || expectedGeneration != mutationGeneration {
            return .none
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let url = await loadURL(provider, type: .fileURL), url.isFileURL {
            guard !Task.isCancelled, expectedGeneration == mutationGeneration else { return .none }
            return item(forFile: url, temporary: false).map(ProviderResolution.item) ?? .none
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await loadURL(provider, type: .url) {
            guard !Task.isCancelled, expectedGeneration == mutationGeneration else { return .none }
            if url.isFileURL {
                return item(forFile: url, temporary: false).map(ProviderResolution.item) ?? .none
            }
            let safeLinkName = AssistantPayloadLimits.truncateUTF8(
                url.host ?? url.absoluteString,
                maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES
            ).text
            return .item(ShelfItem(
                id: UUID().uuidString,
                name: safeLinkName,
                kind: .link(url),
                identity: "link://\(url.absoluteString)"
            ))
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier),
           let text = await loadText(provider), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard !Task.isCancelled, expectedGeneration == mutationGeneration else { return .none }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
            let safeTextName = AssistantPayloadLimits.truncateUTF8(
                line,
                maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES
            ).text
            return .item(ShelfItem(id: UUID().uuidString, name: safeTextName, kind: .text(trimmed), identity: "text://\(trimmed)"))
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            // 写入临时图片前先基于实时条目集合拦截上限，避免无谓读取或落盘大文件。
            if !canAcceptMoreImages() {
                return .rejectedLimit
            }
            guard let data = await loadData(provider, type: .image) else { return .none }
            guard !Task.isCancelled, expectedGeneration == mutationGeneration else { return .none }
            if !canAcceptMoreImages() {
                return .rejectedLimit
            }
            return item(forTemporary: data, ext: "png", expectedGeneration: expectedGeneration)
                .map(ProviderResolution.item) ?? .none
        }
        return .none
    }

    /// 持 `O_NOFOLLOW` 文件描述符验证普通文件并核对书签解析后的 `(st_dev, st_ino)` 一致，消除 TOCTOU；同时规范化系统根软链防重复入架。
    private func verifiedFileItem(at path: String) -> ShelfItem? {
        guard SafeFileStore.isRegularFileNoFollow(at: path) else { return nil }
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }

        var openedStat = stat()
        guard fstat(fd, &openedStat) == 0,
              (openedStat.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }

        let url = URL(fileURLWithPath: path)
        guard let bookmark = makeBookmark(for: url),
              let resolved = resolve(bookmark) else {
            return nil
        }
        let scoped = resolved.url.startAccessingSecurityScopedResource()
        defer { if scoped { resolved.url.stopAccessingSecurityScopedResource() } }
        var resolvedStat = stat()
        guard lstat(resolved.url.path, &resolvedStat) == 0,
              (resolvedStat.st_mode & S_IFMT) == S_IFREG,
              resolvedStat.st_dev == openedStat.st_dev,
              resolvedStat.st_ino == openedStat.st_ino else {
            return nil
        }
        let canonicalPath = resolved.url.resolvingSymlinksInPath().standardizedFileURL.path
        let safeFileName = AssistantPayloadLimits.truncateUTF8(
            resolved.url.lastPathComponent,
            maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES
        ).text
        return ShelfItem(
            id: UUID().uuidString,
            name: safeFileName,
            kind: .file(bookmark: bookmark, temporary: false),
            identity: "file://\(canonicalPath)"
        )
    }

    private static func containsForbiddenURLScalar(_ text: String) -> Bool {
        let bidiFormatScalars: Set<UInt32> = [0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        return text.unicodeScalars.contains { scalar in
            scalar.value <= 0x20
                || scalar.value == 0x7F
                || (scalar.value >= 0x80 && scalar.value <= 0x9F)
                || scalar.value == 0x2028
                || scalar.value == 0x2029
                || bidiFormatScalars.contains(scalar.value)
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
    }

    private func item(forFile url: URL, temporary: Bool) -> ShelfItem? {
        guard let bookmark = makeBookmark(for: url) else {
            return nil
        }
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let safeFileName = AssistantPayloadLimits.truncateUTF8(
            url.lastPathComponent,
            maxBytes: AssistantPayloadLimits.MAX_SHELF_PREVIEW_BYTES
        ).text
        return ShelfItem(
            id: UUID().uuidString,
            name: safeFileName,
            kind: .file(bookmark: bookmark, temporary: temporary),
            identity: "file://\(path)"
        )
    }

    private func item(forTemporary data: Data, ext: String, expectedGeneration: Int) -> ShelfItem? {
        guard !Task.isCancelled, expectedGeneration == mutationGeneration else {
            return nil
        }
        if data.count > Self.MAX_TEMPORARY_IMAGE_BYTES {
            let message = String(
                localized: "图片超过 \(Self.MAX_TEMPORARY_IMAGE_MB) MB 上限，未加入暂存架",
                bundle: .module
            )
            SafeFileStore.logError(
                "临时图片超出上限（size=\(data.count), max=\(Self.MAX_TEMPORARY_IMAGE_BYTES)）",
                tag: Self.LOG_TAG
            )
            notifyWarning(message)
            return nil
        }
        let url = temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
        do {
            try SafeFileStore.ensureDirectory(temporaryDirectory, excludeFromBackup: true)
            try SafeFileStore.writeAtomic(data, to: url)
        } catch {
            SafeFileStore.logError("写入临时图片失败（\(url.path)）：\(error)", tag: Self.LOG_TAG)
            return nil
        }
        guard !Task.isCancelled, expectedGeneration == mutationGeneration else {
            removeTemporaryFile(at: url)
            return nil
        }
        guard let created = item(forFile: url, temporary: true) else {
            removeTemporaryFile(at: url)
            return nil
        }
        guard !Task.isCancelled, expectedGeneration == mutationGeneration else {
            removeTemporaryFile(at: url)
            return nil
        }
        return created
    }

    private func makeBookmark(for url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            return try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            SafeFileStore.logError("创建安全书签失败（\(url.path)）：\(error)", tag: Self.LOG_TAG)
            return nil
        }
    }

    private func resolve(_ bookmark: Data) -> (url: URL, isStale: Bool)? {
        var stale = false
        do {
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            return (url, stale)
        } catch {
            return nil
        }
    }

    private func resolveAndRefreshIfStale(itemID: String, bookmark: Data, temporary: Bool) -> URL? {
        guard let resolved = resolve(bookmark) else {
            SafeFileStore.logError("解析暂存架书签失败（itemID=\(itemID)）", tag: Self.LOG_TAG)
            return nil
        }
        if resolved.isStale {
            refreshBookmarkIfPossible(itemID: itemID, url: resolved.url, temporary: temporary)
        }
        return resolved.url
    }

    private func refreshBookmarkIfPossible(itemID: String, url: URL, temporary: Bool) {
        guard let freshBookmark = makeBookmark(for: url),
              let index = items.firstIndex(where: { $0.id == itemID }) else {
            return
        }
        let nextIdentity = "file://\(url.resolvingSymlinksInPath().standardizedFileURL.path)"
        var updated = items
        let hasIdentityConflict = updated.enumerated().contains { offset, existing in
            offset != index && existing.identity == nextIdentity
        }
        updated[index].kind = .file(bookmark: freshBookmark, temporary: temporary)
        if hasIdentityConflict {
            SafeFileStore.logError(
                "续签书签时发现 identity 冲突，仅更新书签（itemID=\(itemID), identity=\(nextIdentity)）",
                tag: Self.LOG_TAG
            )
        } else {
            updated[index].identity = nextIdentity
        }
        if case .success = persistItems(updated) {
            items = updated
        }
    }

    private func load() -> (items: [ShelfItem], skipSweep: Bool, loadFailed: Bool, warning: String?, shouldSave: Bool) {
        let data: Data
        switch SafeFileStore.readRegularFile(at: fileURL.path, maxBytes: Self.MAX_ITEMS_FILE_BYTES) {
        case .success(let loadedData):
            data = loadedData
        case .failure(.notFound):
            return ([], false, false, nil, false)
        case .failure(.symlinkOrNotRegular):
            let backup = SafeFileStore.quarantineCorruptFile(at: fileURL)
            SafeFileStore.logError("items.json 不是普通文件，备份=\(backup?.path ?? "无")", tag: Self.LOG_TAG)
            let warning = String(localized: "暂存架记录异常（非普通文件），本轮改动不会写入磁盘", bundle: .module)
            return ([], true, true, warning, false)
        case .failure(.tooLarge(let actualBytes, let maxBytes)):
            SafeFileStore.logError(
                "items.json 超出上限（actual=\(actualBytes), max=\(maxBytes)），跳过覆写与清扫",
                tag: Self.LOG_TAG
            )
            let warning = String(localized: "暂存架记录超过大小上限，本轮改动不会写入磁盘", bundle: .module)
            return ([], true, true, warning, false)
        case .failure(.ioFailed(let code, let message)):
            SafeFileStore.logError(
                "读取 items.json 失败（errno=\(code): \(message)），跳过覆写与清扫",
                tag: Self.LOG_TAG
            )
            let warning = String(localized: "暂存架记录读取失败，本轮改动不会写入磁盘", bundle: .module)
            return ([], true, true, warning, false)
        }

        let stored: [StoredShelfItem]
        do {
            stored = try decoder.decode([StoredShelfItem].self, from: data)
        } catch {
            let backup = SafeFileStore.quarantineCorruptFile(at: fileURL)
            SafeFileStore.logError("解析 items.json 失败（\(error)），备份=\(backup?.path ?? "无")", tag: Self.LOG_TAG)
            let warning = backup == nil
                ? String(localized: "暂存架记录损坏且备份失败，本轮改动不会写入磁盘", bundle: .module)
                : nil
            return ([], true, backup == nil, warning, false)
        }

        var loadedItems: [ShelfItem] = []
        var occupiedIdentities = Set(stored.map(\.identity))
        var shouldSave = false
        for entry in stored {
            var item = entry.item
            if case .file(let bookmark, let temporary) = item.kind {
                guard let resolved = resolve(bookmark) else {
                    // 外置盘或网络卷暂离线时保留原条目，仅在用户手动移除/清空时删除。
                    SafeFileStore.logError("暂存架书签暂不可解析，保留原条目（itemID=\(item.id), name=\(item.name)）", tag: Self.LOG_TAG)
                    loadedItems.append(item)
                    continue
                }
                if resolved.isStale, let freshBookmark = makeBookmark(for: resolved.url) {
                    let oldIdentity = item.identity
                    let nextIdentity = "file://\(resolved.url.resolvingSymlinksInPath().standardizedFileURL.path)"
                    item.kind = .file(bookmark: freshBookmark, temporary: temporary)
                    if nextIdentity == oldIdentity || !occupiedIdentities.contains(nextIdentity) {
                        occupiedIdentities.remove(oldIdentity)
                        occupiedIdentities.insert(nextIdentity)
                        item.identity = nextIdentity
                    } else {
                        SafeFileStore.logError(
                            "启动续签书签时发现 identity 冲突，仅更新书签（itemID=\(item.id), identity=\(nextIdentity)）",
                            tag: Self.LOG_TAG
                        )
                    }
                    shouldSave = true
                }
            }
            loadedItems.append(item)
        }
        return (loadedItems, false, false, nil, shouldSave)
    }

    @discardableResult
    private func persistItems(_ candidate: [ShelfItem]) -> Result<Void, Error> {
        guard !loadFailed else {
            SafeFileStore.logError("items.json 读取曾发生异常，拒绝覆写以保护原数据", tag: Self.LOG_TAG)
            return .failure(ShelfAssistantError(message: String(localized: "暂存架记录异常，拒绝写入磁盘", bundle: .module)))
        }
        let stored = candidate.map(StoredShelfItem.init)
        do {
            let data = try encoder.encode(stored)
            guard data.count <= Self.MAX_ITEMS_FILE_BYTES else {
                let message = String(localized: "暂存架总大小超过 \(Self.MAX_ITEMS_FILE_BYTES / (1024 * 1024)) MB 上限，未写入", bundle: .module)
                SafeFileStore.logError("items.json 待写入体积超限（\(data.count) > \(Self.MAX_ITEMS_FILE_BYTES)）", tag: Self.LOG_TAG)
                return .failure(ShelfAssistantError(message: message))
            }
            try SafeFileStore.ensureDirectory(directory)
            try SafeFileStore.writeAtomic(data, to: fileURL)
            return .success(())
        } catch {
            SafeFileStore.logError("保存 items.json 失败（\(fileURL.path)）：\(error)", tag: Self.LOG_TAG)
            return .failure(error)
        }
    }

    private func save() {
        _ = persistItems(items)
    }

    private func ensureDirectories() {
        do {
            try SafeFileStore.ensureDirectory(directory)
            try SafeFileStore.ensureDirectory(temporaryDirectory, excludeFromBackup: true)
        } catch {
            SafeFileStore.logError("初始化暂存架目录失败：\(error)", tag: Self.LOG_TAG)
        }
    }

    private func removeTemporaryFile(at url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            SafeFileStore.logError("删除临时文件失败（\(url.path)）：\(error)", tag: Self.LOG_TAG)
        }
    }

    private func sweepOrphanTemporaryFiles() {
        var dirStat = stat()
        guard lstat(temporaryDirectory.path, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR else {
            return
        }

        var referencedNames = Set<String>()
        var referencedPaths = Set<String>()
        for item in items {
            guard case .file(let bookmark, true) = item.kind else { continue }
            guard let resolved = resolve(bookmark) else {
                // 存在暂不可解析的临时条目时保守跳过清扫，避免误删仍被保留的临时文件。
                SafeFileStore.logError("存在暂不可解析的临时条目，跳过本轮 Temporary 清扫（itemID=\(item.id)）", tag: Self.LOG_TAG)
                return
            }
            let standardized = resolved.url.standardizedFileURL
            referencedNames.insert(standardized.lastPathComponent)
            referencedPaths.insert(standardized.path)
            referencedPaths.insert(standardized.resolvingSymlinksInPath().path)
        }

        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: temporaryDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsSubdirectoryDescendants]
            )
        } catch {
            SafeFileStore.logError("枚举临时目录失败（\(temporaryDirectory.path)）：\(error)", tag: Self.LOG_TAG)
            return
        }

        for candidate in entries {
            var info = stat()
            guard lstat(candidate.path, &info) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG else {
                continue
            }
            let standardized = candidate.standardizedFileURL
            let name = standardized.lastPathComponent
            let resolvedPath = standardized.resolvingSymlinksInPath().path
            if referencedNames.contains(name)
                || referencedPaths.contains(standardized.path)
                || referencedPaths.contains(resolvedPath) {
                continue
            }
            removeTemporaryFile(at: candidate)
        }
    }

    private func notifyWarning(_ message: String) {
        MessageCenter.shared.presentPrompt(
            title: String(localized: "暂存架", bundle: .module),
            body: message,
            systemImage: "tray.and.arrow.down",
            isFailure: true,
            items: []
        )
    }

    private func loadURL(_ provider: NSItemProvider, type: UTType) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                let url: URL?
                if let value = item as? URL {
                    url = value
                } else if let value = item as? NSURL {
                    url = value as URL
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }
                continuation.resume(returning: url)
            }
        }
    }

    private func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { item, _ in
                if let text = item as? String {
                    continuation.resume(returning: text)
                } else if let data = item as? Data {
                    continuation.resume(returning: String(data: data, encoding: .utf8))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadData(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

/// 磁盘上的一条。书签用 Base64，避免手写 Data 的 JSON 形态。
private struct StoredShelfItem: Codable {
    var id: String
    var name: String
    var identity: String
    var type: String
    var temporary: Bool
    var payload: String

    init(_ item: ShelfItem) {
        id = item.id
        name = item.name
        identity = item.identity
        temporary = false
        switch item.kind {
        case .file(let bookmark, let isTemporary):
            type = "file"
            temporary = isTemporary
            payload = bookmark.base64EncodedString()
        case .text(let string):
            type = "text"
            payload = string
        case .link(let url):
            type = "link"
            payload = url.absoluteString
        }
    }

    var item: ShelfItem {
        let kind: ShelfItem.Kind
        switch type {
        case "file":
            kind = .file(bookmark: Data(base64Encoded: payload) ?? Data(), temporary: temporary)
        case "link":
            kind = .link(URL(string: payload) ?? URL(fileURLWithPath: "/"))
        default:
            kind = .text(payload)
        }
        return ShelfItem(id: id, name: name, kind: kind, identity: identity)
    }
}

enum ShelfMetric {
    /// 分享区宽度。高度跟整页走，紧凑克制不抢视觉重心。
    static let WELL_WIDTH: CGFloat = 76
    static let ITEM_WIDTH: CGFloat = 70
    static let ICON_SIDE: CGFloat = 34
    static let DASH: [CGFloat] = [4, 4]
}
