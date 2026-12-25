import CanopyToolWire
import Darwin
import Foundation

/// 负责受管服务日志的安全写入、启动前轮转、尾部读取、关键词过滤与无状态令牌增量读取。
/// 每次读取返回基于 `(st_dev, st_ino, rotationEpoch)` 的 `fileToken`，各消费方独立比对，互不吞掉重置信号。
final class ServiceLogReader: @unchecked Sendable {
    static let MAX_LOG_BYTES: UInt64 = 1_048_576
    static let LOG_KEEP_TAIL_BYTES = 524_288
    static let MAX_LOG_READ_BYTES: UInt64 = 262_144
    static let DEFAULT_LOG_TAIL_LINES = 80
    static let MAX_LOG_TAIL_LINES = 500
    static let MAX_GREP_BYTES = 200
    static let MAX_PARTIAL_LINE_HOLDBACK_BYTES = 4_096
    static let FILE_MODE: mode_t = 0o600

    private let lock = NSLock()
    /// 仅单调递增，永不被单个读者的消费行为清除，保证多读者均能检测到原地轮转。
    private var rotationEpochs: [String: UInt64] = [:]

    /// 跳过可能被截断的 UTF-8 续字节（`10xxxxxx`），避免尾部切片产生 `U+FFFD`。
    private static func trimLeadingUTF8ContinuationBytes(_ data: Data) -> Data {
        var idx = data.startIndex
        while idx < data.endIndex && (data[idx] & 0xC0) == 0x80 {
            idx = data.index(after: idx)
        }
        return idx == data.startIndex ? data : data.subdata(in: idx..<data.endIndex)
    }

