import CanopyToolWire
import Foundation

/// 管理非主动停止导致的退出记录（含异常退出与一次性任务自然完成）：
/// 按 `serviceID` 去重，异常与完成分开计上限以免频繁打包挤掉报错，并过滤非任务脚本的正常 `exit 0`。
struct ServiceExitStore: Sendable {
    static let MAX_RECENT_EXITS = 10
    static let MAX_RECENT_COMPLETIONS = 10
    static let ERROR_TAIL_LINES = 20
    static let MAX_ERROR_LINE_BYTES = 1_024
    static let MAX_ERROR_TAIL_BYTES = 8_192
    static let MAX_FUTURE_CLOCK_SKEW_SECONDS: TimeInterval = 86_400 * 365

    private(set) var records: [ExitedServiceRecord] = []

    init(records: [ExitedServiceRecord] = []) {
        self.records = Self.normalize(records)
    }

    static func classify(exitCode: Int32?, signal: Int32?, isOneShotTask: Bool = false) -> ServiceExitReason? {
        if let signal, signal > 0 {
            return .signaled
        }
        if let exitCode {
            if exitCode == 0 {
                return isOneShotTask ? .completed : nil
            }
            return .exitedNonZero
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

    /// 对退出日志尾执行行数、单行字节与总字节三重上限裁剪（保留最新尾部行）。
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

    static func isConsistentExitRecord(_ item: ExitedServiceRecord, referenceTime: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard ServiceSupervisor.isValidServiceID(item.serviceID) else { return false }
        let maxTimestamp = referenceTime + MAX_FUTURE_CLOCK_SKEW_SECONDS
        guard item.startedAt.isFinite,
              item.exitedAt.isFinite,
              item.startedAt >= 0,
              item.exitedAt >= 0,
              item.startedAt <= maxTimestamp,
              item.exitedAt <= maxTimestamp else {
            return false
        }
        if let customID = item.customServiceID {
            guard CustomServiceSpec.isValidID(customID), item.packageManager == .custom else {
                return false
            }
        }
        switch item.exitReason {
        case .completed:
            return item.exitCode == 0 && item.signal == nil && item.packageManager != .custom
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
        let sorted = latestByID.values.sorted { lhs, rhs in
            if lhs.exitedAt != rhs.exitedAt {
                return lhs.exitedAt > rhs.exitedAt
            }
            return lhs.serviceID < rhs.serviceID
        }
        let failures = sorted.filter { $0.exitReason.isFailure }.prefix(MAX_RECENT_EXITS)
        let completions = sorted.filter { !$0.exitReason.isFailure }.prefix(MAX_RECENT_COMPLETIONS)
        return (Array(failures) + Array(completions)).sorted { lhs, rhs in
            if lhs.exitedAt != rhs.exitedAt {
                return lhs.exitedAt > rhs.exitedAt
            }
            return lhs.serviceID < rhs.serviceID
        }
    }

    /// 若记录被接受则返回新建条目（不受后续 `normalize` 淘汰影响）；常驻服务正常 `exitCode == 0` 返回 `nil`。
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
    ) -> ExitedServiceRecord? {
        let isOneShot = ProjectScriptClassifier.isOneShotTask(script, packageManager: packageManager)
        guard let reason = Self.classify(exitCode: exitCode, signal: signal, isOneShotTask: isOneShot) else {
            return nil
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
        return entry
    }

    @discardableResult
    mutating func dismiss(serviceID: String) -> Bool {
        let before = records.count
        records.removeAll { $0.serviceID == serviceID }
        return records.count != before
    }
}
