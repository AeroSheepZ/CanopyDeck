import Darwin
import Foundation

/// 安全文件读取失败原因，供调用方区分缺失、超限、软链/非普通文件与瞬时 IO 错误。
public enum SafeFileReadFailure: Error, LocalizedError, Sendable, Equatable {
    case notFound
    case tooLarge(actualBytes: Int, maxBytes: Int)
    case symlinkOrNotRegular
    case ioFailed(errno: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .notFound:
            return "文件不存在"
        case .tooLarge(let actualBytes, let maxBytes):
            return "文件大小超出上限（\(actualBytes) > \(maxBytes) 字节）"
        case .symlinkOrNotRegular:
            return "目标或祖先路径包含符号链接，或目标不是普通文件"
        case .ioFailed(let code, let message):
            return "读取失败（errno=\(code)）：\(message)"
        }
    }
}

/// 安全文件存储操作失败时抛出的上下文错误。
public enum SafeFileStoreError: Error, LocalizedError, Sendable, Equatable {
    case invalidPath(path: String, reason: String)
    case symlinkDetected(path: String)
    case notDirectory(path: String)
    case directoryCreationFailed(path: String, reason: String)
    case permissionUpdateFailed(path: String, mode: mode_t, reason: String)
    case backupExclusionFailed(path: String, reason: String)
    case writeFailed(path: String, reason: String)
    case renameFailed(from: String, to: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath(let path, let reason):
            return "路径无效（\(path)）：\(reason)"
        case .symlinkDetected(let path):
            return "拒绝访问符号链接：\(path)"
        case .notDirectory(let path):
            return "路径不是目录：\(path)"
        case .directoryCreationFailed(let path, let reason):
            return "无法创建目录（\(path)）：\(reason)"
        case .permissionUpdateFailed(let path, let mode, let reason):
            return "无法设置权限 \(String(mode, radix: 8))（\(path)）：\(reason)"
        case .backupExclusionFailed(let path, let reason):
            return "无法设置备份排除标记（\(path)）：\(reason)"
        case .writeFailed(let path, let reason):
            return "无法写入文件（\(path)）：\(reason)"
        case .renameFailed(let from, let to, let reason):
            return "无法原子替换文件（\(from) -> \(to)）：\(reason)"
        }
    }
}

/// 全仓共用的安全文件存储底座，统一权限收紧、符号链接防护、有界读取、原子落盘与损坏文件隔离。
public enum SafeFileStore {
    public static let DIR_MODE: mode_t = 0o700
    public static let FILE_MODE: mode_t = 0o600
    public static let MAX_CORRUPT_BACKUPS = 3

    private static let READ_CHUNK_BYTES = 16_384
    private static let MAX_CORRUPT_COLLISION_ATTEMPTS = 1_000
    private static let CORRUPT_MARKER = ".corrupt-"
    private static let CORRUPT_TIMESTAMP_LENGTH = 15
    private static let MIN_BACKUP_YEAR = 1970
    private static let MAX_BACKUP_YEAR = 2100
    private static let SYSTEM_ROOT_SYMLINKS: [(alias: String, relativeTarget: String, absoluteTarget: String)] = [
        ("/var", "private/var", "/private/var"),
        ("/tmp", "private/tmp", "/private/tmp"),
        ("/etc", "private/etc", "/private/etc")
    ]

    /// 逐级校验非符号链接、创建目标目录并强制收紧为 `0o700`；可选设置 Time Machine 排除标记。
    public static func ensureDirectory(_ url: URL, excludeFromBackup: Bool = false) throws {
        let resolvedPath = try normalizedAbsolutePath(for: url)
        guard resolvedPath != "/" else {
            throw SafeFileStoreError.invalidPath(path: url.path, reason: "拒绝修改根目录")
        }

        let components = resolvedPath.split(separator: "/").map(String.init)
        var current = ""
        for component in components {
            current += "/" + component
            var statBuf = stat()
            if lstat(current, &statBuf) == 0 {
                let fileType = statBuf.st_mode & S_IFMT
                if fileType == S_IFLNK {
                    throw SafeFileStoreError.symlinkDetected(path: current)
                }
                if fileType != S_IFDIR {
                    throw SafeFileStoreError.notDirectory(path: current)
                }
                if current == resolvedPath {
                    try fchmodDirectory(at: current, mode: DIR_MODE)
                }
                continue
            }

            if errno != ENOENT {
                throw SafeFileStoreError.directoryCreationFailed(path: current, reason: posixMessage(errno))
            }

            if Darwin.mkdir(current, DIR_MODE) != 0 {
                let err = errno
                if err == EEXIST {
                    if lstat(current, &statBuf) != 0 {
                        throw SafeFileStoreError.directoryCreationFailed(path: current, reason: posixMessage(errno))
                    }
                    let fileType = statBuf.st_mode & S_IFMT
                    if fileType == S_IFLNK {
                        throw SafeFileStoreError.symlinkDetected(path: current)
                    }
                    if fileType != S_IFDIR {
                        throw SafeFileStoreError.notDirectory(path: current)
                    }
                } else {
                    throw SafeFileStoreError.directoryCreationFailed(path: current, reason: posixMessage(err))
                }
            }
            try fchmodDirectory(at: current, mode: DIR_MODE)
        }

        if excludeFromBackup {
            try setExcludedFromBackup(URL(fileURLWithPath: resolvedPath, isDirectory: true), excluded: true)
        }
    }

