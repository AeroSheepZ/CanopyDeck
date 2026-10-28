import Foundation
import Observation

/// 更新按钮的唯一状态。刘海底栏、甲板底栏、设置侧栏和状态项菜单都读这里。
@MainActor
@Observable
public final class ShellUpdateCenter {
    public static let shared = ShellUpdateCenter()

    public enum Phase: Equatable {
        case idle
        /// 用户刚点了检查。后台定时检查不进入这里。
        case checking
        case available(version: String)
        case downloading(fraction: Double)
        case failed(message: String)
    }

    /// 手动检查落在同一行里的结果。后台检查不写。
    public enum ManualCheck: Equatable {
        case none
        case current
        case unavailable
    }

    public private(set) var phase: Phase = .idle
    public private(set) var manualCheck: ManualCheck = .none

    /// 应用进程负责下载和换包。
    public var onStart: (@MainActor () -> Void)?
    /// 应用进程负责询问 feed。
    public var onCheck: (@MainActor () -> Void)?
    /// 状态项在阶段变化时重画图标和进度。
    public var onChange: (@MainActor () -> Void)?

    public var showsButton: Bool {
        switch phase {
        case .idle, .checking:
            return false
        case .available, .downloading, .failed:
            return true
        }
    }

    public var buttonTitle: String {
        switch phase {
        case .idle, .checking:
            return ""
        case .available(let version):
            return String(localized: "更新到 \(version)", bundle: .module)
        case .downloading(let fraction):
            guard fraction >= 0 else { return String(localized: "正在下载", bundle: .module) }
            let percent = Int((fraction * 100).rounded())
            return String(localized: "正在下载 \(percent)%", bundle: .module)
        case .failed(let message):
            return message
        }
    }

    /// 手动检查开始。按钮立刻进入进行中，不等网络返回。
    public func beginManualCheck() {
        manualCheck = .none
        setPhase(.checking)
    }

    /// 手动检查没有可安装的包。结果留在系统页那一行，不往底栏加按钮。
    public func finishManualCheck(_ result: ManualCheck) {
        manualCheck = result
        if case .checking = phase {
            setPhase(.idle)
        }
    }

    public func noteAvailable(_ version: String) {
        manualCheck = .none
        setPhase(.available(version: version))
    }

    public func noteProgress(_ fraction: Double) {
        let shown = fraction < 0 ? -1 : (fraction * 100).rounded() / 100
        setPhase(.downloading(fraction: shown))
    }

    public func noteFailed(_ message: String) {
        manualCheck = .none
        setPhase(.failed(message: message))
    }

    public func noteIdle() {
        manualCheck = .none
        setPhase(.idle)
    }

    public func start() {
        guard let onStart else {
            noteFailed(String(localized: "更新没有接入", bundle: .module))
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
