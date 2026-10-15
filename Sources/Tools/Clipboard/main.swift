import AppKit
import CanopyToolWire
import CryptoKit
import Foundation

/// 剪贴板历史。一条复制一条记录，写在应用支持目录里，重启还在。
/// 文件只记路径。图片和文件图标写在自己的目录里。
/// 写回剪贴板后记下当时的 changeCount，同一次变更不再记成新的一条。
enum ClipboardToolMain {
    static let pluginID = "com.canopydeck.plugin.clipboard"
    static let statusID = "com.canopydeck.plugin.clipboard.status"
    static let panelID = "com.canopydeck.plugin.clipboard.panel"
    static let openCommandID = "com.canopydeck.plugin.clipboard.history"
    static let restoreCommandID = "com.canopydeck.plugin.clipboard.restore"
    static let pinCommandID = "com.canopydeck.plugin.clipboard.pin"
    static let deleteCommandID = "com.canopydeck.plugin.clipboard.delete"
    static let clearCommandID = "com.canopydeck.plugin.clipboard.clear"
    static let historyLimitPreferenceID = "historyLimit"

    static let categoryText = "文本"
    static let categoryImage = "图片"
    static let categoryFiles = "文件"

    /// 没有变化时的轮询间隔。只比较变更计数，不读内容。
    static let POLL_INTERVAL: TimeInterval = 0.6
    /// 未固定记录的默认保留条数。固定的不占这个名额。
    static let HISTORY_LIMIT = 100
    static let HISTORY_LIMIT_MIN = 20.0
    static let HISTORY_LIMIT_MAX = 200.0
    static let HISTORY_LIMIT_STEP = 10.0
    /// 固定条数上限。满了就不再固定，已固定的留着。
    static let PIN_LIMIT = 30
    /// 单条正文的字符上限。按最大保留条数留出发送余量，避免整表超过 `ToolFraming.maxFrameBytes`。超出的部分不保存，拷回时写出的就是这段。
    static let TEXT_STORE_LIMIT = 6_000
    /// 紧凑短指标的字数上限。
    static let INDICATOR_CHARACTER_LIMIT = 18
    /// 文件图标画布边长。
    static let ICON_PIXEL_SIZE: CGFloat = 64
    /// 一次复制最多记下的文件个数。再多的不进这一条。
    static let MAX_FILE_COUNT = 200
    static let emptyIndicator = "空"
    static let unreadableHistoryFileName = "history.json.unreadable"

    static let directoryName = "Clipboard"
    static let imagesDirectoryName = "Images"
    static let historyFileName = "history.json"

    static func main() {
        let peer = ToolPeer.stdio()
        let store = ClipboardStore()
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: "剪贴板",
            commands: [
                ToolCommandSpec(
                    id: openCommandID,
                    title: "剪贴板历史",
                    systemImage: "doc.on.clipboard",
                    showsPage: true
                ),
                ToolCommandSpec(
                    id: clearCommandID,
                    title: "清除未固定",
                    systemImage: "trash"
                ),
                ToolCommandSpec(
                    id: restoreCommandID,
                    title: "拷回",
                    systemImage: "doc.on.clipboard",
                    listed: false
                ),
                ToolCommandSpec(
                    id: pinCommandID,
                    title: "固定",
                    systemImage: "pin",
                    listed: false
                ),
                ToolCommandSpec(
                    id: deleteCommandID,
                    title: "删除",
                    systemImage: "trash",
                    listed: false
                )
            ],
            panels: [
                ToolPanelSpec(
                    id: panelID,
                    title: "剪贴板",
                    systemImage: "doc.on.clipboard",
                    itemCommandID: restoreCommandID,
                    searchable: true,
                    categories: [categoryText, categoryImage, categoryFiles],
                    pinCommandID: pinCommandID,
                    deleteCommandID: deleteCommandID
                )
            ],
            preferences: [
                .stepper(
                    id: historyLimitPreferenceID,
                    label: "未固定保留条数",
                    min: HISTORY_LIMIT_MIN,
                    max: HISTORY_LIMIT_MAX,
                    step: HISTORY_LIMIT_STEP,
                    defaultValue: Double(HISTORY_LIMIT)
                )
            ]
        )))
        store.load(peer: peer)
        store.publish(peer)
        let seenAtStart = store.captureCurrent(peer)
        let watcher = Thread {
            var seen = seenAtStart
            while true {
                Thread.sleep(forTimeInterval: POLL_INTERVAL)
                let board = NSPasteboard.general
                let count = board.changeCount
                if count == seen { continue }
                seen = count
                store.capture(board, peer: peer)
            }
        }
        watcher.start()
        while let message = peer.next() {
            switch message {
            case .preferences(let values):
                if case .number(let value)? = values[historyLimitPreferenceID], store.setHistoryLimit(value) {
                    store.publish(peer)
                }
            case .perform(let requestID, let commandID, let paths):
                let text = store.perform(commandID, itemID: paths.first)
                store.publish(peer)
                peer.send(.result(requestID: requestID, message: text, items: []))
            case .shutdown:
                exit(0)
            default:
                break
            }
        }
    }
}