    /// 尽力将存量自有目录收紧到 `0o700`、常规文件收紧到 `0o600`；跳过符号链接并将失败记录到 stderr。
    public static func tightenPermissions(directory: URL, filesRecursive: Bool = false) {
        let resolvedPath: String
        do {
            resolvedPath = try normalizedAbsolutePath(for: directory)
            guard resolvedPath != "/" else {
                logError("refused to tighten root directory")
                return
            }
            let parentPath = (resolvedPath as NSString).deletingLastPathComponent
            try verifyDirectoryChain(parentPath)
        } catch {
            logError("invalid directory for permission tightening: \(error.localizedDescription)")
            return
        }

        var statBuf = stat()
        if lstat(resolvedPath, &statBuf) != 0 {
            if errno != ENOENT {
                logError("lstat failed for \(resolvedPath): \(posixMessage(errno))")
            }
            return
        }
        let fileType = statBuf.st_mode & S_IFMT
        if fileType == S_IFLNK {
            logError("skipped symlink directory: \(resolvedPath)")
            return
        }
        guard fileType == S_IFDIR else {
            logError("skipped non-directory: \(resolvedPath)")
            return
        }

        // 使用相对路径栈锚定 rootFD，逐段 openat(O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)，
        // 避免遍历期间祖先/中间目录被替换成符号链接，且任意深度最多打开 1 个 DIR*。
        let ownerUID = geteuid()
        let rootFD = Darwin.open(resolvedPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rootFD >= 0 else {
            logError("failed to open directory \(resolvedPath) for tightening: \(posixMessage(errno))")
            return
        }
        defer { _ = Darwin.close(rootFD) }

        var pendingRelativePaths: [[String]] = [[]]
        while let relativeComponents = pendingRelativePaths.popLast() {
            let childRelativePaths = tightenSingleDirectory(
                rootFD: rootFD,
                rootPath: resolvedPath,
                relativeComponents: relativeComponents,
                filesRecursive: filesRecursive,
                ownerUID: ownerUID
            )
            if filesRecursive {
                pendingRelativePaths.append(contentsOf: childRelativePaths)
            }
        }
    }

    /// 设置或清除指定目录/文件的 Time Machine 排除标记，校验祖先目录与目标均非符号链接。
    public static func setExcludedFromBackup(_ url: URL, excluded: Bool = true) throws {
        let resolvedPath = try normalizedAbsolutePath(for: url)
        if resolvedPath != "/" {
            let parentPath = (resolvedPath as NSString).deletingLastPathComponent
            try verifyDirectoryChain(parentPath)
        }
        var statBuf = stat()
        guard lstat(resolvedPath, &statBuf) == 0 else {
            throw SafeFileStoreError.backupExclusionFailed(path: url.path, reason: posixMessage(errno))
        }
        let fileType = statBuf.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw SafeFileStoreError.symlinkDetected(path: url.path)
        }

        var targetURL = URL(fileURLWithPath: resolvedPath, isDirectory: fileType == S_IFDIR)
        do {
            if let current = try targetURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup,
               current == excluded {
                return
            }
        } catch {
            logError("failed to read backup exclusion state for \(url.path): \(error)")
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        do {
            try targetURL.setResourceValues(values)
        } catch {
            throw SafeFileStoreError.backupExclusionFailed(path: url.path, reason: String(describing: error))
        }
    }

    /// 校验路径与祖先链非符号链接，返回目标是否为普通文件。
    public static func isRegularFileNoFollow(at path: String) -> Bool {
        guard !path.isEmpty, path.hasPrefix("/"), !path.contains("\0") else { return false }
        let resolvedPath: String
        do {
            resolvedPath = try normalizedAbsolutePath(for: URL(fileURLWithPath: path))
            guard resolvedPath != "/" else { return false }
            let parentPath = (resolvedPath as NSString).deletingLastPathComponent
            try verifyDirectoryChain(parentPath)
        } catch {
            return false
        }
        var info = stat()
        return lstat(resolvedPath, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// 仅读取常规文件（拒绝祖先与目标符号链接及 FIFO/设备文件），强制字节上限并区分失败原因。
    public static func readRegularFile(at path: String, maxBytes: Int) -> Result<Data, SafeFileReadFailure> {
        guard !path.isEmpty, path.hasPrefix("/"), !path.contains("\0") else {
            return .failure(.ioFailed(errno: EINVAL, message: "路径为空、非绝对路径或包含非法空字节"))
        }
        guard maxBytes >= 0 else {
            return .failure(.ioFailed(errno: EINVAL, message: "maxBytes 不能为负数"))
        }
        let resolvedPath: String
        do {
            resolvedPath = try normalizedAbsolutePath(for: URL(fileURLWithPath: path))
        } catch {
            return .failure(.ioFailed(errno: EINVAL, message: error.localizedDescription))
        }
        guard resolvedPath != "/" else {
            return .failure(.symlinkOrNotRegular)
        }
        let parentPath = (resolvedPath as NSString).deletingLastPathComponent
        if let failure = verifyDirectoryChainForRead(parentPath) {
            return .failure(failure)
        }

        let fd = Darwin.open(resolvedPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            let err = errno
            if err == ENOENT {
                return .failure(.notFound)
            }
            if err == ELOOP || err == EISDIR {
                return .failure(.symlinkOrNotRegular)
            }
            return .failure(.ioFailed(errno: err, message: posixMessage(err)))
        }
        defer { _ = Darwin.close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0 else {
            let err = errno
            return .failure(.ioFailed(errno: err, message: posixMessage(err)))
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            return .failure(.symlinkOrNotRegular)
        }
        guard info.st_size >= 0 else {
            return .failure(.ioFailed(errno: EINVAL, message: "文件大小为负数"))
        }
        if info.st_size > off_t(maxBytes) {
            return .failure(.tooLarge(actualBytes: Int(clamping: info.st_size), maxBytes: maxBytes))
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: READ_CHUNK_BYTES)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 {
                let err = errno
                if err == EINTR { continue }
                return .failure(.ioFailed(errno: err, message: posixMessage(err)))
            }
            if count == 0 { break }
            if count > maxBytes - data.count {
                let (sum, overflow) = data.count.addingReportingOverflow(count)
                return .failure(.tooLarge(actualBytes: overflow ? Int.max : sum, maxBytes: maxBytes))
            }
            data.append(contentsOf: buffer[0..<count])
        }
        return .success(data)
    }

    /// 读取常规文件数据的便捷薄封装；失败时返回 `nil`。
    public static func readRegularFileData(at path: String, maxBytes: Int) -> Data? {
        switch readRegularFile(at: path, maxBytes: maxBytes) {
        case .success(let data):
            return data
        case .failure:
            return nil
        }
    }

    /// 校验父目录与目标非符号链接后，以锚定目录的独占临时文件 + `fchmod` + `fsync` + `close` + `renameat` + 目录 `fsync` 原子落盘。
    public static func writeAtomic(_ data: Data, to destination: URL, mode: mode_t = FILE_MODE) throws {
        let resolvedPath = try normalizedAbsolutePath(for: destination)
        guard resolvedPath != "/" else {
            throw SafeFileStoreError.invalidPath(path: destination.path, reason: "目标路径不能为根目录")
        }
        let parentPath = (resolvedPath as NSString).deletingLastPathComponent
        let fileName = (resolvedPath as NSString).lastPathComponent
        guard !parentPath.isEmpty, !fileName.isEmpty, fileName != "." && fileName != ".." else {
            throw SafeFileStoreError.invalidPath(path: destination.path, reason: "目标文件名无效")
        }

        try verifyDirectoryChain(parentPath)

        let parentFD = Darwin.open(parentPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parentFD >= 0 else {
            let err = errno
            if err == ELOOP {
                throw SafeFileStoreError.symlinkDetected(path: parentPath)
            }
            throw SafeFileStoreError.notDirectory(path: parentPath)
        }
        defer { _ = Darwin.close(parentFD) }

        var destStat = stat()
        if fstatat(parentFD, fileName, &destStat, AT_SYMLINK_NOFOLLOW) == 0 {
            let fileType = destStat.st_mode & S_IFMT
            if fileType == S_IFLNK {
                throw SafeFileStoreError.symlinkDetected(path: destination.path)
            }
            if fileType != S_IFREG {
                throw SafeFileStoreError.invalidPath(path: destination.path, reason: "目标不是普通文件")
            }
        } else if errno != ENOENT {
            throw SafeFileStoreError.writeFailed(path: destination.path, reason: posixMessage(errno))
        }

        let tempName = fileName + ".\(getpid()).\(UUID().uuidString.prefix(8)).tmp"
        let tempPath = (parentPath as NSString).appendingPathComponent(tempName)
        let fd = openat(parentFD, tempName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP {
                throw SafeFileStoreError.symlinkDetected(path: tempPath)
            }
            if err == EEXIST {
                var existingStat = stat()
                if fstatat(parentFD, tempName, &existingStat, AT_SYMLINK_NOFOLLOW) == 0,
                   (existingStat.st_mode & S_IFMT) == S_IFLNK {
                    throw SafeFileStoreError.symlinkDetected(path: tempPath)
                }
                throw SafeFileStoreError.writeFailed(path: tempPath, reason: "临时文件已存在")
            }
            throw SafeFileStoreError.writeFailed(path: tempPath, reason: "open 失败：\(posixMessage(err))")
        }

        do {
            try writeAll(data, to: fd, path: tempPath)
        } catch {
            _ = Darwin.close(fd)
            _ = unlinkat(parentFD, tempName, 0)
            throw error
        }

        if Darwin.fchmod(fd, mode) != 0 {
            let err = errno
            _ = Darwin.close(fd)
            _ = unlinkat(parentFD, tempName, 0)
            throw SafeFileStoreError.permissionUpdateFailed(path: tempPath, mode: mode, reason: posixMessage(err))
        }

        if Darwin.fsync(fd) != 0 {
            let err = errno
            _ = Darwin.close(fd)
            _ = unlinkat(parentFD, tempName, 0)
            throw SafeFileStoreError.writeFailed(path: tempPath, reason: "fsync 失败：\(posixMessage(err))")
        }

        if Darwin.close(fd) != 0 {
            let err = errno
            _ = unlinkat(parentFD, tempName, 0)
            throw SafeFileStoreError.writeFailed(path: tempPath, reason: "close 失败：\(posixMessage(err))")
        }

        if Darwin.renameat(parentFD, tempName, parentFD, fileName) != 0 {
            let err = errno
            _ = unlinkat(parentFD, tempName, 0)
            throw SafeFileStoreError.renameFailed(from: tempPath, to: resolvedPath, reason: posixMessage(err))
        }

        if Darwin.fsync(parentFD) != 0 {
            throw SafeFileStoreError.writeFailed(path: resolvedPath, reason: "目录 fsync 失败：\(posixMessage(errno))")
        }
    }

    /// 若目标存在且为普通文件，在单次目录扫描下锚定 `dirFD` 无覆盖隔离为 `<name>.corrupt-<yyyyMMdd-HHmmss>`，
    /// 并调用 `backupsToPrune(..., protecting: backupName, ...)` 清理旧备份，绝不误删刚创建的备份。
    @discardableResult
    public static func quarantineCorruptFile(at url: URL, maxBackups: Int = MAX_CORRUPT_BACKUPS) -> URL? {
        let resolvedPath: String
        do {
            resolvedPath = try normalizedAbsolutePath(for: url)
            guard resolvedPath != "/" else { return nil }
            let parentPath = (resolvedPath as NSString).deletingLastPathComponent
            try verifyDirectoryChain(parentPath)
        } catch {
            logError("refused corrupt quarantine for \(url.path): \(error.localizedDescription)")
            return nil
        }

        let parentPath = (resolvedPath as NSString).deletingLastPathComponent
        let baseName = (resolvedPath as NSString).lastPathComponent
        let dirFD = Darwin.open(parentPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else {
            logError("failed to open parent directory \(parentPath) for quarantine: \(posixMessage(errno))")
            return nil
        }

        var statBuf = stat()
        guard fstatat(dirFD, baseName, &statBuf, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno != ENOENT {
                logError("fstatat failed before quarantine for \(resolvedPath): \(posixMessage(errno))")
            }
            _ = Darwin.close(dirFD)
            return nil
        }
        guard (statBuf.st_mode & S_IFMT) == S_IFREG else {
            logError("skipped quarantine for non-regular file: \(resolvedPath)")
            _ = Darwin.close(dirFD)
            return nil
        }

        guard let dirStream = fdopendir(dirFD) else {
            logError("fdopendir failed for \(parentPath) during quarantine: \(posixMessage(errno))")
            _ = Darwin.close(dirFD)
            return nil
        }
        defer { closedir(dirStream) }

        let streamFD = dirfd(dirStream)
        let prefix = "\(baseName)\(CORRUPT_MARKER)"
        let timestamp = formatUTCTimestamp(Date())
        var maxSuffixForTimestamp: Int?
        var regularBackupNames: [String] = []

        while let entry = readdir(dirStream) {
            let name = directoryEntryName(entry)
            guard let parsed = parseCorruptBackupName(name, prefix: prefix) else { continue }
            if parsed.timestamp == timestamp {
                maxSuffixForTimestamp = max(maxSuffixForTimestamp ?? parsed.suffix, parsed.suffix)
            }
            var entryStat = stat()
            if fstatat(streamFD, name, &entryStat, AT_SYMLINK_NOFOLLOW) == 0,
               (entryStat.st_mode & S_IFMT) == S_IFREG {
                regularBackupNames.append(name)
            }
        }

        let startAttempt: Int
        if let maxSuffix = maxSuffixForTimestamp {
            guard maxSuffix >= 0, maxSuffix < Int.max - 1 else {
                logError("quarantine suffix exhausted for \(resolvedPath)")
                return nil
            }
            startAttempt = maxSuffix + 1
        } else {
            startAttempt = 0
        }
        var chosenName: String?
        for offset in 0..<MAX_CORRUPT_COLLISION_ATTEMPTS {
            let (attempt, overflow) = startAttempt.addingReportingOverflow(offset)
            if overflow || attempt >= Int.max { break }
            let candidateName = attempt == 0
                ? "\(baseName)\(CORRUPT_MARKER)\(timestamp)"
                : "\(baseName)\(CORRUPT_MARKER)\(timestamp)-\(attempt)"
            if renameatx_np(streamFD, baseName, streamFD, candidateName, UInt32(RENAME_EXCL)) == 0 {
                chosenName = candidateName
                break
            }
            let err = errno
            if err == EEXIST {
                continue
            }
            logError("failed to quarantine \(resolvedPath) -> \(parentPath)/\(candidateName): \(posixMessage(err))")
            return nil
        }

        guard let backupName = chosenName else {
            logError("exhausted quarantine backup suffixes for \(resolvedPath)")
            return nil
        }

        let backupPath = (parentPath as NSString).appendingPathComponent(backupName)
        let backupFD = openat(streamFD, backupName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if backupFD < 0 {
            logError("failed to open quarantine backup \(backupPath) for permission tightening: \(posixMessage(errno))")
        } else {
            defer { _ = Darwin.close(backupFD) }
            var backupStat = stat()
            if fstat(backupFD, &backupStat) != 0 {
                logError("fstat failed for quarantine backup \(backupPath): \(posixMessage(errno))")
            } else if (backupStat.st_mode & S_IFMT) != S_IFREG {
                logError("skipped permission tightening for non-regular quarantine backup: \(backupPath)")
            } else if backupStat.st_uid != geteuid() {
                logError("skipped permission tightening for non-owned quarantine backup: \(backupPath)")
            } else if Darwin.fchmod(backupFD, FILE_MODE) != 0 {
                logError("failed to tighten backup permissions for \(backupPath): \(posixMessage(errno))")
            }
        }

        regularBackupNames.append(backupName)
        let toPrune = backupsToPrune(
            names: regularBackupNames,
            prefix: prefix,
            protecting: backupName,
            keepCount: max(1, maxBackups)
        )
        for staleName in toPrune {
            if unlinkat(streamFD, staleName, 0) != 0 {
                logError("failed to prune stale backup \(parentPath)/\(staleName): \(posixMessage(errno))")
            }
        }
        return url.deletingLastPathComponent().appendingPathComponent(backupName)
    }

    /// 格式化 UTC `yyyyMMdd-HHmmss` 时间戳，供文件备份与偏好备份共用。
    public static func formatUTCTimestamp(_ date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone(abbreviation: "UTC") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02d-%02d%02d%02d",
            parts.year ?? 1970,
            parts.month ?? 1,
            parts.day ?? 1,
            parts.hour ?? 0,
            parts.minute ?? 0,
            parts.second ?? 0
        )
    }

    /// 解析 `<prefix><yyyyMMdd-HHmmss>(-<序号>)?` 并严格校验 Gregorian 日历合法性（年 1970...2100）。
    public static func parseCorruptBackupName(_ name: String, prefix: String) -> (timestamp: String, suffix: Int)? {
        guard name.hasPrefix(prefix) else { return nil }
        let remainder = name.dropFirst(prefix.count)
        guard remainder.count >= CORRUPT_TIMESTAMP_LENGTH else { return nil }

        let tsEnd = remainder.index(remainder.startIndex, offsetBy: CORRUPT_TIMESTAMP_LENGTH)
        let tsSlice = remainder[..<tsEnd]
        let tsBytes = Array(tsSlice.utf8)
        guard tsBytes.count == CORRUPT_TIMESTAMP_LENGTH, tsBytes[8] == UInt8(ascii: "-") else { return nil }
        guard let year = parseFixedDigits(tsBytes, start: 0, length: 4),
              let month = parseFixedDigits(tsBytes, start: 4, length: 2),
              let day = parseFixedDigits(tsBytes, start: 6, length: 2),
              let hour = parseFixedDigits(tsBytes, start: 9, length: 2),
              let minute = parseFixedDigits(tsBytes, start: 11, length: 2),
              let second = parseFixedDigits(tsBytes, start: 13, length: 2),
              (MIN_BACKUP_YEAR...MAX_BACKUP_YEAR).contains(year),
              (1...12).contains(month),
              (1...daysInGregorianMonth(year: year, month: month)).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...59).contains(second) else {
            return nil
        }

        let tail = remainder[tsEnd...]
        if tail.isEmpty {
            return (String(tsSlice), 0)
        }
        guard tail.hasPrefix("-") else { return nil }
        let suffixSlice = tail.dropFirst()
        guard !suffixSlice.isEmpty,
              suffixSlice.allSatisfy({ $0.isASCII && $0.isNumber }),
              let suffix = Int(suffixSlice),
              suffix >= 0,
              suffix < Int.max else {
            return nil
        }
        return (String(tsSlice), suffix)
    }

    /// 按时间戳与序号升序返回需要清理的旧备份名，永远排除 `protectedName`（防时钟回拨误删新建备份）。
    public static func backupsToPrune(names: [String], prefix: String, protecting protectedName: String, keepCount: Int) -> [String] {
        var seen: Set<String> = []
        var candidates: [(name: String, timestamp: String, suffix: Int)] = []
        for name in names where name != protectedName {
            guard seen.insert(name).inserted,
                  let parsed = parseCorruptBackupName(name, prefix: prefix) else {
                continue
            }
            candidates.append((name: name, timestamp: parsed.timestamp, suffix: parsed.suffix))
        }

        let nonProtectedLimit = protectedName.isEmpty
            ? max(0, keepCount)
            : max(0, max(1, keepCount) - 1)
        guard candidates.count > nonProtectedLimit else { return [] }

        candidates.sort { lhs, rhs in
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
            if lhs.suffix != rhs.suffix { return lhs.suffix < rhs.suffix }
            return lhs.name < rhs.name
        }
        return candidates.prefix(candidates.count - nonProtectedLimit).map(\.name)
    }

    /// 统一向标准错误输出带标签的错误日志。
    public static func logError(_ message: String, tag: String = "SafeFileStore") {
        let label = tag.hasPrefix("Canopy") ? tag : "Canopy\(tag)"
        FileHandle.standardError.write(Data("[\(label)] \(message)\n".utf8))
    }

    // MARK: - 内部辅助

    private static func normalizedAbsolutePath(for url: URL) throws -> String {
        guard url.isFileURL else {
            throw SafeFileStoreError.invalidPath(path: url.absoluteString, reason: "必须是文件 URL")
        }
        let rawPath = url.path
        guard !rawPath.isEmpty else {
            throw SafeFileStoreError.invalidPath(path: rawPath, reason: "路径为空")
        }
        guard rawPath.hasPrefix("/") else {
            throw SafeFileStoreError.invalidPath(path: rawPath, reason: "必须是绝对路径")
        }
        guard !rawPath.contains("\0") else {
            throw SafeFileStoreError.invalidPath(path: rawPath, reason: "包含非法空字节")
        }

        let rawComponents = rawPath.split(separator: "/", omittingEmptySubsequences: true)
        for component in rawComponents where component == "." || component == ".." {
            throw SafeFileStoreError.invalidPath(path: rawPath, reason: "不允许包含相对跳转段 \(component)")
        }

        let collapsed = rawComponents.isEmpty ? "/" : "/" + rawComponents.joined(separator: "/")
        return resolveSystemRootPrefix(collapsed)
    }

    /// 仅规范化 macOS 根目录自带的 `/var`、`/tmp`、`/etc` -> `/private/*` 系统符号链接，用户路径软链一律拒绝。
    private static func resolveSystemRootPrefix(_ path: String) -> String {
        for mapping in SYSTEM_ROOT_SYMLINKS {
            guard path == mapping.alias || path.hasPrefix(mapping.alias + "/") else { continue }
            guard isExactSymlink(at: mapping.alias, expectedTargets: [mapping.relativeTarget, mapping.absoluteTarget]) else {
                continue
            }
            let suffix = String(path.dropFirst(mapping.alias.count))
            return mapping.absoluteTarget + suffix
        }
        return path
    }

    private static func isExactSymlink(at path: String, expectedTargets: [String]) -> Bool {
        var statBuf = stat()
        guard lstat(path, &statBuf) == 0, (statBuf.st_mode & S_IFMT) == S_IFLNK else {
            return false
        }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = Darwin.readlink(path, &buffer, buffer.count - 1)
        guard length > 0 else { return false }
        buffer[length] = 0
        let targetBytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let target = String(decoding: targetBytes, as: UTF8.self)
        return expectedTargets.contains(target)
    }

    private static func verifyDirectoryChain(_ absolutePath: String) throws {
        let components = absolutePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var current = ""
        for component in components {
            current += "/" + component
            var statBuf = stat()
            guard lstat(current, &statBuf) == 0 else {
                throw SafeFileStoreError.notDirectory(path: current)
            }
            let fileType = statBuf.st_mode & S_IFMT
            if fileType == S_IFLNK {
                throw SafeFileStoreError.symlinkDetected(path: current)
            }
            if fileType != S_IFDIR {
                throw SafeFileStoreError.notDirectory(path: current)
            }
        }
    }

    private static func verifyDirectoryChainForRead(_ absolutePath: String) -> SafeFileReadFailure? {
        let components = absolutePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var current = ""
        for component in components {
            current += "/" + component
            var statBuf = stat()
            guard lstat(current, &statBuf) == 0 else {
                let err = errno
                if err == ENOENT {
                    return .notFound
                }
                return .ioFailed(errno: err, message: posixMessage(err))
            }
            let fileType = statBuf.st_mode & S_IFMT
            if fileType == S_IFLNK || fileType != S_IFDIR {
                return .symlinkOrNotRegular
            }
        }
        return nil
    }

    private static func fchmodDirectory(at path: String, mode: mode_t) throws {
        let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP {
                throw SafeFileStoreError.symlinkDetected(path: path)
            }
            throw SafeFileStoreError.permissionUpdateFailed(path: path, mode: mode, reason: posixMessage(err))
        }
        defer { _ = Darwin.close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0 else {
            throw SafeFileStoreError.permissionUpdateFailed(path: path, mode: mode, reason: posixMessage(errno))
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            throw SafeFileStoreError.notDirectory(path: path)
        }
        guard info.st_uid == geteuid() else {
            throw SafeFileStoreError.permissionUpdateFailed(path: path, mode: mode, reason: "目录属主与当前用户不一致")
        }
        if Darwin.fchmod(fd, mode) != 0 {
            throw SafeFileStoreError.permissionUpdateFailed(path: path, mode: mode, reason: posixMessage(errno))
        }
    }

    private static func openDirectoryRelative(rootFD: Int32, relativeComponents: [String], rootPath: String) -> Int32 {
        if relativeComponents.isEmpty {
            let dupFD = Darwin.fcntl(rootFD, F_DUPFD_CLOEXEC, 0)
            if dupFD < 0 {
                logError("fcntl(F_DUPFD_CLOEXEC) failed for \(rootPath): \(posixMessage(errno))")
            }
            return dupFD
        }

        var currentFD = rootFD
        for component in relativeComponents {
            let nextFD = openat(currentFD, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if currentFD != rootFD {
                _ = Darwin.close(currentFD)
            }
            guard nextFD >= 0 else {
                let displayPath = ([rootPath] + relativeComponents).joined(separator: "/")
                logError("failed to open directory \(displayPath) for tightening: \(posixMessage(errno))")
                return -1
            }
            currentFD = nextFD
        }
        return currentFD
    }

    private static func tightenSingleDirectory(
        rootFD: Int32,
        rootPath: String,
        relativeComponents: [String],
        filesRecursive: Bool,
        ownerUID: uid_t
    ) -> [[String]] {
        let path = relativeComponents.isEmpty ? rootPath : ([rootPath] + relativeComponents).joined(separator: "/")
        let dirFD = openDirectoryRelative(rootFD: rootFD, relativeComponents: relativeComponents, rootPath: rootPath)
        guard dirFD >= 0 else {
            return []
        }

        var dirStat = stat()
        if fstat(dirFD, &dirStat) != 0 {
            logError("fstat failed for \(path): \(posixMessage(errno))")
            _ = Darwin.close(dirFD)
            return []
        }
        guard (dirStat.st_mode & S_IFMT) == S_IFDIR else {
            logError("skipped non-directory: \(path)")
            _ = Darwin.close(dirFD)
            return []
        }
        guard dirStat.st_uid == ownerUID else {
            logError("skipped non-owned directory: \(path)")
            _ = Darwin.close(dirFD)
            return []
        }
        if (dirStat.st_mode & 0o7777) != DIR_MODE && Darwin.fchmod(dirFD, DIR_MODE) != 0 {
            logError("failed to tighten directory \(path): \(posixMessage(errno))")
        }

        guard let dirStream = fdopendir(dirFD) else {
            logError("fdopendir failed for \(path): \(posixMessage(errno))")
            _ = Darwin.close(dirFD)
            return []
        }
        defer { closedir(dirStream) }

        let streamFD = dirfd(dirStream)
        var childRelativePaths: [[String]] = []
        while let entry = readdir(dirStream) {
            let name = directoryEntryName(entry)
            if name == "." || name == ".." { continue }

            var childStat = stat()
            if fstatat(streamFD, name, &childStat, AT_SYMLINK_NOFOLLOW) != 0 {
                logError("fstatat failed for \(path)/\(name): \(posixMessage(errno))")
                continue
            }
            let fileType = childStat.st_mode & S_IFMT
            if fileType == S_IFLNK {
                continue
            }
            guard childStat.st_uid == ownerUID else {
                logError("skipped non-owned item: \(path)/\(name)")
                continue
            }

            if fileType == S_IFDIR {
                if filesRecursive {
                    childRelativePaths.append(relativeComponents + [name])
                } else {
                    tightenChildEntry(dirFD: streamFD, name: name, displayPath: "\(path)/\(name)", isDirectory: true, targetMode: DIR_MODE, ownerUID: ownerUID)
                }
            } else if fileType == S_IFREG {
                tightenChildEntry(dirFD: streamFD, name: name, displayPath: "\(path)/\(name)", isDirectory: false, targetMode: FILE_MODE, ownerUID: ownerUID)
            }
        }
        return childRelativePaths
    }

    private static func tightenChildEntry(dirFD: Int32, name: String, displayPath: String, isDirectory: Bool, targetMode: mode_t, ownerUID: uid_t) {
        let flags = (isDirectory ? (O_RDONLY | O_DIRECTORY | O_NOFOLLOW) : (O_RDONLY | O_NOFOLLOW | O_NONBLOCK)) | O_CLOEXEC
        let fd = openat(dirFD, name, flags)
        guard fd >= 0 else {
            logError("failed to open \(displayPath) for tightening: \(posixMessage(errno))")
            return
        }
        defer { _ = Darwin.close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0 else {
            logError("fstat failed for \(displayPath): \(posixMessage(errno))")
            return
        }
        let expectedType: mode_t = isDirectory ? S_IFDIR : S_IFREG
        guard (info.st_mode & S_IFMT) == expectedType else {
            logError("skipped unexpected file type during tightening: \(displayPath)")
            return
        }
        guard info.st_uid == ownerUID else {
            logError("skipped non-owned item during tightening: \(displayPath)")
            return
        }
        if (info.st_mode & 0o7777) != targetMode && Darwin.fchmod(fd, targetMode) != 0 {
            logError("failed to tighten \(displayPath): \(posixMessage(errno))")
        }
    }

    private static func writeAll(_ data: Data, to fd: Int32, path: String) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    throw SafeFileStoreError.writeFailed(path: path, reason: "write 失败：\(posixMessage(err))")
                }
                if written == 0 {
                    throw SafeFileStoreError.writeFailed(path: path, reason: "write 返回 0 字节")
                }
                offset += written
            }
        }
    }

    private static func parseFixedDigits(_ bytes: [UInt8], start: Int, length: Int) -> Int? {
        var value = 0
        for idx in start..<(start + length) {
            let byte = bytes[idx]
            guard byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") else {
                return nil
            }
            value = value * 10 + Int(byte - UInt8(ascii: "0"))
        }
        return value
    }

    private static func daysInGregorianMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12:
            return 31
        case 4, 6, 9, 11:
            return 30
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return isLeap ? 29 : 28
        default:
            return 0
        }
    }

    private static func directoryEntryName(_ entry: UnsafeMutablePointer<dirent>) -> String {
        withUnsafePointer(to: entry.pointee.d_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.pointee.d_name)) {
                String(cString: $0)
            }
        }
    }

    private static func posixMessage(_ code: Int32) -> String {
        String(cString: strerror(code))
    }
}
