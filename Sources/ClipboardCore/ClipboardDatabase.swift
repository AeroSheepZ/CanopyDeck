import CanopyToolWire
import CryptoKit
import Darwin
import Foundation
import SQLite3

/// SQLite 动态拷贝析构器标记（Swift 6 下替代 C 宏 `SQLITE_TRANSIENT`）。
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 剪贴板记录的物理采集类型（数据库仅存此 3 种，链接与颜色按需从 `body` 派生）。
public enum ClipKind: String, Sendable {
    case text
    case image
    case file
}

/// 剪贴板记录的派生展示分类。
public enum ClipDerivedCategory: String, Sendable {
    case text
    case link
    case color
    case image
    case file
}

/// sRGB 颜色分量（范围 0...1），供纯 Foundation 分类判定与色块绘制共用。
public struct RGBAColor: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double
}

/// 纯 Foundation 的分类与缓存文件名计算逻辑。
public enum ClipClassification {
    public static func linkURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        guard scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }

    public static func parseColor(_ text: String) -> RGBAColor? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("#") {
            return hexColor(trimmed)
        }
        return rgbColor(trimmed) ?? hslColor(trimmed)
    }

    public static func derivedCategory(kind: ClipKind, body: String) -> ClipDerivedCategory {
        switch kind {
        case .text:
            if linkURL(body) != nil { return .link }
            if parseColor(body) != nil { return .color }
            return .text
        case .image:
            return .image
        case .file:
            return .file
        }
    }

    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func textKey(_ text: String) -> String {
        "text:" + digest(Data(text.utf8))
    }

    public static func imageKey(_ data: Data) -> String {
        "image:" + digest(data)
    }

    public static func filesKey(_ paths: [String]) -> String {
        "files:" + digest(Data(paths.joined(separator: "\n").utf8))
    }

    public static func colorSwatchFileName(for body: String) -> String {
        "color-" + digest(Data(body.utf8)) + ".png"
    }

    /// 避免 `.png.png` 双扩展名，同时区分同名不同格式原图（如 `foo.png` 与 `foo.jpg`）。
    public static func thumbnailFileName(for imageName: String) -> String {
        let nsName = imageName as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension.lowercased()
        let safeStem = stem.isEmpty ? imageName : stem
        if ext.isEmpty || ext == "png" {
            return "thumb-\(safeStem).png"
        }
        return "thumb-\(safeStem)-\(ext).png"
    }

    public static func fileIconFileName(for id: String) -> String {
        "\(id)-icon.png"
    }

    public static func isSafeRelativeFileName(_ name: String) -> Bool {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains("\0") else {
            return false
        }
        return true
    }

    private static func hexColor(_ raw: String) -> RGBAColor? {
        guard raw.hasPrefix("#") else { return nil }
        let hex = String(raw.dropFirst())
        guard !hex.isEmpty, hex.allSatisfy(\.isHexDigit) else { return nil }
        let expanded: String
        switch hex.count {
        case 3, 4:
            expanded = hex.map { String(repeating: $0, count: 2) }.joined()
        case 6, 8:
            expanded = hex
        default:
            return nil
        }
        guard let red = channel(expanded, at: 0),
              let green = channel(expanded, at: 2),
              let blue = channel(expanded, at: 4) else {
            return nil
        }
        let alpha = expanded.count == 8 ? channel(expanded, at: 6) : 1.0
        guard let alpha else { return nil }
        return RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func channel(_ hex: String, at offset: Int) -> Double? {
        let start = hex.index(hex.startIndex, offsetBy: offset)
        let end = hex.index(start, offsetBy: 2)
        guard let value = Int(hex[start..<end], radix: 16) else { return nil }
        return Double(value) / 255.0
    }

    private static func rgbColor(_ raw: String) -> RGBAColor? {
        let lower = raw.lowercased()
        let isRGBA = lower.hasPrefix("rgba(")
        let isRGB = lower.hasPrefix("rgb(")
        guard isRGB || isRGBA, lower.hasSuffix(")") else { return nil }
        let prefixCount = isRGBA ? 5 : 4
        let inner = lower.dropFirst(prefixCount).dropLast()
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard isRGBA ? parts.count == 4 : parts.count == 3 else { return nil }
        guard let red = byteComponent(parts[0]),
              let green = byteComponent(parts[1]),
              let blue = byteComponent(parts[2]) else {
            return nil
        }
        let alpha = parts.count == 4 ? unitComponent(parts[3]) : 1.0
        guard let alpha else { return nil }
        return RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func hslColor(_ raw: String) -> RGBAColor? {
        let lower = raw.lowercased()
        let isHSLA = lower.hasPrefix("hsla(")
        let isHSL = lower.hasPrefix("hsl(")
        guard isHSL || isHSLA, lower.hasSuffix(")") else { return nil }
        let prefixCount = isHSLA ? 5 : 4
        let inner = lower.dropFirst(prefixCount).dropLast()
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard isHSLA ? parts.count == 4 : parts.count == 3 else { return nil }
        guard let hue = Double(parts[0]), (0...360).contains(hue),
              let saturation = percentComponent(parts[1]),
              let lightness = percentComponent(parts[2]) else {
            return nil
        }
        let alpha = parts.count == 4 ? unitComponent(parts[3]) : 1.0
        guard let alpha else { return nil }
        let (red, green, blue) = hslToRGB(hue: hue, saturation: saturation, lightness: lightness)
        return RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func byteComponent(_ text: String) -> Double? {
        guard let value = Int(text), (0...255).contains(value) else { return nil }
        return Double(value) / 255.0
    }

    private static func unitComponent(_ text: String) -> Double? {
        guard let value = Double(text), (0...1).contains(value) else { return nil }
        return value
    }

    private static func percentComponent(_ text: String) -> Double? {
        guard text.hasSuffix("%") else { return nil }
        guard let value = Double(text.dropLast()), (0...100).contains(value) else { return nil }
        return value / 100.0
    }

    private static func hslToRGB(hue: Double, saturation: Double, lightness: Double) -> (Double, Double, Double) {
        let chroma = (1.0 - abs(2.0 * lightness - 1.0)) * saturation
        let sector = hue.truncatingRemainder(dividingBy: 360.0) / 60.0
        let match = chroma * (1.0 - abs(sector.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let shift = lightness - chroma / 2.0
        let red: Double
        let green: Double
        let blue: Double
        switch sector {
        case 0..<1:
            (red, green, blue) = (chroma, match, 0)
        case 1..<2:
            (red, green, blue) = (match, chroma, 0)
        case 2..<3:
            (red, green, blue) = (0, chroma, match)
        case 3..<4:
            (red, green, blue) = (0, match, chroma)
        case 4..<5:
            (red, green, blue) = (match, 0, chroma)
        default:
            (red, green, blue) = (chroma, 0, match)
        }
        return (red + shift, green + shift, blue + shift)
    }
}

/// 一条持久化剪贴板记录。
public struct ClipRecord: Sendable, Equatable {
    public var rowID: Int64
    public var id: String
    public var kind: ClipKind
    public var title: String
    public var body: String
    public var filePaths: [String]
    /// 仅对 `.image` 有效，且只保存相对于 `Images/` 的文件名。
    public var imageName: String?
    public var contentKey: String
    public var createdAt: Date
    public var pinnedAt: Date?

    public var pinned: Bool { pinnedAt != nil }
}

public struct UpsertOutcome: Sendable {
    public var record: ClipRecord
    /// 若本次重复命中已存记录且原记录保留了旧原图，返回可安全删除的新增冗余文件名。
    public var duplicateImageNameToDiscard: String?
}

public enum TogglePinOutcome: Sendable {
    case pinned(ClipRecord)
    case unpinned(ClipRecord)
    case limitReached
    case notFound
}

public struct DeleteOutcome: Sendable {
    public var deleted: ClipRecord?
    public var unreferencedImageNames: [String]
    public var unreferencedColorSwatchNames: [String]
}

public struct SweepOutcome: Sendable {
    public var removedCount: Int
    public var unreferencedImageNames: [String]
    public var removedFileIDs: [String]
    public var unreferencedColorSwatchNames: [String]
}

public struct PublishSnapshot: Sendable {
    public var revision: UInt64
    public var visible: [ClipRecord]
    public var latest: ClipRecord?
}

public struct MigrationReport: Sendable {
    public var migratedCount: Int = 0
    public var skippedCount: Int = 0
    public var regeneratedIDCount: Int = 0
    public var legacyRetention: String?
    public var warnings: [String] = []
}

public struct ReferencedAssets: Sendable {
    public var imageNames: Set<String>
    public var fileIconNames: Set<String>
    public var colorSwatchNames: Set<String>
    public var thumbnailNames: Set<String>
}

public enum ClipboardDatabaseError: Error, LocalizedError, Sendable {
    case notOpen
    case symlinkDetected(path: String)
    case imageFileMissing(name: String)
    case sqliteFailure(context: String, code: Int32, message: String)
    case integrityCheckFailed(detail: String)
    case invalidData(context: String)

    public var errorDescription: String? {
        switch self {
        case .notOpen:
            return "剪贴板数据库未打开"
        case .symlinkDetected(let path):
            return "拒绝访问符号链接数据库路径：\(path)"
        case .imageFileMissing(let name):
            return "图片文件不存在或无效：\(name)"
        case .sqliteFailure(let context, let code, let message):
            return "剪贴板数据库操作失败（\(context)，code=\(code)）：\(message)"
        case .integrityCheckFailed(let detail):
            return "剪贴板数据库完整性校验失败：\(detail)"
        case .invalidData(let context):
            return "剪贴板数据无效：\(context)"
        }
    }
}

/// 零第三方依赖的 SQLite3 剪贴板存储内核（WAL + 双分支热窗口 + Trigram FTS5）。
public final class ClipboardDatabase: @unchecked Sendable {
    public static let LOG_TAG = "CanopyClipboard"
    public static let DATABASE_FILE_NAME = "clipboard.sqlite3"
    public static let HISTORY_FILE_NAME = "history.json"
    public static let MIGRATED_HISTORY_FILE_NAME = "history.json.migrated"
    public static let MEMORY_WINDOW = 1_000
    public static let VISIBLE_WINDOW_LIMIT = 200
    public static let MAX_QUERY_LIMIT = 500
    public static let MAX_UNPINNED_ENTRIES = 5_000
    public static let PIN_LIMIT = 30
    public static let MAX_HISTORY_BYTES = 32 * 1024 * 1024
    public static let BUSY_TIMEOUT_MS: Int32 = 5_000
    public static let DEFAULT_RETENTION_KEY = "week"

    private static let VALID_RETENTIONS: Set<String> = ["day", "week", "month", "quarter", "unlimited"]
    private static let META_HISTORY_MIGRATED_KEY = "history_json_migrated"
    private static let META_LEGACY_RETENTION_KEY = "legacy_retention"
    private static let META_RENAME_WARNED_KEY = "legacy_history_rename_warned"
    private static let REQUIRED_ITEM_COLUMNS: Set<String> = [
        "id", "kind", "title", "body", "file_paths_json", "image_name", "content_key", "created_at", "pinned_at"
    ]
    private static let REQUIRED_TRIGGERS: Set<String> = ["items_ai", "items_ad", "items_au"]
    private static let SQL_SCAN_BATCH_SIZE = 200
    private static let MIN_FTS_QUERY_LENGTH = 3
    private static let MIN_FTS_CANDIDATE_BUDGET = 500
    private static let SELECT_COLUMNS = "rowid, id, kind, title, body, file_paths_json, image_name, content_key, created_at, pinned_at"

    public let directory: URL
    public let databaseURL: URL
    public let imagesDirectory: URL
    public let cacheDirectory: URL
    public let historyFileURL: URL
    public let migratedHistoryURL: URL
    private let busyTimeoutMS: Int32

    private let lock = NSLock()
    private var db: OpaquePointer?
    /// 全部置顶记录（按 `pinned_at ASC, rowid ASC` 排布，先置顶稳在上方）。
    private var pinnedRecords: [ClipRecord] = []
    /// 最新 `MEMORY_WINDOW` 条未置顶记录（按 `rowid DESC` 排布）。
    private var recentUnpinned: [ClipRecord] = []
    /// 内存未置顶窗口的下界 rowid；未置顶总数不足 `MEMORY_WINDOW` 时为 0。
    private var windowFloor: Int64 = 0
    /// 若提交后热窗口重载失败则置位，后续读路径强制重试重载防失步。
    private var windowDirty = false
    /// 每次数据库内容发生变更后单调递增，供 `publishSnapshot` 拦截过期/重复推送。
    private var mutationRevision: UInt64 = 0

    private let jsonEncoder = JSONEncoder()
    private let jsonDecoder = JSONDecoder()

    public init(
        directory: URL = CanopySupportPaths.clipboardDirectory(),
        imagesDirectory: URL? = nil,
        cacheDirectory: URL? = nil,
        historyFileURL: URL? = nil,
        busyTimeoutMS: Int32 = ClipboardDatabase.BUSY_TIMEOUT_MS
    ) {
        self.directory = directory
        self.databaseURL = directory.appendingPathComponent(Self.DATABASE_FILE_NAME)
        self.imagesDirectory = imagesDirectory ?? directory.appendingPathComponent("Images", isDirectory: true)
        self.cacheDirectory = cacheDirectory ?? directory.appendingPathComponent("cache", isDirectory: true)
        self.historyFileURL = historyFileURL ?? directory.appendingPathComponent(Self.HISTORY_FILE_NAME)
        self.migratedHistoryURL = self.historyFileURL
            .deletingLastPathComponent()
            .appendingPathComponent(Self.MIGRATED_HISTORY_FILE_NAME)
        self.busyTimeoutMS = max(0, busyTimeoutMS)
    }

    deinit {
        close()
    }

    /// 准备目录、打开或重建 SQLite 数据库并执行完整性校验与双分支热加载。
    public func open() throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        closeLocked()

        try SafeFileStore.ensureDirectory(directory)
        try SafeFileStore.ensureDirectory(imagesDirectory)
        try SafeFileStore.ensureDirectory(cacheDirectory, excludeFromBackup: true)
        SafeFileStore.tightenPermissions(directory: directory, filesRecursive: false)
        SafeFileStore.tightenPermissions(directory: imagesDirectory, filesRecursive: true)
        SafeFileStore.tightenPermissions(directory: cacheDirectory, filesRecursive: true)

        var warnings: [String] = []
        do {
            try openAndInitializeLocked()
        } catch {
            closeLocked()
            guard Self.isRecoverableCorruption(error) else {
                throw error
            }
            let backups = quarantineDatabaseFilesLocked()
            let backupText = backups.isEmpty ? "none" : backups.map(\.lastPathComponent).joined(separator: ", ")
            let warning = "剪贴板数据库损坏（\(error.localizedDescription)），已隔离旧文件（\(backupText)）并重建新库"
            SafeFileStore.logError(warning, tag: Self.LOG_TAG)
            warnings.append(warning)
            try openAndInitializeLocked()
        }

        try reloadWindowLocked()
        mutationRevision &+= 1
        return warnings
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        closeLocked()
    }

    /// 一次性将旧版 `history.json` 在单个事务内无损迁入 SQLite（逐条容错、去重防 `id` 撞键）。
    public func migrateLegacyHistoryIfNeeded() -> MigrationReport {
        lock.lock()
        defer { lock.unlock() }
        var report = MigrationReport()
        guard let db else {
            report.warnings.append("剪贴板数据库未打开，跳过旧记录迁移")
            return report
        }

        let alreadyMigrated: Bool
        do {
            alreadyMigrated = try readMetaLocked(key: Self.META_HISTORY_MIGRATED_KEY) == "1"
        } catch {
            let message = "读取旧记录迁移标记失败，跳过迁移：\(error.localizedDescription)"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            report.warnings.append(message)
            return report
        }

        let readResult = SafeFileStore.readRegularFile(at: historyFileURL.path, maxBytes: Self.MAX_HISTORY_BYTES)
        let data: Data
        switch readResult {
        case .success(let payload):
            data = payload
        case .failure(.notFound):
            return report
        case .failure(let failure):
            let message = "旧记录 history.json 无法安全读取：\(failure.localizedDescription)"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            report.warnings.append(message)
            return report
        }

        if alreadyMigrated {
            if let renameWarning = renameLegacyHistoryOnceLocked() {
                report.warnings.append(renameWarning)
            }
            return report
        }

        let parsedObject: Any
        do {
            parsedObject = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            let backup = SafeFileStore.quarantineCorruptFile(at: historyFileURL)
            let backupName = backup?.lastPathComponent ?? "none"
            let message = "旧记录 history.json 顶层 JSON 损坏（\(error.localizedDescription)），已隔离为 \(backupName)"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            report.warnings.append(message)
            return report
        }

        guard let root = parsedObject as? [String: Any] else {
            let backup = SafeFileStore.quarantineCorruptFile(at: historyFileURL)
            let backupName = backup?.lastPathComponent ?? "none"
            let message = "旧记录 history.json 顶层不是 JSON 对象，已隔离为 \(backupName)"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            report.warnings.append(message)
            return report
        }

        let rawEntries: [Any]
        if let list = root["entries"] {
            guard let array = list as? [Any] else {
                let backup = SafeFileStore.quarantineCorruptFile(at: historyFileURL)
                let backupName = backup?.lastPathComponent ?? "none"
                let message = "旧记录 history.json 的 entries 字段不是数组，已隔离为 \(backupName)"
                SafeFileStore.logError(message, tag: Self.LOG_TAG)
                report.warnings.append(message)
                return report
            }
            rawEntries = array
        } else {
            rawEntries = []
        }

        if let retentionRaw = (root["retention"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !retentionRaw.isEmpty {
            if Self.VALID_RETENTIONS.contains(retentionRaw) {
                if retentionRaw != Self.DEFAULT_RETENTION_KEY {
                    report.legacyRetention = retentionRaw
                }
            } else {
                let warning = "旧记录 history.json 包含未知保留时长 \(retentionRaw)，已忽略"
                SafeFileStore.logError(warning, tag: Self.LOG_TAG)
                report.warnings.append(warning)
            }
        }

        var skipped = 0
        var deduplicatedByKey: [String: PendingMigrationEntry] = [:]
        var dedupOrder: [String] = []
        for rawItem in rawEntries {
            guard let parsed = parseLegacyEntry(rawItem) else {
                skipped += 1
                continue
            }
            if let existing = deduplicatedByKey[parsed.contentKey] {
                if shouldReplaceMigrationEntry(existing: existing, candidate: parsed) {
                    deduplicatedByKey[parsed.contentKey] = parsed
                }
                skipped += 1
            } else {
                deduplicatedByKey[parsed.contentKey] = parsed
                dedupOrder.append(parsed.contentKey)
            }
        }

        // 旧记录先插、新记录后插，确保 rowid DESC 保持最新复制在最前。
        let orderedEntries = dedupOrder.compactMap { deduplicatedByKey[$0] }.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id < rhs.id
        }

        do {
            let existingCount = try scalarIntLocked(sql: "SELECT COUNT(*) FROM items;")
            let (insertedCount, regeneratedIDCount) = try withTransactionLocked { () -> (Int, Int) in
                let insertSQL = """
                INSERT OR IGNORE INTO items (
                    id, kind, title, body, file_paths_json, image_name, content_key, created_at, pinned_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
                let insertStmt = try prepareLocked(insertSQL)
                defer { sqlite3_finalize(insertStmt) }

                let idConflictStmt = try prepareLocked("SELECT 1 FROM items WHERE id = ? AND content_key != ? LIMIT 1;")
                defer { sqlite3_finalize(idConflictStmt) }

                var seenIDs = Set<String>()
                var inserted = 0
                var regenerated = 0
                var verifiedEntries: [PendingMigrationEntry] = []
                verifiedEntries.reserveCapacity(orderedEntries.count)

                for var entry in orderedEntries {
                    var needsNewID = !seenIDs.insert(entry.id).inserted
                    if !needsNewID, existingCount > 0 {
                        needsNewID = try hasIDConflictLocked(stmt: idConflictStmt, id: entry.id, contentKey: entry.contentKey)
                    }
                    if needsNewID {
                        var candidateID = UUID().uuidString
                        while true {
                            var conflicted = seenIDs.contains(candidateID)
                            if !conflicted && existingCount > 0 {
                                conflicted = try hasIDConflictLocked(
                                    stmt: idConflictStmt,
                                    id: candidateID,
                                    contentKey: entry.contentKey
                                )
                            }
                            if !conflicted { break }
                            candidateID = UUID().uuidString
                        }
                        entry.id = candidateID
                        seenIDs.insert(candidateID)
                        regenerated += 1
                    }

                    sqlite3_reset(insertStmt)
                    sqlite3_clear_bindings(insertStmt)
                    let pathsJSON = String(decoding: try jsonEncoder.encode(entry.filePaths), as: UTF8.self)
                    try bindText(insertStmt, index: 1, value: entry.id, context: "migrate.id")
                    try bindText(insertStmt, index: 2, value: entry.kind.rawValue, context: "migrate.kind")
                    try bindText(insertStmt, index: 3, value: entry.title, context: "migrate.title")
                    try bindText(insertStmt, index: 4, value: entry.body, context: "migrate.body")
                    try bindText(insertStmt, index: 5, value: pathsJSON, context: "migrate.file_paths_json")
                    if let imageName = entry.imageName {
                        try bindText(insertStmt, index: 6, value: imageName, context: "migrate.image_name")
                    } else {
                        sqlite3_bind_null(insertStmt, 6)
                    }
                    try bindText(insertStmt, index: 7, value: entry.contentKey, context: "migrate.content_key")
                    sqlite3_bind_double(insertStmt, 8, entry.createdAt.timeIntervalSince1970)
                    if let pinnedAt = entry.pinnedAt {
                        sqlite3_bind_double(insertStmt, 9, pinnedAt.timeIntervalSince1970)
                    } else {
                        sqlite3_bind_null(insertStmt, 9)
                    }
                    let rc = sqlite3_step(insertStmt)
                    guard rc == SQLITE_DONE else {
                        throw makeError(context: "migrate insert", code: rc)
                    }
                    inserted += Int(sqlite3_changes(db))
                    verifiedEntries.append(entry)
                }

                if existingCount == 0 {
                    guard inserted == verifiedEntries.count else {
                        throw ClipboardDatabaseError.invalidData(
                            context: "迁移条数不一致（预期 \(verifiedEntries.count)，实际写入 \(inserted)）"
                        )
                    }
                } else {
                    let verifyStmt = try prepareLocked("SELECT 1 FROM items WHERE content_key = ? LIMIT 1;")
                    defer { sqlite3_finalize(verifyStmt) }
                    for entry in verifiedEntries {
                        sqlite3_reset(verifyStmt)
                        sqlite3_clear_bindings(verifyStmt)
                        try bindText(verifyStmt, index: 1, value: entry.contentKey, context: "migrate.verify")
                        guard sqlite3_step(verifyStmt) == SQLITE_ROW else {
                            throw ClipboardDatabaseError.invalidData(
                                context: "迁移校验缺失 content_key=\(entry.contentKey)"
                            )
                        }
                    }
                }

                if let legacyRetention = report.legacyRetention {
                    try writeMetaLocked(key: Self.META_LEGACY_RETENTION_KEY, value: legacyRetention)
                }
                try writeMetaLocked(key: Self.META_HISTORY_MIGRATED_KEY, value: "1")
                return (inserted, regenerated)
            }

            refreshAfterMutationLocked()
            report.migratedCount = insertedCount
            report.skippedCount = skipped
            report.regeneratedIDCount = regeneratedIDCount

            if let renameWarning = renameLegacyHistoryOnceLocked() {
                report.warnings.append(renameWarning)
            }
            if skipped > 0 {
                report.warnings.append("旧记录迁移已导入 \(insertedCount) 条，跳过 \(skipped) 条失效或重复条目")
            }
            if regeneratedIDCount > 0 {
                report.warnings.append("旧记录迁移检测到 \(regeneratedIDCount) 条重复 id，已重新生成 UUID 保留")
            }
        } catch {
            let message = "旧记录 history.json 迁移失败并已回滚：\(error.localizedDescription)"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            report.warnings.append(message)
        }

        return report
    }

    public func readLegacyRetention() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }
        guard let value = try readMetaLocked(key: Self.META_LEGACY_RETENTION_KEY),
              Self.VALID_RETENTIONS.contains(value) else {
            return nil
        }
        return value
    }

    public func clearLegacyRetention() throws {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }
        let stmt = try prepareLocked("DELETE FROM meta WHERE key = ?;")
        defer { sqlite3_finalize(stmt) }
        try bindText(stmt, index: 1, value: Self.META_LEGACY_RETENTION_KEY, context: "clearLegacyRetention")
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw makeError(context: "clearLegacyRetention", code: rc)
        }
    }

    /// 原子读取发布所需的修订号、有界可见窗口与最新条目。
    public func publishSnapshot() throws -> PublishSnapshot {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }
        try ensureWindowFreshLocked()
        let latest = try latestRecordLocked()
        return PublishSnapshot(
            revision: mutationRevision,
            visible: pinnedRecords + Array(recentUnpinned.prefix(Self.VISIBLE_WINDOW_LIMIT)),
            latest: latest
        )
    }

    /// 按查询词与派生分类检索剪贴板历史；置顶项始终独立匹配并置于最前，不被 `limit` 挤掉。
    public func query(text rawQuery: String, category: ClipDerivedCategory?, limit rawLimit: Int) throws -> [ClipRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }
        try ensureWindowFreshLocked()

        let sanitizedQuery = rawQuery
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLimit = max(1, min(rawLimit, Self.MAX_QUERY_LIMIT))

        let matchedPinned = pinnedRecords.filter { record in
            Self.matches(record: record, query: sanitizedQuery, category: category)
        }

        if sanitizedQuery.isEmpty && category == nil {
            return matchedPinned + Array(recentUnpinned.prefix(effectiveLimit))
        }

        let matchedUnpinned: [ClipRecord]
        if sanitizedQuery.isEmpty, let category {
            matchedUnpinned = try scanUnpinnedLocked(
                startCursor: nil,
                query: "",
                category: category,
                limit: effectiveLimit
            )
        } else if sanitizedQuery.unicodeScalars.count < Self.MIN_FTS_QUERY_LENGTH {
            matchedUnpinned = try scanUnpinnedShortQueryLocked(
                query: sanitizedQuery,
                category: category,
                limit: effectiveLimit
            )
        } else {
            matchedUnpinned = try searchUnpinnedFTSLocked(
                query: sanitizedQuery,
                category: category,
                limit: effectiveLimit
            )
        }
        return matchedPinned + matchedUnpinned
    }

    public func record(id: String) throws -> ClipRecord? {
        lock.lock()
        defer { lock.unlock() }
        return try fetchSingleRecordLocked(
            sql: "SELECT \(Self.SELECT_COLUMNS) FROM items WHERE id = ? LIMIT 1;",
            value: id,
            context: "record(id:)"
        )
    }

    public func recordExists(id: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return try existsLocked(sql: "SELECT 1 FROM items WHERE id = ? LIMIT 1;", value: id, context: "recordExists")
    }

    public func hasAnyContentKeyReference(_ contentKey: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return try existsLocked(
            sql: "SELECT 1 FROM items WHERE content_key = ? LIMIT 1;",
            value: contentKey,
            context: "hasAnyContentKeyReference"
        )
    }

    public func counts() throws -> (total: Int, pinned: Int) {
        lock.lock()
        defer { lock.unlock() }
        let total = try scalarIntLocked(sql: "SELECT COUNT(*) FROM items;")
        let pinned = try scalarIntLocked(sql: "SELECT COUNT(*) FROM items WHERE pinned_at IS NOT NULL;")
        return (total, pinned)
    }

    public func existingImageName(forContentKey key: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepareLocked("SELECT image_name FROM items WHERE content_key = ? AND kind = 'image' LIMIT 1;")
        defer { sqlite3_finalize(stmt) }
        try bindText(stmt, index: 1, value: key, context: "existingImageName.key")
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE { return nil }
        guard rc == SQLITE_ROW else {
            throw makeError(context: "existingImageName", code: rc)
        }
        guard let name = columnOptionalText(stmt, index: 0),
              ClipClassification.isSafeRelativeFileName(name) else {
            return nil
        }
        return name
    }

    public func upsert(
        id: String,
        kind: ClipKind,
        title: String,
        body: String,
        filePaths: [String],
        imageName: String?,
        contentKey: String,
        createdAt: Date = Date()
    ) throws -> UpsertOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }

        if let imageName, !ClipClassification.isSafeRelativeFileName(imageName) {
            throw ClipboardDatabaseError.invalidData(context: "image_name 非法：\(imageName)")
        }

        let pathsJSON = String(decoding: try jsonEncoder.encode(filePaths), as: UTF8.self)
        let timestamp = createdAt.timeIntervalSince1970

        let outcome = try withTransactionLocked { () -> UpsertOutcome in
            let existing = try fetchSingleRecordLocked(
                sql: "SELECT \(Self.SELECT_COLUMNS) FROM items WHERE content_key = ? LIMIT 1;",
                value: contentKey,
                context: "fetchByContentKey"
            )

            if let existing {
                var chosenImageName = existing.imageName
                var discardImageName: String?
                if let existingName = existing.imageName,
                   ClipClassification.isSafeRelativeFileName(existingName),
                   SafeFileStore.isRegularFileNoFollow(at: imagesDirectory.appendingPathComponent(existingName).path) {
                    if let incomingName = imageName, incomingName != existingName {
                        discardImageName = incomingName
                    }
                } else if let incomingName = imageName {
                    if kind == .image,
                       !SafeFileStore.isRegularFileNoFollow(at: imagesDirectory.appendingPathComponent(incomingName).path) {
                        throw ClipboardDatabaseError.imageFileMissing(name: incomingName)
                    }
                    chosenImageName = incomingName
                } else {
                    chosenImageName = nil
                }

                // 已置顶项重复复制保持 `pinned_at` 与 `rowid` 不动；未置顶项原地提升至最新 `rowid`。
                let targetRowID = existing.pinnedAt != nil
                    ? existing.rowID
                    : try nextRowIDLocked(currentRowID: existing.rowID)

                let updateSQL = """
                UPDATE items
                SET rowid = ?, title = ?, body = ?, file_paths_json = ?, image_name = ?, created_at = ?
                WHERE id = ?;
                """
                let stmt = try prepareLocked(updateSQL)
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, targetRowID)
                try bindText(stmt, index: 2, value: title, context: "upsert.title")
                try bindText(stmt, index: 3, value: body, context: "upsert.body")
                try bindText(stmt, index: 4, value: pathsJSON, context: "upsert.file_paths_json")
                if let chosenImageName {
                    try bindText(stmt, index: 5, value: chosenImageName, context: "upsert.image_name")
                } else {
                    sqlite3_bind_null(stmt, 5)
                }
                sqlite3_bind_double(stmt, 6, timestamp)
                try bindText(stmt, index: 7, value: existing.id, context: "upsert.id")
                let rc = sqlite3_step(stmt)
                guard rc == SQLITE_DONE else {
                    throw makeError(context: "upsert update", code: rc)
                }

                let updated = ClipRecord(
                    rowID: targetRowID,
                    id: existing.id,
                    kind: kind,
                    title: title,
                    body: body,
                    filePaths: filePaths,
                    imageName: chosenImageName,
                    contentKey: contentKey,
                    createdAt: createdAt,
                    pinnedAt: existing.pinnedAt
                )
                return UpsertOutcome(record: updated, duplicateImageNameToDiscard: discardImageName)
            }

            if kind == .image {
                guard let imageName,
                      SafeFileStore.isRegularFileNoFollow(at: imagesDirectory.appendingPathComponent(imageName).path) else {
                    throw ClipboardDatabaseError.imageFileMissing(name: imageName ?? "nil")
                }
            }

            let insertSQL = """
            INSERT INTO items (
                id, kind, title, body, file_paths_json, image_name, content_key, created_at, pinned_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL);
            """
            let stmt = try prepareLocked(insertSQL)
            defer { sqlite3_finalize(stmt) }
            try bindText(stmt, index: 1, value: id, context: "insert.id")
            try bindText(stmt, index: 2, value: kind.rawValue, context: "insert.kind")
            try bindText(stmt, index: 3, value: title, context: "insert.title")
            try bindText(stmt, index: 4, value: body, context: "insert.body")
            try bindText(stmt, index: 5, value: pathsJSON, context: "insert.file_paths_json")
            if let imageName {
                try bindText(stmt, index: 6, value: imageName, context: "insert.image_name")
            } else {
                sqlite3_bind_null(stmt, 6)
            }
            try bindText(stmt, index: 7, value: contentKey, context: "insert.content_key")
            sqlite3_bind_double(stmt, 8, timestamp)
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE else {
                throw makeError(context: "upsert insert", code: rc)
            }
            guard let db else { throw ClipboardDatabaseError.notOpen }
            let created = ClipRecord(
                rowID: sqlite3_last_insert_rowid(db),
                id: id,
                kind: kind,
                title: title,
                body: body,
                filePaths: filePaths,
                imageName: imageName,
                contentKey: contentKey,
                createdAt: createdAt,
                pinnedAt: nil
            )
            return UpsertOutcome(record: created, duplicateImageNameToDiscard: nil)
        }

        refreshAfterMutationLocked()
        return outcome
    }

    /// 粘贴写回后提升记录：已置顶者保持置顶顺序不动，未置顶者原地提升至最新 `rowid`。
    public func promoteOnRestore(id: String, at now: Date = Date()) throws -> ClipRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }

        let result = try withTransactionLocked { () -> ClipRecord? in
            guard var record = try fetchSingleRecordLocked(
                sql: "SELECT \(Self.SELECT_COLUMNS) FROM items WHERE id = ? LIMIT 1;",
                value: id,
                context: "promoteOnRestore.fetch"
            ) else {
                return nil
            }
            let targetRowID = record.pinnedAt != nil
                ? record.rowID
                : try nextRowIDLocked(currentRowID: record.rowID)
            let stmt = try prepareLocked("UPDATE items SET rowid = ?, created_at = ? WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, targetRowID)
            sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
            try bindText(stmt, index: 3, value: id, context: "promoteOnRestore.id")
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE else {
                throw makeError(context: "promoteOnRestore", code: rc)
            }
            record.rowID = targetRowID
            record.createdAt = now
            return record
        }

        if result != nil {
            refreshAfterMutationLocked()
        }
        return result
    }

    /// 置顶加到置顶段末尾（`pinned_at = now`）；取消置顶清空 `pinned_at` 并提升到历史最顶。
    public func togglePin(id: String, at now: Date = Date()) throws -> TogglePinOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }

        let outcome = try withTransactionLocked { () -> TogglePinOutcome in
            guard var record = try fetchSingleRecordLocked(
                sql: "SELECT \(Self.SELECT_COLUMNS) FROM items WHERE id = ? LIMIT 1;",
                value: id,
                context: "togglePin.fetch"
            ) else {
                return .notFound
            }

            if record.pinnedAt != nil {
                let targetRowID = try nextRowIDLocked(currentRowID: record.rowID)
                let stmt = try prepareLocked("UPDATE items SET rowid = ?, pinned_at = NULL, created_at = ? WHERE id = ?;")
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, targetRowID)
                sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
                try bindText(stmt, index: 3, value: id, context: "unpin.id")
                let rc = sqlite3_step(stmt)
                guard rc == SQLITE_DONE else {
                    throw makeError(context: "unpin", code: rc)
                }
                record.rowID = targetRowID
                record.pinnedAt = nil
                record.createdAt = now
                return .unpinned(record)
            }

            let pinnedCount = try scalarIntLocked(sql: "SELECT COUNT(*) FROM items WHERE pinned_at IS NOT NULL;")
            guard pinnedCount < Self.PIN_LIMIT else {
                return .limitReached
            }

            let stmt = try prepareLocked("UPDATE items SET pinned_at = ? WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
            try bindText(stmt, index: 2, value: id, context: "pin.id")
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE else {
                throw makeError(context: "pin", code: rc)
            }
            record.pinnedAt = now
            return .pinned(record)
        }

        switch outcome {
        case .pinned, .unpinned:
            refreshAfterMutationLocked()
        case .limitReached, .notFound:
            break
        }
        return outcome
    }

    /// 幂等设置固定状态：目标与当前一致时直接返回现有状态且 `didChange == false`，避免冗余清扫或刷新。
    public func setPin(id: String, pinned targetPinned: Bool, at now: Date = Date()) throws -> (outcome: TogglePinOutcome, didChange: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }

        var mutated = false
        let outcome = try withTransactionLocked { () -> TogglePinOutcome in
            guard var record = try fetchSingleRecordLocked(
                sql: "SELECT \(Self.SELECT_COLUMNS) FROM items WHERE id = ? LIMIT 1;",
                value: id,
                context: "setPin.fetch"
            ) else {
                return .notFound
            }

            if (record.pinnedAt != nil) == targetPinned {
                return targetPinned ? .pinned(record) : .unpinned(record)
            }

            if !targetPinned {
                let targetRowID = try nextRowIDLocked(currentRowID: record.rowID)
                let stmt = try prepareLocked("UPDATE items SET rowid = ?, pinned_at = NULL, created_at = ? WHERE id = ?;")
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, targetRowID)
                sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
                try bindText(stmt, index: 3, value: id, context: "setPin.unpin.id")
                let rc = sqlite3_step(stmt)
                guard rc == SQLITE_DONE else {
                    throw makeError(context: "setPin.unpin", code: rc)
                }
                record.rowID = targetRowID
                record.pinnedAt = nil
                record.createdAt = now
                mutated = true
                return .unpinned(record)
            }

            let pinnedCount = try scalarIntLocked(sql: "SELECT COUNT(*) FROM items WHERE pinned_at IS NOT NULL;")
            guard pinnedCount < Self.PIN_LIMIT else {
                return .limitReached
            }

            let stmt = try prepareLocked("UPDATE items SET pinned_at = ? WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
            try bindText(stmt, index: 2, value: id, context: "setPin.pin.id")
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE else {
                throw makeError(context: "setPin.pin", code: rc)
            }
            record.pinnedAt = now
            mutated = true
            return .pinned(record)
        }

        if mutated {
            refreshAfterMutationLocked()
        }
        return (outcome, mutated)
    }

    public func delete(id: String) throws -> DeleteOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }

        let outcome = try withTransactionLocked { () -> DeleteOutcome in
            guard let target = try fetchSingleRecordLocked(
                sql: "SELECT \(Self.SELECT_COLUMNS) FROM items WHERE id = ? LIMIT 1;",
                value: id,
                context: "delete.fetch"
            ) else {
                return DeleteOutcome(deleted: nil, unreferencedImageNames: [], unreferencedColorSwatchNames: [])
            }

            let stmt = try prepareLocked("DELETE FROM items WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            try bindText(stmt, index: 1, value: id, context: "delete.id")
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE else {
                throw makeError(context: "delete", code: rc)
            }

            let imageCandidates = target.kind == .image ? target.imageName.map { [$0] } ?? [] : []
            let unreferencedImages = try filterUnreferencedImagesLocked(imageCandidates)

            var colorCandidates: [(contentKey: String, swatchName: String)] = []
            if target.kind == .text, ClipClassification.parseColor(target.body) != nil {
                colorCandidates.append((target.contentKey, ClipClassification.colorSwatchFileName(for: target.body)))
            }
            let unreferencedSwatches = try filterUnreferencedColorSwatchesLocked(colorCandidates)

            return DeleteOutcome(
                deleted: target,
                unreferencedImageNames: unreferencedImages,
                unreferencedColorSwatchNames: unreferencedSwatches
            )
        }

        if outcome.deleted != nil {
            refreshAfterMutationLocked()
        }
        return outcome
    }

    public func clearUnpinned() throws -> SweepOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw ClipboardDatabaseError.notOpen }

        let outcome = try withTransactionLocked { () -> SweepOutcome in
            let collected = try collectAssetsLocked(
                sql: "SELECT id, kind, image_name, content_key, body FROM items WHERE pinned_at IS NULL;"
            )
            try execLocked("DELETE FROM items WHERE pinned_at IS NULL;")
            let removedCount = Int(sqlite3_changes(db))
            let unreferencedImages = try filterUnreferencedImagesLocked(collected.imageNames)
            let unreferencedSwatches = try filterUnreferencedColorSwatchesLocked(collected.colorCandidates)
            return SweepOutcome(
                removedCount: removedCount,
                unreferencedImageNames: unreferencedImages,
                removedFileIDs: collected.fileIDs,
                unreferencedColorSwatchNames: unreferencedSwatches
            )
        }

        if outcome.removedCount > 0 {
            refreshAfterMutationLocked()
        }
        return outcome
    }

    /// 按过期时间（可选）与未固定条数硬上限执行淘汰，严格保留所有置顶条目。
    public func expireUnpinned(olderThan cutoff: Date?, maxUnpinned: Int = MAX_UNPINNED_ENTRIES) throws -> SweepOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw ClipboardDatabaseError.notOpen }

        let outcome = try withTransactionLocked { () -> SweepOutcome in
            var removedCount = 0
            var candidateImages: [String] = []
            var removedFileIDs: [String] = []
            var colorCandidates: [(contentKey: String, swatchName: String)] = []

            if let cutoff {
                let cutoffValue = cutoff.timeIntervalSince1970
                let collected = try collectAssetsLocked(
                    sql: "SELECT id, kind, image_name, content_key, body FROM items WHERE pinned_at IS NULL AND created_at < ?;",
                    bindDouble: cutoffValue
                )
                candidateImages.append(contentsOf: collected.imageNames)
                removedFileIDs.append(contentsOf: collected.fileIDs)
                colorCandidates.append(contentsOf: collected.colorCandidates)

                let delStmt = try prepareLocked("DELETE FROM items WHERE pinned_at IS NULL AND created_at < ?;")
                defer { sqlite3_finalize(delStmt) }
                sqlite3_bind_double(delStmt, 1, cutoffValue)
                let rc = sqlite3_step(delStmt)
                guard rc == SQLITE_DONE else {
                    throw makeError(context: "expireUnpinned delete", code: rc)
                }
                removedCount += Int(sqlite3_changes(db))
            }

            let capOutcome = try enforceUnpinnedCapInTransactionLocked(maxUnpinned: maxUnpinned)
            removedCount += capOutcome.removedCount
            candidateImages.append(contentsOf: capOutcome.imageNames)
            removedFileIDs.append(contentsOf: capOutcome.fileIDs)
            colorCandidates.append(contentsOf: capOutcome.colorCandidates)

            let unreferencedImages = try filterUnreferencedImagesLocked(candidateImages)
            let unreferencedSwatches = try filterUnreferencedColorSwatchesLocked(colorCandidates)

            return SweepOutcome(
                removedCount: removedCount,
                unreferencedImageNames: unreferencedImages,
                removedFileIDs: removedFileIDs,
                unreferencedColorSwatchNames: unreferencedSwatches
            )
        }

        if outcome.removedCount > 0 {
            refreshAfterMutationLocked()
        }
        return outcome
    }

    public func enforceUnpinnedCap(maxUnpinned: Int = MAX_UNPINNED_ENTRIES) throws -> SweepOutcome {
        try expireUnpinned(olderThan: nil, maxUnpinned: maxUnpinned)
    }

    /// 扫描全库引用集（含内存窗口之外的老记录），供启动孤儿文件清扫使用。
    public func referencedAssets() throws -> ReferencedAssets {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw ClipboardDatabaseError.notOpen }

        var imageNames = Set<String>()
        var thumbnailNames = Set<String>()
        var fileIconNames = Set<String>()
        var colorSwatchNames = Set<String>()

        let stmt = try prepareLocked("SELECT id, kind, image_name, body FROM items;")
        defer { sqlite3_finalize(stmt) }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "referencedAssets", code: rc)
            }
            let id = columnText(stmt, index: 0)
            let rawKind = columnText(stmt, index: 1)
            let imageName = columnOptionalText(stmt, index: 2)
            let body = columnText(stmt, index: 3)

            switch ClipKind(rawValue: rawKind) {
            case .image:
                if let imageName, ClipClassification.isSafeRelativeFileName(imageName) {
                    imageNames.insert(imageName)
                    thumbnailNames.insert(ClipClassification.thumbnailFileName(for: imageName))
                }
            case .file:
                fileIconNames.insert(ClipClassification.fileIconFileName(for: id))
            case .text:
                if ClipClassification.parseColor(body) != nil {
                    colorSwatchNames.insert(ClipClassification.colorSwatchFileName(for: body))
                }
            case nil:
                break
            }
        }

        return ReferencedAssets(
            imageNames: imageNames,
            fileIconNames: fileIconNames,
            colorSwatchNames: colorSwatchNames,
            thumbnailNames: thumbnailNames
        )
    }

    public func hasAnyImageReference(_ imageName: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return try hasAnyImageReferenceLocked(imageName)
    }

    // MARK: - 内部打开、完整性校验与架构初始化

    private func openAndInitializeLocked() throws {
        try rejectSymlinkIfPresent(at: databaseURL.path)
        try rejectSymlinkIfPresent(at: databaseURL.path + "-wal")
        try rejectSymlinkIfPresent(at: databaseURL.path + "-shm")

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(databaseURL.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown sqlite open error"
            if let handle {
                sqlite3_close_v2(handle)
            }
            throw ClipboardDatabaseError.sqliteFailure(context: "sqlite3_open_v2", code: rc, message: message)
        }
        db = opened
        SafeFileStore.tightenPermissions(directory: directory, filesRecursive: false)

        try execLocked("PRAGMA busy_timeout = \(busyTimeoutMS);")
        try runQuickCheckLocked()
        try validateExistingSchemaIfPresentLocked()
        try execLocked("PRAGMA journal_mode = WAL;")
        try execLocked("PRAGMA foreign_keys = ON;")
        try ensureSchemaLocked()
        SafeFileStore.tightenPermissions(directory: directory, filesRecursive: false)
    }

    private func closeLocked() {
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
        pinnedRecords = []
        recentUnpinned = []
        windowFloor = 0
        windowDirty = false
    }

    private func runQuickCheckLocked() throws {
        let stmt = try prepareLocked("PRAGMA quick_check;")
        defer { sqlite3_finalize(stmt) }
        var messages: [String] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "PRAGMA quick_check", code: rc)
            }
            messages.append(columnText(stmt, index: 0))
        }
        guard messages.count == 1, messages[0].lowercased() == "ok" else {
            let detail = messages.isEmpty ? "empty result" : messages.joined(separator: "; ")
            throw ClipboardDatabaseError.integrityCheckFailed(detail: detail)
        }
    }

    /// 对已有数据库核查核心列、FTS5 触发器定义及外部内容表一致性，捕捉 schema 漂移或影子表损坏。
    private func validateExistingSchemaIfPresentLocked() throws {
        let hasItems = try existsLocked(
            sql: "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;",
            value: "items",
            context: "validateSchema.items"
        )
        guard hasItems else { return }

        let colStmt = try prepareLocked("PRAGMA table_info(items);")
        defer { sqlite3_finalize(colStmt) }
        var foundColumns = Set<String>()
        while true {
            let rc = sqlite3_step(colStmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "PRAGMA table_info(items)", code: rc)
            }
            foundColumns.insert(columnText(colStmt, index: 1))
        }
        let missingColumns = Self.REQUIRED_ITEM_COLUMNS.subtracting(foundColumns)
        guard missingColumns.isEmpty else {
            throw ClipboardDatabaseError.integrityCheckFailed(
                detail: "items 表缺少必要列：\(missingColumns.sorted().joined(separator: ", "))"
            )
        }

        let hasFTS = try existsLocked(
            sql: "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;",
            value: "items_fts",
            context: "validateSchema.items_fts"
        )
        guard hasFTS else {
            throw ClipboardDatabaseError.integrityCheckFailed(detail: "缺少 items_fts 虚拟表")
        }

        let trigStmt = try prepareLocked("SELECT name, sql FROM sqlite_master WHERE type = 'trigger';")
        defer { sqlite3_finalize(trigStmt) }
        var foundTriggers: [String: String] = [:]
        while true {
            let rc = sqlite3_step(trigStmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "validateSchema.triggers", code: rc)
            }
            foundTriggers[columnText(trigStmt, index: 0)] = columnOptionalText(trigStmt, index: 1) ?? ""
        }
        let missingTriggers = Self.REQUIRED_TRIGGERS.subtracting(foundTriggers.keys)
        guard missingTriggers.isEmpty else {
            throw ClipboardDatabaseError.integrityCheckFailed(
                detail: "缺少 FTS5 触发器：\(missingTriggers.sorted().joined(separator: ", "))"
            )
        }
        if let updateSQL = foundTriggers["items_au"]?.lowercased(), !updateSQL.contains("old.rowid") {
            throw ClipboardDatabaseError.integrityCheckFailed(detail: "items_au 触发器缺少 rowid 变更同步条件")
        }

        // 直接透传 SQLite 错误码：仅 SQLITE_CORRUPT / SQLITE_NOTADB 触发隔离重建，瞬时或 IO 错误原样上抛。
        try execLocked("INSERT INTO items_fts(items_fts, rank) VALUES('integrity-check', 1);")
    }

    /// 仅明确的文件损坏才允许隔离重建；瞬时/权限/IO 错误一律原样抛出，防止误清空正常数据库。
    private static func isRecoverableCorruption(_ error: Error) -> Bool {
        switch error {
        case ClipboardDatabaseError.integrityCheckFailed:
            return true
        case ClipboardDatabaseError.sqliteFailure(_, let code, _):
            let primaryCode = code & 0xFF
            return primaryCode == SQLITE_CORRUPT || primaryCode == SQLITE_NOTADB
        default:
            return false
        }
    }

    private func ensureSchemaLocked() throws {
        let schemaSQL = """
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS items (
            rowid INTEGER PRIMARY KEY,
            id TEXT UNIQUE NOT NULL,
            kind TEXT NOT NULL CHECK(kind IN ('text', 'image', 'file')),
            title TEXT NOT NULL,
            body TEXT NOT NULL,
            file_paths_json TEXT NOT NULL DEFAULT '[]',
            image_name TEXT,
            content_key TEXT UNIQUE NOT NULL,
            created_at REAL NOT NULL,
            pinned_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_items_pinned ON items(pinned_at) WHERE pinned_at IS NOT NULL;
        CREATE INDEX IF NOT EXISTS idx_items_created ON items(created_at);
        CREATE VIRTUAL TABLE IF NOT EXISTS items_fts USING fts5(
            title,
            body,
            content='items',
            content_rowid='rowid',
            tokenize='trigram'
        );
        CREATE TRIGGER IF NOT EXISTS items_ai AFTER INSERT ON items BEGIN
            INSERT INTO items_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
        END;
        CREATE TRIGGER IF NOT EXISTS items_ad AFTER DELETE ON items BEGIN
            INSERT INTO items_fts(items_fts, rowid, title, body) VALUES ('delete', old.rowid, old.title, old.body);
        END;
        CREATE TRIGGER IF NOT EXISTS items_au AFTER UPDATE ON items
        WHEN old.rowid != new.rowid OR old.title != new.title OR old.body != new.body
        BEGIN
            INSERT INTO items_fts(items_fts, rowid, title, body) VALUES ('delete', old.rowid, old.title, old.body);
            INSERT INTO items_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
        END;
        """
        try execLocked(schemaSQL)
    }

    private func quarantineDatabaseFilesLocked() -> [URL] {
        var backups: [URL] = []
        let targets = [
            databaseURL,
            URL(fileURLWithPath: databaseURL.path + "-wal"),
            URL(fileURLWithPath: databaseURL.path + "-shm")
        ]
        for url in targets {
            if let backup = SafeFileStore.quarantineCorruptFile(at: url) {
                backups.append(backup)
            }
        }
        return backups
    }

    // MARK: - 双分支索引热加载

    private func ensureWindowFreshLocked() throws {
        if windowDirty {
            try reloadWindowLocked()
        }
    }

    private func refreshAfterMutationLocked() {
        mutationRevision &+= 1
        SafeFileStore.tightenPermissions(directory: directory, filesRecursive: false)
        do {
            try reloadWindowLocked()
        } catch {
            windowDirty = true
            SafeFileStore.logError("reloadWindow failed after mutation: \(error.localizedDescription)", tag: Self.LOG_TAG)
        }
    }

    private func reloadWindowLocked() throws {
        // 分支一：全部置顶项按置顶时间升序（先置顶稳在上方）。
        let pinnedSQL = """
        SELECT \(Self.SELECT_COLUMNS)
        FROM items
        WHERE pinned_at IS NOT NULL
        ORDER BY pinned_at ASC, rowid ASC;
        """
        let pinnedStmt = try prepareLocked(pinnedSQL)
        defer { sqlite3_finalize(pinnedStmt) }
        var loadedPinned: [ClipRecord] = []
        while true {
            let rc = sqlite3_step(pinnedStmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "reloadWindow pinned", code: rc)
            }
            loadedPinned.append(try decodeRecord(from: pinnedStmt))
        }

        // 求未置顶热窗口下界 rowid（不足 MEMORY_WINDOW 条时为 0）。
        let floorSQL = "SELECT rowid FROM items WHERE pinned_at IS NULL ORDER BY rowid DESC LIMIT 1 OFFSET ?;"
        let floorStmt = try prepareLocked(floorSQL)
        defer { sqlite3_finalize(floorStmt) }
        sqlite3_bind_int64(floorStmt, 1, Int64(Self.MEMORY_WINDOW - 1))
        let floorRC = sqlite3_step(floorStmt)
        let floor: Int64
        if floorRC == SQLITE_ROW {
            floor = sqlite3_column_int64(floorStmt, 0)
        } else if floorRC == SQLITE_DONE {
            floor = 0
        } else {
            throw makeError(context: "reloadWindow floor", code: floorRC)
        }

        // 分支二：仅加载 `rowid >= windowFloor` 的未置顶记录。
        let recentSQL = """
        SELECT \(Self.SELECT_COLUMNS)
        FROM items
        WHERE pinned_at IS NULL AND rowid >= ?
        ORDER BY rowid DESC;
        """
        let recentStmt = try prepareLocked(recentSQL)
        defer { sqlite3_finalize(recentStmt) }
        sqlite3_bind_int64(recentStmt, 1, floor)
        var loadedRecent: [ClipRecord] = []
        while true {
            let rc = sqlite3_step(recentStmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "reloadWindow recent", code: rc)
            }
            loadedRecent.append(try decodeRecord(from: recentStmt))
        }

        pinnedRecords = loadedPinned
        recentUnpinned = loadedRecent
        windowFloor = floor
        windowDirty = false
    }

    // MARK: - 搜索与过滤实现

    private func scanUnpinnedShortQueryLocked(
        query: String,
        category: ClipDerivedCategory?,
        limit: Int
    ) throws -> [ClipRecord] {
        var results: [ClipRecord] = []
        for record in recentUnpinned {
            if Self.matches(record: record, query: query, category: category) {
                results.append(record)
                if results.count >= limit { return results }
            }
        }
        guard windowFloor > 0 else { return results }
        let older = try scanUnpinnedLocked(
            startCursor: windowFloor,
            query: query,
            category: category,
            limit: limit - results.count
        )
        results.append(contentsOf: older)
        return results
    }

    private func scanUnpinnedLocked(
        startCursor: Int64?,
        query: String,
        category: ClipDerivedCategory?,
        limit: Int
    ) throws -> [ClipRecord] {
        guard limit > 0 else { return [] }
        let physicalKind = category.map(Self.physicalKind(for:))
        var results: [ClipRecord] = []
        var cursor = startCursor
        let batchSize = max(limit * 2, Self.SQL_SCAN_BATCH_SIZE)

        while results.count < limit {
            var conditions = ["pinned_at IS NULL"]
            if physicalKind != nil { conditions.append("kind = ?") }
            if cursor != nil { conditions.append("rowid < ?") }
            let sql = """
            SELECT \(Self.SELECT_COLUMNS)
            FROM items
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY rowid DESC
            LIMIT ?;
            """
            let stmt = try prepareLocked(sql)
            defer { sqlite3_finalize(stmt) }
            var bindIndex: Int32 = 1
            if let physicalKind {
                try bindText(stmt, index: bindIndex, value: physicalKind.rawValue, context: "scanUnpinned.kind")
                bindIndex += 1
            }
            if let cursorValue = cursor {
                sqlite3_bind_int64(stmt, bindIndex, cursorValue)
                bindIndex += 1
            }
            sqlite3_bind_int64(stmt, bindIndex, Int64(batchSize))

            var fetchedCount = 0
            var minRowID: Int64 = .max
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else {
                    throw makeError(context: "scanUnpinned", code: rc)
                }
                let record = try decodeRecord(from: stmt)
                fetchedCount += 1
                minRowID = min(minRowID, record.rowID)
                if Self.matches(record: record, query: query, category: category) {
                    results.append(record)
                    if results.count >= limit { break }
                }
            }
            if fetchedCount < batchSize { break }
            cursor = minRowID
        }

        return results
    }

    private func searchUnpinnedFTSLocked(
        query: String,
        category: ClipDerivedCategory?,
        limit: Int
    ) throws -> [ClipRecord] {
        let phrase = Self.ftsPhraseQuery(query)
        let candidateBudget = category != nil
            ? max(limit * 5, Self.MIN_FTS_CANDIDATE_BUDGET)
            : max(limit + Self.PIN_LIMIT, Self.SQL_SCAN_BATCH_SIZE)

        var results: [ClipRecord] = []
        var cursor: Int64?

        while results.count < limit {
            let candidateRowIDs = try fetchFTSRowIDsLocked(
                phrase: phrase,
                beforeRowID: cursor,
                limit: candidateBudget
            )
            guard !candidateRowIDs.isEmpty else { break }

            let records = try fetchUnpinnedRecordsByRowIDsLocked(
                rowIDs: candidateRowIDs,
                physicalKind: category.map(Self.physicalKind(for:))
            )
            for record in records {
                if let category,
                   ClipClassification.derivedCategory(kind: record.kind, body: record.body) != category {
                    continue
                }
                results.append(record)
                if results.count >= limit { break }
            }

            if candidateRowIDs.count < candidateBudget { break }
            cursor = candidateRowIDs.last
        }

        return results
    }

    private func fetchFTSRowIDsLocked(phrase: String, beforeRowID: Int64?, limit: Int) throws -> [Int64] {
        let sql = beforeRowID != nil
            ? "SELECT rowid FROM items_fts WHERE items_fts MATCH ? AND rowid < ? ORDER BY rowid DESC LIMIT ?;"
            : "SELECT rowid FROM items_fts WHERE items_fts MATCH ? ORDER BY rowid DESC LIMIT ?;"
        let stmt = try prepareLocked(sql)
        defer { sqlite3_finalize(stmt) }
        try bindText(stmt, index: 1, value: phrase, context: "fts.match")
        if let beforeRowID {
            sqlite3_bind_int64(stmt, 2, beforeRowID)
            sqlite3_bind_int64(stmt, 3, Int64(limit))
        } else {
            sqlite3_bind_int64(stmt, 2, Int64(limit))
        }

        var rowIDs: [Int64] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "fetchFTSRowIDs", code: rc)
            }
            rowIDs.append(sqlite3_column_int64(stmt, 0))
        }
        return rowIDs
    }

    private func fetchUnpinnedRecordsByRowIDsLocked(rowIDs: [Int64], physicalKind: ClipKind?) throws -> [ClipRecord] {
        guard !rowIDs.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: rowIDs.count).joined(separator: ",")
        let kindClause = physicalKind != nil ? " AND kind = ?" : ""
        let sql = """
        SELECT \(Self.SELECT_COLUMNS)
        FROM items
        WHERE rowid IN (\(placeholders)) AND pinned_at IS NULL\(kindClause)
        ORDER BY rowid DESC;
        """
        let stmt = try prepareLocked(sql)
        defer { sqlite3_finalize(stmt) }
        for (offset, rowID) in rowIDs.enumerated() {
            sqlite3_bind_int64(stmt, Int32(offset + 1), rowID)
        }
        if let physicalKind {
            try bindText(stmt, index: Int32(rowIDs.count + 1), value: physicalKind.rawValue, context: "fts.kind")
        }

        var records: [ClipRecord] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "fetchUnpinnedRecordsByRowIDs", code: rc)
            }
            records.append(try decodeRecord(from: stmt))
        }
        return records
    }

    private static func ftsPhraseQuery(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func matches(record: ClipRecord, query: String, category: ClipDerivedCategory?) -> Bool {
        if let category,
           ClipClassification.derivedCategory(kind: record.kind, body: record.body) != category {
            return false
        }
        guard !query.isEmpty else { return true }
        return record.title.range(of: query, options: [.caseInsensitive]) != nil
            || record.body.range(of: query, options: [.caseInsensitive]) != nil
    }

    private static func physicalKind(for category: ClipDerivedCategory) -> ClipKind {
        switch category {
        case .text, .link, .color:
            return .text
        case .image:
            return .image
        case .file:
            return .file
        }
    }

    // MARK: - 事务与引用辅助

    private func withTransactionLocked<T>(_ body: () throws -> T) throws -> T {
        try execLocked("BEGIN IMMEDIATE;")
        var committed = false
        defer {
            if !committed {
                rollbackLocked()
            }
        }
        let result = try body()
        try execLocked("COMMIT;")
        committed = true
        return result
    }

    private struct CollectedAssets {
        var imageNames: [String] = []
        var fileIDs: [String] = []
        var colorCandidates: [(contentKey: String, swatchName: String)] = []
    }

    private func enforceUnpinnedCapInTransactionLocked(
        maxUnpinned: Int
    ) throws -> (removedCount: Int, imageNames: [String], fileIDs: [String], colorCandidates: [(contentKey: String, swatchName: String)]) {
        guard let db else { throw ClipboardDatabaseError.notOpen }
        let safeCap = max(0, maxUnpinned)
        let unpinnedCount = try scalarIntLocked(sql: "SELECT COUNT(*) FROM items WHERE pinned_at IS NULL;")
        let overflow = unpinnedCount - safeCap
        guard overflow > 0 else { return (0, [], [], []) }

        let selectSQL = """
        SELECT rowid, id, kind, image_name, content_key, body
        FROM items
        WHERE pinned_at IS NULL
        ORDER BY created_at ASC, rowid ASC
        LIMIT ?;
        """
        let stmt = try prepareLocked(selectSQL)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(overflow))

        var doomedRowIDs: [Int64] = []
        var collected = CollectedAssets()
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "enforceUnpinnedCap select", code: rc)
            }
            doomedRowIDs.append(sqlite3_column_int64(stmt, 0))
            let id = columnText(stmt, index: 1)
            let kind = ClipKind(rawValue: columnText(stmt, index: 2))
            let imageName = columnOptionalText(stmt, index: 3)
            let contentKey = columnText(stmt, index: 4)
            let body = columnText(stmt, index: 5)
            recordCollectedAsset(id: id, kind: kind, imageName: imageName, contentKey: contentKey, body: body, into: &collected)
        }
        guard !doomedRowIDs.isEmpty else { return (0, [], [], []) }

        let delStmt = try prepareLocked("DELETE FROM items WHERE rowid = ? AND pinned_at IS NULL;")
        defer { sqlite3_finalize(delStmt) }
        var removedCount = 0
        for rowID in doomedRowIDs {
            sqlite3_reset(delStmt)
            sqlite3_clear_bindings(delStmt)
            sqlite3_bind_int64(delStmt, 1, rowID)
            let rc = sqlite3_step(delStmt)
            guard rc == SQLITE_DONE else {
                throw makeError(context: "enforceUnpinnedCap delete", code: rc)
            }
            removedCount += Int(sqlite3_changes(db))
        }
        return (removedCount, collected.imageNames, collected.fileIDs, collected.colorCandidates)
    }

    private func collectAssetsLocked(sql: String, bindDouble: Double? = nil) throws -> CollectedAssets {
        let stmt = try prepareLocked(sql)
        defer { sqlite3_finalize(stmt) }
        if let bindDouble {
            sqlite3_bind_double(stmt, 1, bindDouble)
        }
        var collected = CollectedAssets()
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw makeError(context: "collectAssets", code: rc)
            }
            let id = columnText(stmt, index: 0)
            let kind = ClipKind(rawValue: columnText(stmt, index: 1))
            let imageName = columnOptionalText(stmt, index: 2)
            let contentKey = columnText(stmt, index: 3)
            let body = columnText(stmt, index: 4)
            recordCollectedAsset(id: id, kind: kind, imageName: imageName, contentKey: contentKey, body: body, into: &collected)
        }
        return collected
    }

    private func recordCollectedAsset(
        id: String,
        kind: ClipKind?,
        imageName: String?,
        contentKey: String,
        body: String,
        into collected: inout CollectedAssets
    ) {
        switch kind {
        case .image:
            if let imageName {
                collected.imageNames.append(imageName)
            }
        case .file:
            collected.fileIDs.append(id)
        case .text:
            if ClipClassification.parseColor(body) != nil {
                collected.colorCandidates.append((contentKey, ClipClassification.colorSwatchFileName(for: body)))
            }
        case nil:
            break
        }
    }

    private func filterUnreferencedImagesLocked(_ names: [String]) throws -> [String] {
        var unique = Set<String>()
        var unreferenced: [String] = []
        for name in names where ClipClassification.isSafeRelativeFileName(name) {
            guard unique.insert(name).inserted else { continue }
            if try !hasAnyImageReferenceLocked(name) {
                unreferenced.append(name)
            }
        }
        return unreferenced
    }

    private func filterUnreferencedColorSwatchesLocked(
        _ candidates: [(contentKey: String, swatchName: String)]
    ) throws -> [String] {
        var unique = Set<String>()
        var unreferenced: [String] = []
        for candidate in candidates {
            guard unique.insert(candidate.swatchName).inserted else { continue }
            let stillReferenced = try existsLocked(
                sql: "SELECT 1 FROM items WHERE kind = 'text' AND content_key = ? LIMIT 1;",
                value: candidate.contentKey,
                context: "filterUnreferencedColorSwatches"
            )
            if !stillReferenced {
                unreferenced.append(candidate.swatchName)
            }
        }
        return unreferenced
    }

    private func hasAnyImageReferenceLocked(_ imageName: String) throws -> Bool {
        try existsLocked(
            sql: "SELECT 1 FROM items WHERE kind = 'image' AND image_name = ? LIMIT 1;",
            value: imageName,
            context: "hasAnyImageReference"
        )
    }

    private func hasIDConflictLocked(stmt: OpaquePointer, id: String, contentKey: String) throws -> Bool {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
        try bindText(stmt, index: 1, value: id, context: "idConflict.id")
        try bindText(stmt, index: 2, value: contentKey, context: "idConflict.contentKey")
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW { return true }
        if rc == SQLITE_DONE { return false }
        throw makeError(context: "hasIDConflict", code: rc)
    }

    private func fetchSingleRecordLocked(sql: String, value: String, context: String) throws -> ClipRecord? {
        let stmt = try prepareLocked(sql)
        defer { sqlite3_finalize(stmt) }
        try bindText(stmt, index: 1, value: value, context: context)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE { return nil }
        guard rc == SQLITE_ROW else {
            throw makeError(context: context, code: rc)
        }
        return try decodeRecord(from: stmt)
    }

    private func latestRecordLocked() throws -> ClipRecord? {
        let stmt = try prepareLocked("SELECT \(Self.SELECT_COLUMNS) FROM items ORDER BY created_at DESC, rowid DESC LIMIT 1;")
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE { return nil }
        guard rc == SQLITE_ROW else {
            throw makeError(context: "latestRecord", code: rc)
        }
        return try decodeRecord(from: stmt)
    }

    private func existsLocked(sql: String, value: String, context: String) throws -> Bool {
        let stmt = try prepareLocked(sql)
        defer { sqlite3_finalize(stmt) }
        try bindText(stmt, index: 1, value: value, context: context)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW { return true }
        if rc == SQLITE_DONE { return false }
        throw makeError(context: context, code: rc)
    }

    private func nextRowIDLocked(currentRowID: Int64) throws -> Int64 {
        let maxRowID = try maxRowIDLocked()
        guard currentRowID < maxRowID else { return currentRowID }
        guard maxRowID < Int64.max else {
            throw ClipboardDatabaseError.invalidData(context: "rowid 已达 Int64 上限，拒绝溢出提升")
        }
        return maxRowID + 1
    }

    private func maxRowIDLocked() throws -> Int64 {
        let stmt = try prepareLocked("SELECT COALESCE(MAX(rowid), 0) FROM items;")
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_ROW else {
            throw makeError(context: "maxRowID", code: rc)
        }
        return sqlite3_column_int64(stmt, 0)
    }

    private func readMetaLocked(key: String) throws -> String? {
        let stmt = try prepareLocked("SELECT value FROM meta WHERE key = ? LIMIT 1;")
        defer { sqlite3_finalize(stmt) }
        try bindText(stmt, index: 1, value: key, context: "readMeta")
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE { return nil }
        guard rc == SQLITE_ROW else {
            throw makeError(context: "readMeta", code: rc)
        }
        return columnOptionalText(stmt, index: 0)
    }

    private func writeMetaLocked(key: String, value: String) throws {
        let stmt = try prepareLocked("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?);")
        defer { sqlite3_finalize(stmt) }
        try bindText(stmt, index: 1, value: key, context: "writeMeta.key")
        try bindText(stmt, index: 2, value: value, context: "writeMeta.value")
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw makeError(context: "writeMeta", code: rc)
        }
    }

    // MARK: - SQLite 原语封装

    private func execLocked(_ sql: String) throws {
        guard let db else { throw ClipboardDatabaseError.notOpen }
        var errorPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errorPtr)
        if rc != SQLITE_OK {
            let message = errorPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errorPtr {
                sqlite3_free(errorPtr)
            }
            throw ClipboardDatabaseError.sqliteFailure(context: sql, code: rc, message: message)
        }
    }

    private func rollbackLocked() {
        guard let db else { return }
        var errorPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, "ROLLBACK;", nil, nil, &errorPtr)
        if rc != SQLITE_OK {
            let message = errorPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errorPtr {
                sqlite3_free(errorPtr)
            }
            SafeFileStore.logError("rollback failed (code=\(rc)): \(message)", tag: Self.LOG_TAG)
        }
    }

    private func prepareLocked(_ sql: String) throws -> OpaquePointer {
        guard let db else { throw ClipboardDatabaseError.notOpen }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let prepared = stmt else {
            throw makeError(context: "prepare(\(sql))", code: rc)
        }
        return prepared
    }

    private func scalarIntLocked(sql: String) throws -> Int {
        let stmt = try prepareLocked(sql)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_ROW else {
            throw makeError(context: "scalarInt(\(sql))", code: rc)
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String, context: String) throws {
        let utf8 = Array(value.utf8)
        let rc: Int32
        if utf8.isEmpty {
            rc = sqlite3_bind_text(stmt, index, "", 0, SQLITE_TRANSIENT)
        } else {
            rc = utf8.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: CChar.self).baseAddress else {
                    return sqlite3_bind_text(stmt, index, "", 0, SQLITE_TRANSIENT)
                }
                return sqlite3_bind_text(stmt, index, base, Int32(raw.count), SQLITE_TRANSIENT)
            }
        }
        guard rc == SQLITE_OK else {
            throw makeError(context: "bindText(\(context))", code: rc)
        }
    }

    private func columnText(_ stmt: OpaquePointer, index: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, index) else { return "" }
        let byteCount = Int(sqlite3_column_bytes(stmt, index))
        guard byteCount > 0 else { return "" }
        return String(decoding: UnsafeBufferPointer(start: ptr, count: byteCount), as: UTF8.self)
    }

    private func columnOptionalText(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return columnText(stmt, index: index)
    }

    private func decodeRecord(from stmt: OpaquePointer) throws -> ClipRecord {
        let rowID = sqlite3_column_int64(stmt, 0)
        let id = columnText(stmt, index: 1)
        let rawKind = columnText(stmt, index: 2)
        guard let kind = ClipKind(rawValue: rawKind) else {
            throw ClipboardDatabaseError.invalidData(context: "未知记录类型：\(rawKind)（id=\(id)）")
        }
        let title = columnText(stmt, index: 3)
        let body = columnText(stmt, index: 4)
        let pathsJSON = columnText(stmt, index: 5)
        let filePaths: [String]
        if pathsJSON.isEmpty || pathsJSON == "[]" {
            filePaths = []
        } else {
            filePaths = try jsonDecoder.decode([String].self, from: Data(pathsJSON.utf8))
        }
        let imageName = columnOptionalText(stmt, index: 6)
        let contentKey = columnText(stmt, index: 7)
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
        let pinnedAt: Date? = sqlite3_column_type(stmt, 9) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
        return ClipRecord(
            rowID: rowID,
            id: id,
            kind: kind,
            title: title,
            body: body,
            filePaths: filePaths,
            imageName: imageName,
            contentKey: contentKey,
            createdAt: createdAt,
            pinnedAt: pinnedAt
        )
    }

    private func makeError(context: String, code: Int32) -> ClipboardDatabaseError {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "database handle is nil"
        return .sqliteFailure(context: context, code: code, message: message)
    }

    // MARK: - 符号链接防护与旧版逐条容错迁移

    private func rejectSymlinkIfPresent(at path: String) throws {
        var info = stat()
        if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK {
            throw ClipboardDatabaseError.symlinkDetected(path: path)
        }
    }

    private func renameLegacyHistoryOnceLocked() -> String? {
        do {
            if try readMetaLocked(key: Self.META_RENAME_WARNED_KEY) == "1" {
                return nil
            }
        } catch {
            SafeFileStore.logError("failed to read rename warned flag: \(error.localizedDescription)", tag: Self.LOG_TAG)
        }

        if renameatx_np(AT_FDCWD, historyFileURL.path, AT_FDCWD, migratedHistoryURL.path, UInt32(RENAME_EXCL)) == 0 {
            return nil
        }
        let err = errno
        if err == EEXIST {
            do {
                try writeMetaLocked(key: Self.META_RENAME_WARNED_KEY, value: "1")
            } catch {
                SafeFileStore.logError("failed to persist rename warned flag: \(error.localizedDescription)", tag: Self.LOG_TAG)
            }
            let message = "旧记录迁移完成，但 \(migratedHistoryURL.lastPathComponent) 已存在，已保留双方文件供回退"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            return message
        }
        let message = "旧记录迁移完成，但重命名 \(historyFileURL.lastPathComponent) 失败：\(String(cString: strerror(err)))"
        SafeFileStore.logError(message, tag: Self.LOG_TAG)
        return message
    }

    private func parseLegacyEntry(_ rawItem: Any) -> PendingMigrationEntry? {
        guard let dict = rawItem as? [String: Any],
              let id = dict["id"] as? String, !id.isEmpty,
              let contentKey = dict["contentKey"] as? String, !contentKey.isEmpty,
              let rawKind = dict["kind"] as? String,
              let title = dict["title"] as? String else {
            return nil
        }

        let mappedKind: ClipKind
        var imageName: String?
        switch rawKind {
        case "text":
            mappedKind = .text
        case "files":
            mappedKind = .file
            imageName = nil
        case "image":
            mappedKind = .image
            guard let rawPath = dict["imageFile"] as? String else { return nil }
            let candidateName = (rawPath as NSString).lastPathComponent
            guard ClipClassification.isSafeRelativeFileName(candidateName),
                  SafeFileStore.isRegularFileNoFollow(at: imagesDirectory.appendingPathComponent(candidateName).path) else {
                return nil
            }
            imageName = candidateName
        default:
            return nil
        }

        let body = dict["body"] as? String ?? ""
        let filePaths: [String]
        if mappedKind == .file, let rawPaths = dict["filePaths"] as? [Any] {
            filePaths = rawPaths.compactMap { $0 as? String }
        } else {
            filePaths = []
        }
        let pinned = dict["pinned"] as? Bool ?? false
        let createdAt = Self.parseLegacyReferenceDate(dict["createdAt"]) ?? Date()
        let pinnedAt: Date? = pinned ? (Self.parseLegacyReferenceDate(dict["pinnedAt"]) ?? createdAt) : nil

        return PendingMigrationEntry(
            id: id,
            kind: mappedKind,
            title: title,
            body: body,
            filePaths: filePaths,
            imageName: imageName,
            contentKey: contentKey,
            createdAt: createdAt,
            pinnedAt: pinnedAt
        )
    }

    private static func parseLegacyReferenceDate(_ raw: Any?) -> Date? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let seconds = number.doubleValue
        guard seconds.isFinite else { return nil }
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    private func shouldReplaceMigrationEntry(existing: PendingMigrationEntry, candidate: PendingMigrationEntry) -> Bool {
        let existingPinned = existing.pinnedAt != nil
        let candidatePinned = candidate.pinnedAt != nil
        if existingPinned != candidatePinned {
            return candidatePinned
        }
        if candidate.createdAt != existing.createdAt {
            return candidate.createdAt > existing.createdAt
        }
        return candidate.id > existing.id
    }

    private struct PendingMigrationEntry {
        var id: String
        var kind: ClipKind
        var title: String
        var body: String
        var filePaths: [String]
        var imageName: String?
        var contentKey: String
        var createdAt: Date
        var pinnedAt: Date?
    }
}