private enum ClipKind: String, Codable {
    case text
    case image
    case files
}

private struct ClipEntry: Codable, Equatable {
    var id: String
    var kind: ClipKind
    var title: String
    var body: String
    var imageFile: String?
    var filePaths: [String]
    var pinned: Bool
    var pinnedAt: Date?
    var createdAt: Date
    var contentKey: String

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case title
        case body
        case imageFile
        case filePaths
        case pinned
        case pinnedAt
        case createdAt
        case contentKey
    }

    init(
        id: String,
        kind: ClipKind,
        title: String,
        body: String,
        imageFile: String?,
        filePaths: [String],
        pinned: Bool,
        pinnedAt: Date?,
        createdAt: Date,
        contentKey: String
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.imageFile = imageFile
        self.filePaths = filePaths
        self.pinned = pinned
        self.pinnedAt = pinnedAt
        self.createdAt = createdAt
        self.contentKey = contentKey
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(ClipKind.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
        imageFile = try container.decodeIfPresent(String.self, forKey: .imageFile)
        filePaths = try container.decodeIfPresent([String].self, forKey: .filePaths) ?? []
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        pinnedAt = try container.decodeIfPresent(Date.self, forKey: .pinnedAt)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        contentKey = try container.decode(String.self, forKey: .contentKey)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(title, forKey: .title)
        try container.encode(body, forKey: .body)
        try container.encodeIfPresent(imageFile, forKey: .imageFile)
        try container.encode(filePaths, forKey: .filePaths)
        try container.encode(pinned, forKey: .pinned)
        try container.encodeIfPresent(pinnedAt, forKey: .pinnedAt)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(contentKey, forKey: .contentKey)
    }
}

private struct HistoryFile: Codable {
    var entries: [ClipEntry]
    /// 上次使用的未固定保留条数。重启后先按它裁，避免偏好帧还没到就把记录裁少。
    var historyLimit: Int?

    private enum CodingKeys: String, CodingKey {
        case entries
        case historyLimit
    }

    init(entries: [ClipEntry], historyLimit: Int) {
        self.entries = entries
        self.historyLimit = historyLimit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decodeIfPresent([ClipEntry].self, forKey: .entries) ?? []
        historyLimit = try container.decodeIfPresent(Int.self, forKey: .historyLimit)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries, forKey: .entries)
        try container.encodeIfPresent(historyLimit, forKey: .historyLimit)
    }
}

