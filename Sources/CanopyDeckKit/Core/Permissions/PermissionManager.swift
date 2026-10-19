import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import CoreServices
import Observation

/// 访达自动化探测结果。`unavailable` 表示系统返回了无法归类的状态，不当成已授权。
public enum FinderAutomationProbe: Sendable {
    case granted
    case denied
    case notDetermined
    case unavailable
}

/// 统一系统权限检测与引导管理中心
@Observable
@MainActor
public final class PermissionManager {
    public static let shared = PermissionManager()
    
    /// 辅助功能授权请求选项键（AXIsProcessTrustedWithOptions 官方约定键名）
    private static let ACCESSIBILITY_PROMPT_OPTION_KEY = "AXTrustedCheckOptionPrompt"
    /// `errAEEventNotPermitted`：用户已经拒绝
    private nonisolated static let FINDER_AUTOMATION_DENIED: OSStatus = -1743
    /// `errAEEventWouldRequireUserConsent`：还没问过
    private nonisolated static let FINDER_AUTOMATION_NOT_DETERMINED: OSStatus = -1744
    private nonisolated static let FINDER_BUNDLE_ID = "com.apple.finder"
    
    /// 辅助功能权限状态
    public private(set) var isAccessibilityGranted: Bool = false
    /// 屏幕录制权限状态
    public private(set) var isScreenCaptureGranted: Bool = false
    /// 访达自动化权限状态。只探测，启动时不弹框
    public private(set) var isFinderAutomationGranted: Bool = false
    
    /// 是否已具备当前版本全部消费中的核心权限
    ///
    /// 语义与设置面板同源（`PermissionType.presentedInSettings`）：仅统计 `isConsumedByCurrentBuild`
    /// 为真的权限，无消费点的权限（如当前版本的屏幕录制）不计入「必需」门槛——
    /// 既不因一个用不到的能力卡住就绪判定，更不为它弹系统授权框（AGENTS.md 2.7）。
    public var hasAllRequiredPermissions: Bool {
        return PermissionType.presentedInSettings.allSatisfy { isGranted($0) }
    }
    
    public init() {
        refreshStatus()
    }
    
    /// 刷新所有权限授权状态
    public func refreshStatus() {
        self.isAccessibilityGranted = Self.checkAccessibility()
        self.isScreenCaptureGranted = Self.checkScreenCapture()
        self.isFinderAutomationGranted = Self.probeFinderAutomation() == .granted
    }
    
    /// 纯函数查询辅助功能授权状态
    public static func checkAccessibility() -> Bool {
        return AXIsProcessTrusted()
    }
    
    /// 触发请求辅助功能授权（弹出系统授权对话框）
    @discardableResult
    public func requestAccessibility() -> Bool {
        // 直接使用官方文档约定的选项键字面量：系统全局变量 kAXTrustedCheckOptionPrompt
        // 在 Swift 6 严格并发下属共享可变状态，禁止引用
        let options = [Self.ACCESSIBILITY_PROMPT_OPTION_KEY: true] as CFDictionary
        let granted = AXIsProcessTrustedWithOptions(options)
        self.isAccessibilityGranted = granted
        return granted
    }
    
    /// 纯函数查询屏幕录制授权状态
    public static func checkScreenCapture() -> Bool {
        return CGPreflightScreenCaptureAccess()
    }
    
    /// 触发请求屏幕录制授权（弹出系统录制授权提示）
    @discardableResult
    public func requestScreenCapture() -> Bool {
        let granted = CGRequestScreenCaptureAccess()
        self.isScreenCaptureGranted = granted
        return granted
    }
    
    /// 按权限类型查询授权状态（状态判定按类型收敛于本中心，界面层不做类型分派）
    public func isGranted(_ type: PermissionType) -> Bool {
        switch type {
        case .accessibility:
            return isAccessibilityGranted
        case .screenCapture:
            return isScreenCaptureGranted
        case .finderAutomation:
            return isFinderAutomationGranted
        }
    }
    
    /// 按权限类型发起授权请求（界面层因此无需认识具体权限类型）
    @discardableResult
    public func request(_ type: PermissionType) -> Bool {
        switch type {
        case .accessibility:
            return requestAccessibility()
        case .screenCapture:
            return requestScreenCapture()
        case .finderAutomation:
            return requestFinderAutomation()
        }
    }
    
    /// 访达自动化的探测结果。不弹框。
    public nonisolated static func probeFinderAutomation() -> FinderAutomationProbe {
        let status = finderAutomationStatus(askUser: false)
        switch status {
        case noErr:
            return .granted
        case FINDER_AUTOMATION_DENIED:
            return .denied
        case FINDER_AUTOMATION_NOT_DETERMINED:
            return .notDetermined
        default:
            NSLog("CanopyDeck: 无法确认访达自动化权限 %d", status)
            return .unavailable
        }
    }
    
    /// 还没决定过就弹系统授权框。已经拒绝过则打开系统设置，系统不会再弹第二次。
    @discardableResult
    public func requestFinderAutomation() -> Bool {
        switch Self.probeFinderAutomation() {
        case .granted:
            isFinderAutomationGranted = true
            return true
        case .denied, .unavailable:
            isFinderAutomationGranted = false
            Self.openSystemSettings(for: .finderAutomation)
            return false
        case .notDetermined:
            let granted = Self.finderAutomationStatus(askUser: true) == noErr
            isFinderAutomationGranted = granted
            return granted
        }
    }
    
    /// 命令路径更新缓存。设置页与热键共用这一份状态。
    func noteFinderAutomation(_ granted: Bool) {
        isFinderAutomationGranted = granted
    }

    /// 命令路径上的授权：未决定时弹框，已拒绝时不打开系统设置，只把结果交回调用方。
    nonisolated static func ensureFinderAutomation() -> FinderAutomationProbe {
        let probe = probeFinderAutomation()
        guard probe == .notDetermined else { return probe }
        let granted = finderAutomationStatus(askUser: true) == noErr
        return granted ? .granted : .denied
    }
    
    nonisolated private static func finderAutomationStatus(askUser: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: FINDER_BUNDLE_ID)
        return AEDeterminePermissionToAutomateTarget(
            target.aeDesc,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            askUser
        )
    }
    
    /// 打开系统偏好设置中对应的隐私选项卡
    public static func openSystemSettings(for type: PermissionType) {
        if let url = type.settingsURL {
            NSWorkspace.shared.open(url)
        }
    }
}