    private func writeAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                offset += n
            }
            return true
        }
    }

    private func readBounded(from fd: Int32, maxBytes: Int) -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while result.count < maxBytes {
            let remaining = min(buffer.count, maxBytes - result.count)
            let count = Darwin.read(fd, &buffer, remaining)
            if count < 0 {
                if errno == EINTR { continue }
                break
            }
            if count == 0 { break }
            result.append(contentsOf: buffer[0..<count])
        }
        return result
    }

    func rotateIfOversized(_ path: String, threshold: UInt64 = MAX_LOG_BYTES) {
        lock.lock()
        defer { lock.unlock() }
        let readFD = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard readFD >= 0 else { return }
        var statBuf = stat()
        guard fstat(readFD, &statBuf) == 0,
              (statBuf.st_mode & S_IFMT) == S_IFREG,
              statBuf.st_nlink == 1,
              statBuf.st_size > 0,
              UInt64(statBuf.st_size) > threshold else {
            Darwin.close(readFD)
            return
        }
        let size = UInt64(statBuf.st_size)
        let keepBytes = UInt64(Self.LOG_KEEP_TAIL_BYTES)
        let offset = size > keepBytes ? size - keepBytes : 0
        guard lseek(readFD, off_t(offset), SEEK_SET) >= 0 else {
            Darwin.close(readFD)
            return
        }
        var tailData = readBounded(from: readFD, maxBytes: Self.LOG_KEEP_TAIL_BYTES)
        Darwin.close(readFD)

        if offset > 0 {
            if let newlineIndex = tailData.firstIndex(of: 0x0A) {
                tailData = tailData.subdata(in: (newlineIndex + 1)..<tailData.endIndex)
            } else {
                tailData = Self.trimLeadingUTF8ContinuationBytes(tailData)
            }
        }

        let writeFD = Darwin.open(path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK)
        guard writeFD >= 0 else { return }
        defer { Darwin.close(writeFD) }
        var writeStat = stat()
        // 复核仍为同一文件且无硬链接，防止关开窗口内被原子替换导致覆写新文件。
        guard fstat(writeFD, &writeStat) == 0,
              (writeStat.st_mode & S_IFMT) == S_IFREG,
              writeStat.st_nlink == 1,
              writeStat.st_dev == statBuf.st_dev,
              writeStat.st_ino == statBuf.st_ino else {
            return
        }
        guard lseek(writeFD, 0, SEEK_SET) == 0,
              writeAll(tailData, to: writeFD),
              ftruncate(writeFD, off_t(tailData.count)) == 0 else {
            return
        }
        _ = fchmod(writeFD, Self.FILE_MODE)
        rotationEpochs[path, default: 0] &+= 1
    }

    func appendLaunchBanner(
        to path: String,
        commandText: String,
        source: ServiceStarter
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, Self.FILE_MODE)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var statBuf = stat()
        guard fstat(fd, &statBuf) == 0, (statBuf.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        _ = fchmod(fd, Self.FILE_MODE)
        let stamp = ISO8601DateFormatter().string(from: Date())
        let banner = "\n--- [\(stamp)] \(commandText) (\(source.rawValue)) ---\n"
        return writeAll(Data(banner.utf8), to: fd)
    }

    func readTailLines(from path: String, maxLines: Int) -> [String] {
        readTail(
            serviceID: "",
            from: path,
            maxLines: maxLines,
            grep: nil,
            sinceOffset: nil,
            sinceToken: nil
        )?.lines ?? []
    }

    /// 按需读取尾部或 `sinceOffset` 之后的完整行增量，并支持大小写不敏感子串 `grep` 与多读者 `fileToken` 校验。
    func readTail(
        serviceID: String,
        from path: String,
        maxLines: Int,
        grep: String?,
        sinceOffset: UInt64?,
        sinceToken: String? = nil
    ) -> ServiceLogTail? {
        lock.lock()
        defer { lock.unlock() }
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var statBuf = stat()
        guard fstat(fd, &statBuf) == 0,
              (statBuf.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }

        let epoch = rotationEpochs[path] ?? 0
        let fileToken = "\(statBuf.st_dev):\(statBuf.st_ino):\(epoch)"
        let size: UInt64 = statBuf.st_size > 0 ? UInt64(statBuf.st_size) : 0
        let tokenChanged = (sinceToken != nil && sinceToken != fileToken)

        guard size > 0 else {
            let didReset = (sinceOffset != nil) && (tokenChanged || (sinceOffset ?? 0) > 0)
            return ServiceLogTail(
                serviceID: serviceID,
                logPath: path,
                lines: [],
                nextOffset: 0,
                didReset: didReset,
                fileToken: fileToken
            )
        }

        let startOffset: UInt64
        var didReset = false
        var dropPartialHeadLine = false

        if let requestedOffset = sinceOffset {
            if tokenChanged || size < requestedOffset {
                didReset = true
                if size > Self.MAX_LOG_READ_BYTES {
                    startOffset = size - Self.MAX_LOG_READ_BYTES
                    dropPartialHeadLine = true
                } else {
                    startOffset = 0
                }
            } else if size == requestedOffset {
                return ServiceLogTail(
                    serviceID: serviceID,
                    logPath: path,
                    lines: [],
                    nextOffset: size,
                    didReset: false,
                    fileToken: fileToken
                )
            } else {
                let unread = size - requestedOffset
                if unread > Self.MAX_LOG_READ_BYTES {
                    didReset = true
                    startOffset = size - Self.MAX_LOG_READ_BYTES
                    dropPartialHeadLine = true
                } else {
                    startOffset = requestedOffset
                }
            }
        } else {
            if size > Self.MAX_LOG_READ_BYTES {
                startOffset = size - Self.MAX_LOG_READ_BYTES
                dropPartialHeadLine = true
            } else {
                startOffset = 0
            }
        }

        guard lseek(fd, off_t(startOffset), SEEK_SET) >= 0 else { return nil }
        var data = readBounded(from: fd, maxBytes: Int(Self.MAX_LOG_READ_BYTES))
        var consumedBytes = UInt64(data.count)
        var headTrimmedBytes: UInt64 = 0

        if dropPartialHeadLine {
            if let newlineIndex = data.firstIndex(of: 0x0A) {
                let trimCount = data.distance(from: data.startIndex, to: newlineIndex) + 1
                headTrimmedBytes = UInt64(trimCount)
                data = data.subdata(in: (newlineIndex + 1)..<data.endIndex)
            } else {
                let beforeCount = data.count
                data = Self.trimLeadingUTF8ContinuationBytes(data)
                headTrimmedBytes = UInt64(beforeCount - data.count)
            }
        }

        // 增量读取时暂扣尚未换行的尾片（上限 4KB），防止跨 flush 劈开日志行或 UTF-8 字符导致漏匹配。
        if sinceOffset != nil, !data.isEmpty, data.last != 0x0A {
            if let lastNewline = data.lastIndex(of: 0x0A) {
                let trailingBytes = data.distance(from: lastNewline, to: data.endIndex) - 1
                if trailingBytes <= Self.MAX_PARTIAL_LINE_HOLDBACK_BYTES {
                    data = data.subdata(in: data.startIndex..<(lastNewline + 1))
                    consumedBytes -= UInt64(trailingBytes)
                }
            } else if data.count <= Self.MAX_PARTIAL_LINE_HOLDBACK_BYTES {
                return ServiceLogTail(
                    serviceID: serviceID,
                    logPath: path,
                    lines: [],
                    nextOffset: startOffset + headTrimmedBytes,
                    didReset: didReset,
                    fileToken: fileToken
                )
            }
        }

        let nextOffset = startOffset + consumedBytes
        let text = String(decoding: data, as: UTF8.self)
        var lines = text.components(separatedBy: .newlines)
        while lines.last == "" {
            lines.removeLast()
        }

        if let needle = grep?.trimmingCharacters(in: .whitespacesAndNewlines), !needle.isEmpty {
            lines = lines.filter { $0.localizedCaseInsensitiveContains(needle) }
        }
        if lines.count > maxLines {
            lines = Array(lines.suffix(maxLines))
            if sinceOffset != nil {
                didReset = true
            }
        }
        return ServiceLogTail(
            serviceID: serviceID,
            logPath: path,
            lines: lines,
            nextOffset: nextOffset,
            didReset: didReset,
            fileToken: fileToken
        )
    }
}
