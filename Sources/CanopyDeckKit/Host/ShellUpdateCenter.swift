import Foundation
import Observation

/// 更新按钮的唯一状态。刘海底栏、甲板底栏、设置侧栏和状态项菜单都读这里。
@MainActor
@Observable
public final class ShellUpdateCenter {
    public static let shared = ShellUpdateCenter()

    public enum Phase: Equatable {
        case idle
        case available(version: String)
        case downloading(fraction: Double)
        case failed(message: String)
    }

    public private(set) var phase: Phase = .idle
    /// 手动检查的结果。没有更新或暂时查不到时写在系统页，不占底栏。
    public private(set) var checkNote: String?

    /// 应用进程负责下载和换包。
    public var onStart: (@MainActor () -> Void)?
    /// 应用进程负责询问 feed。
    public var onCheck: (@MainActor () -> Void)?
    /// 状态项在阶段变化时重画图标和进度。
    public var onChange: (@MainActor () -> Void)?

    public var showsButton: Bool {
        switch phase {
        case .idle:
            return false
        case .available, .downloading, .failed:
            return true
        }
    }

    public var buttonTitle: String {
        switch phase {
        case .idle:
            return ""
        case .available(let version):
            return "更新到 \(version)"
        case .downloading(let fraction):
            guard fraction >= 0 else { return "正在下载" }
            return "正在下载 \(Int((fraction * 100).rounded()))%"
        case .failed(let message):
            return message
        }
    }

    public func noteAvailable(_ version: String) {
        checkNote = nil
        setPhase(.available(version: version))
    }

    public func noteProgress(_ fraction: Double) {
        let shown = fraction < 0 ? -1 : (fraction * 100).rounded() / 100
        setPhase(.downloading(fraction: shown))
    }

    public func noteFailed(_ message: String) {
        setPhase(.failed(message: message))
    }

    public func noteIdle() {
        setPhase(.idle)
    }

    public func noteCheck(_ message: String?) {
        checkNote = message
        onChange?()
    }

    public func start() {
        guard let onStart else {
            noteFailed("更新没有接入")
            return
        }
        onStart()
    }

    public func check() {
        onCheck?()
    }

    private func setPhase(_ phase: Phase) {
        guard self.phase != phase else { return }
        self.phase = phase
        onChange?()
    }

    private init() {}
}