final class ClipboardStore: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [ClipEntry] = []
    private var historyLimit = ClipboardToolMain.HISTORY_LIMIT
    private var ignoredChangeCount: Int?
    private let directory: URL
    private let imagesDirectory: URL
    private let historyFile: URL
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
    private let decoder = JSONDecoder()
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    init() {
        let root = CanopySupportPaths.root().appendingPathComponent(ClipboardToolMain.directoryName, isDirectory: true)
        directory = root
        imagesDirectory = root.appendingPathComponent(ClipboardToolMain.imagesDirectoryName, isDirectory: true)
        historyFile = root.appendingPathComponent(ClipboardToolMain.historyFileName)
        try? FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    func load(peer: ToolPeer) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: historyFile) else { return }
        do {
            let file = try decoder.decode(HistoryFile.self, from: data)
            if let savedLimit = file.historyLimit {
                historyLimit = clampedLimit(Double(savedLimit))
            }
            let kept = file.entries.filter { entry in
                guard entry.kind == .image else { return true }
                guard let path = entry.imageFile else { return false }
                return FileManager.default.fileExists(atPath: path)
            }
            entries = kept
            let removed = trimLocked()
            if kept.count != file.entries.count || removed > 0 {
                saveLocked()
            }
            sweepImagesLocked()
        } catch {
            peer.send(.log("剪贴板记录无法读取"))
            quarantineCorruptHistory()
            entries = []
        }
    }

    /// 读当前剪贴板。读取过程中如果又有新的复制，再读一次，并返回已经消化过的变更计数。
    func captureCurrent(_ peer: ToolPeer) -> Int {
        let before = NSPasteboard.general.changeCount
        capture(NSPasteboard.general, peer: peer)
        let after = NSPasteboard.general.changeCount
        if after != before {
            capture(NSPasteboard.general, peer: peer)
        }
        return NSPasteboard.general.changeCount
    }

    func capture(_ pasteboard: NSPasteboard, peer: ToolPeer) {
        let count = pasteboard.changeCount
        if shouldIgnore(count) { return }
        let files = Self.filePaths(from: pasteboard)
        let text = Self.plainText(from: pasteboard)
        let image = Self.imagePayload(from: pasteboard)
        let changed: Bool
        if !files.isEmpty {
            changed = ingestFiles(files)
        } else if let text, text.contains(where: { !$0.isWhitespace }) {
            // 纯文本和图片同时在时记文本。带格式的一段文字经常夹着一张图，不能收成图片。
            changed = ingestText(text)
        } else if let image {
            changed = ingestImage(image)
        } else {
            changed = false
        }
        if changed {
            publish(peer)
        }
    }

    func setHistoryLimit(_ raw: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let next = clampedLimit(raw)
        guard next != historyLimit else { return false }
        historyLimit = next
        let removed = trimLocked()
        saveLocked()
        return removed > 0
    }

    func perform(_ commandID: String, itemID: String?) -> String {
        switch commandID {
        case ClipboardToolMain.openCommandID:
            return summaryLocked()
        case ClipboardToolMain.clearCommandID:
            return clearUnpinned()
        case ClipboardToolMain.restoreCommandID:
            guard let itemID else { return "这条记录已经不在" }
            return restore(itemID)
        case ClipboardToolMain.pinCommandID:
            guard let itemID else { return "这条记录已经不在" }
            return togglePin(itemID)
        case ClipboardToolMain.deleteCommandID:
            guard let itemID else { return "这条记录已经不在" }
            return delete(itemID)
        default:
            return "未知命令"
        }
    }

    func publish(_ peer: ToolPeer) {
        let snapshot = snapshot()
        peer.send(.status(ToolStatusLine(
            id: ClipboardToolMain.statusID,
            text: "剪贴板",
            systemImage: "doc.on.clipboard",
            level: snapshot.alerts ? .notice : .quiet,
            indicator: snapshot.indicator,
            alertOnly: true,
            detail: snapshot.detail,
            imagePath: snapshot.imagePath
        )))
        peer.send(.panelItems(panelID: ClipboardToolMain.panelID, items: snapshot.items))
    }

    private func summaryLocked() -> String {
        lock.lock()
        defer { lock.unlock() }
        let count = entries.count
        if count == 0 { return "剪贴板还没有记录" }
        let pinned = entries.filter(\.pinned).count
        if pinned == 0 { return "\(count) 条记录" }
        return "\(count) 条记录，固定 \(pinned) 条"
    }

    private func restore(_ id: String) -> String {
        lock.lock()
        guard let entry = entries.first(where: { $0.id == id }) else {
            lock.unlock()
            return "这条记录已经不在"
        }
        let snapshot = entry
        lock.unlock()
        guard write(snapshot, to: NSPasteboard.general) else { return "无法写入剪贴板" }
        lock.lock()
        if let index = entries.firstIndex(where: { $0.id == id }) {
            let now = Date()
            entries[index].createdAt = now
            if entries[index].pinned {
                entries[index].pinnedAt = now
            }
        }
        ignoredChangeCount = NSPasteboard.general.changeCount
        saveLocked()
        lock.unlock()
        return "已拷回"
    }

    private func togglePin(_ id: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return "这条记录已经不在" }
        if entries[index].pinned {
            entries[index].pinned = false
            entries[index].pinnedAt = nil
            _ = trimLocked()
            saveLocked()
            return "已取消固定"
        }
        if entries.filter(\.pinned).count >= ClipboardToolMain.PIN_LIMIT {
            return "固定已经满了"
        }
        entries[index].pinned = true
        entries[index].pinnedAt = Date()
        saveLocked()
        return "已固定"
    }

    private func delete(_ id: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries.first(where: { $0.id == id }) else { return "这条记录已经不在" }
        discardOwnedFile(entry.imageFile)
        entries.removeAll { $0.id == id }
        saveLocked()
        return "已删除"
    }

    private func clearUnpinned() -> String {
        lock.lock()
        defer { lock.unlock() }
        let doomed = entries.filter { !$0.pinned }
        if doomed.isEmpty { return "没有未固定的记录" }
        for entry in doomed {
            discardOwnedFile(entry.imageFile)
        }
        entries.removeAll { !$0.pinned }
        saveLocked()
        return "已清除 \(doomed.count) 条未固定记录"
    }

    private func ingestText(_ raw: String) -> Bool {
        let body = storedText(raw)
        let key = textKey(body)
        let entry = ClipEntry(
            id: UUID().uuidString,
            kind: .text,
            title: textTitle(body),
            body: body,
            imageFile: nil,
            filePaths: [],
            pinned: false,
            pinnedAt: nil,
            createdAt: Date(),
            contentKey: key
        )
        return remember(entry)
    }

    private func ingestImage(_ payload: ImagePayload) -> Bool {
        let key = imageKey(payload.data)
        let id = UUID().uuidString
        let imageFile = fileForReuse(key: key) ?? writeData(payload.data, name: "\(id).\(payload.fileExtension)")
        guard imageFile != nil else { return false }
        let entry = ClipEntry(
            id: id,
            kind: .image,
            title: imageTitle(payload.data),
            body: "",
            imageFile: imageFile,
            filePaths: [],
            pinned: false,
            pinnedAt: nil,
            createdAt: Date(),
            contentKey: key
        )
        return remember(entry)
    }

    private func ingestFiles(_ paths: [String]) -> Bool {
        let kept = Array(paths.prefix(ClipboardToolMain.MAX_FILE_COUNT))
        let key = filesKey(kept)
        let id = UUID().uuidString
        let icon = fileForReuse(key: key) ?? writeIcon(for: kept[0], id: id)
        let title: String
        if kept.count == 1 {
            title = URL(fileURLWithPath: kept[0]).lastPathComponent
        } else {
            title = "\(kept.count) 个文件"
        }
        let entry = ClipEntry(
            id: id,
            kind: .files,
            title: title.isEmpty ? "文件" : title,
            body: kept.joined(separator: "\n"),
            imageFile: icon,
            filePaths: kept,
            pinned: false,
            pinnedAt: nil,
            createdAt: Date(),
            contentKey: key
        )
        return remember(entry)
    }

    private func remember(_ entry: ClipEntry) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let index = entries.firstIndex(where: { $0.contentKey == entry.contentKey }) {
            let now = Date()
            entries[index].createdAt = now
            entries[index].title = entry.title
            entries[index].body = entry.body
            if entry.kind == .files {
                entries[index].filePaths = entry.filePaths
            }
            if entries[index].pinned {
                entries[index].pinnedAt = now
            }
            if let current = entries[index].imageFile, FileManager.default.fileExists(atPath: current) {
                if let newFile = entry.imageFile, newFile != current {
                    discardOwnedFile(newFile)
                }
            } else if let newFile = entry.imageFile {
                entries[index].imageFile = newFile
            }
            saveLocked()
            return true
        }
        if entry.imageFile == nil, entry.kind == .image {
            return false
        }
        entries.append(entry)
        _ = trimLocked()
        saveLocked()
        return true
    }

    private func trimLocked() -> Int {
        let unpinned = entries.filter { !$0.pinned }.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id < rhs.id
        }
        let overflow = unpinned.count - historyLimit
        guard overflow > 0 else { return 0 }
        let doomed = Array(unpinned.prefix(overflow))
        let ids = Set(doomed.map(\.id))
        for entry in doomed {
            discardOwnedFile(entry.imageFile)
        }
        entries.removeAll { ids.contains($0.id) }
        return doomed.count
    }

    private func write(_ entry: ClipEntry, to pasteboard: NSPasteboard) -> Bool {
        switch entry.kind {
        case .text:
            pasteboard.clearContents()
            return pasteboard.setString(entry.body, forType: .string)
        case .image:
            guard let path = entry.imageFile, let image = NSImage(contentsOfFile: path) else { return false }
            pasteboard.clearContents()
            return pasteboard.writeObjects([image])
        case .files:
            let urls = entry.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            guard !urls.isEmpty else { return false }
            pasteboard.clearContents()
            return pasteboard.writeObjects(urls)
        }
    }

    private func snapshot() -> (items: [ToolListItem], indicator: String, alerts: Bool, detail: String, imagePath: String?) {
        lock.lock()
        defer { lock.unlock() }
        let ordered = orderedLocked()
        let latest = latestLocked()
        let indicator = latest.map { preview($0) } ?? ClipboardToolMain.emptyIndicator
        let detail = latest.map { previewBody($0) } ?? ""
        return (ordered.map { listItem($0) }, indicator, latest != nil, detail, latest?.imageFile)
    }

    /// 提示卡片用的正文。短指标仍然只给菜单和 MCP。
    private func previewBody(_ entry: ClipEntry) -> String {
        switch entry.kind {
        case .text, .files:
            return clip(entry.body, limit: ClipboardToolMain.TEXT_STORE_LIMIT)
        case .image:
            return timeFormatter.string(from: entry.createdAt)
        }
    }

    private func orderedLocked() -> [ClipEntry] {
        entries.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned && !rhs.pinned }
            if lhs.pinned && rhs.pinned {
                let left = lhs.pinnedAt ?? lhs.createdAt
                let right = rhs.pinnedAt ?? rhs.createdAt
                if left != right { return left > right }
            } else if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id > rhs.id
        }
    }

    private func latestLocked() -> ClipEntry? {
        entries.max { lhs, rhs in
            if lhs.createdAt == rhs.createdAt { return lhs.id < rhs.id }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private func listItem(_ entry: ClipEntry) -> ToolListItem {
        let subtitle: String
        switch entry.kind {
        case .text, .files:
            subtitle = clip(entry.body, limit: ClipboardToolMain.TEXT_STORE_LIMIT)
        case .image:
            subtitle = timeFormatter.string(from: entry.createdAt)
        }
        return ToolListItem(
            id: entry.id,
            title: entry.title,
            subtitle: subtitle,
            imagePath: entry.imageFile,
            category: categoryName(entry.kind),
            pinned: entry.pinned
        )
    }

    private func preview(_ entry: ClipEntry) -> String {
        switch entry.kind {
        case .text:
            let line = clip(textTitle(entry.body), limit: ClipboardToolMain.INDICATOR_CHARACTER_LIMIT)
            return line.isEmpty ? ClipboardToolMain.categoryText : line
        case .image:
            return ClipboardToolMain.categoryImage
        case .files:
            if entry.filePaths.count <= 1 {
                let name = entry.filePaths.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? entry.title
                let line = clip(name, limit: ClipboardToolMain.INDICATOR_CHARACTER_LIMIT)
                return line.isEmpty ? ClipboardToolMain.categoryFiles : line
            }
            return "\(entry.filePaths.count) 个文件"
        }
    }

    private func categoryName(_ kind: ClipKind) -> String {
        switch kind {
        case .text: return ClipboardToolMain.categoryText
        case .image: return ClipboardToolMain.categoryImage
        case .files: return ClipboardToolMain.categoryFiles
        }
    }

    private func shouldIgnore(_ count: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ignoredChangeCount == count
    }

    private func clampedLimit(_ raw: Double) -> Int {
        let rounded = Int(raw.rounded())
        let lower = Int(ClipboardToolMain.HISTORY_LIMIT_MIN)
        let upper = Int(ClipboardToolMain.HISTORY_LIMIT_MAX)
        return min(max(rounded, lower), upper)
    }

    private func saveLocked() {
        let file = HistoryFile(entries: entries, historyLimit: historyLimit)
        guard let data = try? encoder.encode(file) else { return }
        try? data.write(to: historyFile, options: .atomic)
    }

    private func quarantineCorruptHistory() {
        let broken = directory.appendingPathComponent(ClipboardToolMain.unreadableHistoryFileName)
        if !FileManager.default.fileExists(atPath: broken.path) {
            try? FileManager.default.moveItem(at: historyFile, to: broken)
        }
    }

    private func sweepImagesLocked() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: nil
        ) else { return }
        let used = Set(entries.compactMap(\.imageFile))
        for url in urls where !used.contains(url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func discardOwnedFile(_ path: String?) {
        guard let path else { return }
        let root = imagesDirectory.path
        guard path.hasPrefix(root + "/") else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    private func writeData(_ data: Data, name: String) -> String? {
        let url = imagesDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil
        }
    }

    private func writeIcon(for path: String, id: String) -> String? {
        let icon = NSWorkspace.shared.icon(forFile: path)
        let side = ClipboardToolMain.ICON_PIXEL_SIZE
        var proposed = NSRect(origin: .zero, size: NSSize(width: side, height: side))
        guard let cgImage = icon.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        return writeData(png, name: "\(id)-icon.png")
    }

    private func imageTitle(_ data: Data) -> String {
        guard let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0 else {
            return ClipboardToolMain.categoryImage
        }
        return "图片 \(rep.pixelsWide)×\(rep.pixelsHigh)"
    }

    private func storedText(_ raw: String) -> String {
        let chars = Array(raw)
        guard chars.count > ClipboardToolMain.TEXT_STORE_LIMIT else { return raw }
        return String(chars.prefix(ClipboardToolMain.TEXT_STORE_LIMIT))
    }

    private func textTitle(_ text: String) -> String {
        let line = text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? ClipboardToolMain.categoryText : trimmed
    }

    private func clip(_ text: String, limit: Int) -> String {
        let chars = Array(text)
        guard chars.count > limit else { return text }
        return String(chars.prefix(limit)) + "…"
    }

    /// 同一内容已经有预览文件时接着用，没有就返回 nil，调用方另写一份。
    private func fileForReuse(key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let path = entries.first(where: { $0.contentKey == key })?.imageFile else { return nil }
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    private func textKey(_ text: String) -> String {
        "text:" + Self.digest(Data(text.utf8))
    }

    private func imageKey(_ data: Data) -> String {
        "image:" + Self.digest(data)
    }

    private func filesKey(_ paths: [String]) -> String {
        "files:" + Self.digest(Data(paths.joined(separator: "\n").utf8))
    }

    private struct ImagePayload {
        var data: Data
        var fileExtension: String
    }

    private static let jpegType = NSPasteboard.PasteboardType("public.jpeg")

    private static func filePaths(from pasteboard: NSPasteboard) -> [String] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else { return [] }
        return urls.filter(\.isFileURL).map(\.path).filter { !$0.isEmpty }
    }

    private static func plainText(from pasteboard: NSPasteboard) -> String? {
        if let text = pasteboard.string(forType: .string), text.contains(where: { !$0.isWhitespace }) {
            return text
        }
        if let data = pasteboard.data(forType: .rtf),
           let attributed = NSAttributedString(rtf: data, documentAttributes: nil),
           attributed.string.contains(where: { !$0.isWhitespace }) {
            return attributed.string
        }
        return nil
    }

    /// 只用剪贴板上本来的图片字节。不把一段文字里附带的图当成图片记录。
    private static func imagePayload(from pasteboard: NSPasteboard) -> ImagePayload? {
        if let data = pasteboard.data(forType: .png), !data.isEmpty {
            return ImagePayload(data: data, fileExtension: "png")
        }
        if let data = pasteboard.data(forType: jpegType), !data.isEmpty {
            return ImagePayload(data: data, fileExtension: "jpg")
        }
        if let data = pasteboard.data(forType: .tiff), !data.isEmpty {
            return ImagePayload(data: data, fileExtension: "tiff")
        }
        return nil
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

ClipboardToolMain.main()
