import Foundation

/// 单次文件图标后台生成任务的收尾结果。
public enum FileIconAttemptOutcome: Sendable, Equatable {
    case created
    case alreadyPresent
    case missingOrFailed
    case recordGone
}

/// 纯 Foundation 文件图标派发去重、退避与代数撤销状态机。
/// 调用方需在既有互斥锁（如 `ClipboardStore.stateLock`）下访问，避免引入额外锁层级。
public struct FileIconDispatchGate: Sendable {
    public let missingRetryInterval: TimeInterval

    private var nextToken: UInt64 = 0
    private var inFlightTokens: [String: UInt64] = [:]
    private var missingRetryAt: [String: Date] = [:]

    public init(missingRetryInterval: TimeInterval) {
        self.missingRetryInterval = max(0, missingRetryInterval)
    }

    public var inFlightCount: Int { inFlightTokens.count }
    public var missingRetryCount: Int { missingRetryAt.count }

    /// 尝试登记一次后台派发；在途或仍在退避期内返回 `nil`，否则返回本次唯一代数令牌。
    public mutating func beginAttempt(id: String, now: Date) -> UInt64? {
        guard inFlightTokens[id] == nil else { return nil }
        if let retryAt = missingRetryAt[id], now < retryAt {
            return nil
        }
        nextToken &+= 1
        let token = nextToken
        inFlightTokens[id] = token
        return token
    }

    /// 校验在途任务令牌是否仍为当前代数（防止已删除或已被重拷贝替代的旧任务继续访问文件系统）。
    public func isCurrent(id: String, token: UInt64) -> Bool {
        inFlightTokens[id] == token
    }

    /// 结束指定代数任务；仅当令牌仍匹配当前在途记录时才更新状态，杜绝删除后回写僵尸退避键。
    public mutating func finishAttempt(id: String, token: UInt64, outcome: FileIconAttemptOutcome, now: Date) {
        guard inFlightTokens[id] == token else { return }
        inFlightTokens.removeValue(forKey: id)
        switch outcome {
        case .created, .alreadyPresent, .recordGone:
            missingRetryAt.removeValue(forKey: id)
        case .missingOrFailed:
            missingRetryAt[id] = now.addingTimeInterval(missingRetryInterval)
        }
    }

    /// 同步主线程路径直接记录缺失退避（仅应在确认记录仍存在时调用）。
    public mutating func recordMissing(id: String, now: Date) {
        missingRetryAt[id] = now.addingTimeInterval(missingRetryInterval)
    }

    /// 撤销指定记录的退避与在途代数（适用于重拷贝与删除/淘汰清理）。
    public mutating func invalidate(id: String) {
        missingRetryAt.removeValue(forKey: id)
        inFlightTokens.removeValue(forKey: id)
    }

    public mutating func invalidate(ids: [String]) {
        for id in ids {
            invalidate(id: id)
        }
    }
}
