import Foundation
import Observation

/// 应用内更新状态桥接。实际检查、下载、验签与替换由外壳接入的 Sparkle 2 完成。
@MainActor
@Observable
public final class ShellUpdateCenter {
    public static let shared = ShellUpdateCenter()

    /// 只有正式发布包为真；开发包不暴露检查更新入口。
    public var isAvailable = false
    /// 是否自动定期检查更新（由 Sparkle 偏好托管）。
    public var automaticallyChecks = true

    public var onCheck: (@MainActor () -> Void)?
    public var onSetAutomaticChecks: (@MainActor (Bool) -> Void)?

    public func check() {
        onCheck?()
    }

    public func setAutomaticChecks(_ enabled: Bool) {
        automaticallyChecks = enabled
        onSetAutomaticChecks?(enabled)
    }

    private init() {}
}
