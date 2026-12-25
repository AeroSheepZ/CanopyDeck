import CanopyToolWire
import Foundation

/// 管理非主动停止导致的异常退出记录：按 `serviceID` 去重、限制条数/行数/单行与总字节数，并过滤正常 `exit 0` 及非法字段。
struct ServiceExitStore: Sendable {
    static let MAX_RECENT_EXITS = 10
    static let ERROR_TAIL_LINES = 20
    static let MAX_ERROR_LINE_BYTES = 1_024
    static let MAX_ERROR_TAIL_BYTES = 8_192

    private(set) var records: [ExitedServiceRecord] = []

    init(records: [ExitedServiceRecord] = []) {
        self.records = Self.normalize(records)
    }

    static func classify(exitCode: Int32?, signal: Int32?) -> ServiceExitReason? {
        if let signal, signal > 0 {
            return .signaled
        }
        if let exitCode {
            return exitCode == 0 ? nil : .exitedNonZero
        }
        return .exitedUnknown
    }

    /// 按 UTF-8 字节边界严格截断单行（含省略号本身不超过 `maxBytes`），避免撑爆 `state.json` / IPC 帧。
    static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        let utf8 = text.utf8
        if utf8.count <= maxBytes { return text }
        let ellipsis = "…"
        let ellipsisBytes = ellipsis.utf8.count
        let payloadBudget = maxBytes > ellipsisBytes ? maxBytes - ellipsisBytes : maxBytes
        var count = 0
        var end = utf8.startIndex
        for scalar in text.unicodeScalars {
            let scalarBytes = scalar.utf8.count
            if count + scalarBytes > payloadBudget { break }
            count += scalarBytes
            end = utf8.index(end, offsetBy: scalarBytes)
        }
        let prefix = String(decoding: utf8[utf8.startIndex..<end], as: UTF8.self)
        return maxBytes > ellipsisBytes ? prefix + ellipsis : prefix
    }

    /// 对异常退出日志尾执行行数、单行字节与总字节三重上限裁剪（保留最新尾部行）。
    static func capErrorTail(_ rawLines: [String]) -> [String] {
        let recent = rawLines.count > ERROR_TAIL_LINES
            ? Array(rawLines.suffix(ERROR_TAIL_LINES))
            : rawLines
        var keptReversed: [String] = []
        var totalBytes = 0
        for line in recent.reversed() {
            let capped = truncateUTF8(line, maxBytes: MAX_ERROR_LINE_BYTES)
            let lineBytes = capped.utf8.count
            if totalBytes + lineBytes > MAX_ERROR_TAIL_BYTES {
                break
            }
            keptReversed.append(capped)
            totalBytes += lineBytes
        }
        return keptReversed.reversed()
    }

    static func isConsistentExitRecord(_ item: ExitedServiceRecord) -> Bool {
        guard ServiceSupervisor.isValidServiceID(item.serviceID) else { return false }
        if let customID = item.customServiceID, !CustomServiceSpec.isValidID(customID) {
            return false
        }
        switch item.exitReason {
        case .signaled:
            return (item.signal ?? 0) > 0
        case .exitedNonZero:
            guard let code = item.exitCode else { return false }
            return code != 0
        case .exitedUnknown:
            return item.exitCode == nil && item.signal == nil
        }
    }

    static func normalize(_ raw: [ExitedServiceRecord]) -> [ExitedServiceRecord] {
        var latestByID: [String: ExitedServiceRecord] = [:]
        for item in raw where isConsistentExitRecord(item) {
            var sanitized = item
            sanitized.errorTail = capErrorTail(sanitized.errorTail)
            if let existing = latestByID[item.serviceID], existing.exitedAt > sanitized.exitedAt {
                continue
            }
            latestByID[item.serviceID] = sanitized
        }
        return latestByID.values
            .sorted { lhs, rhs in
                if lhs.exitedAt != rhs.exitedAt {
                    return lhs.exitedAt > rhs.exitedAt
                }
                return lhs.serviceID < rhs.serviceID
            }
            .prefix(MAX_RECENT_EXITS)
            .map { $0 }
    }

    /// 返回是否真正写入异常退出记录；正常 `exitCode == 0` 静默忽略。
    @discardableResult
    mutating func recordExit(
        serviceID: String,
        projectName: String,
        projectPath: String,
        script: String,
        packageManager: PackageManagerKind,
        startedBy: ServiceStarter,
        startedAt: TimeInterval,
        exitedAt: TimeInterval = Date().timeIntervalSince1970,
        exitCode: Int32?,
        signal: Int32?,
        logPath: String,
        errorTail: [String],
        customServiceID: String?
    ) -> Bool {
        guard let reason = Self.classify(exitCode: exitCode, signal: signal) else {
            return false
        }
        let entry = ExitedServiceRecord(
            serviceID: serviceID,
            projectName: projectName,
            projectPath: projectPath,
            script: script,
            packageManager: packageManager,
            startedBy: startedBy,
            startedAt: startedAt,
            exitedAt: exitedAt,
            exitCode: exitCode,
            signal: signal,
            exitReason: reason,
            logPath: logPath,
            errorTail: Self.capErrorTail(errorTail),
            customServiceID: customServiceID
        )
        records.removeAll { $0.serviceID == serviceID }
        records.append(entry)
        records = Self.normalize(records)
        return true
    }

    @discardableResult
    mutating func dismiss(serviceID: String) -> Bool {
        let before = records.count
        records.removeAll { $0.serviceID == serviceID }
        return records.count != before
    }
}
