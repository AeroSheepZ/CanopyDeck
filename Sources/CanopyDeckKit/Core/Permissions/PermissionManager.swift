import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import Observation

/// 统一系统权限检测与引导管理中心
@Observable
@MainActor
public final class PermissionManager {
    public static let shared = PermissionManager()
    
    /// 辅助功能授权请求选项键（AXIsProcessTrustedWithOptions 官方约定键名）
    private static let ACCESSIBILITY_PROMPT_OPTION_KEY = "AXTrustedCheckOptionPrompt"
    
    /// 辅助功能权限状态
    public private(set) var isAccessibilityGranted: Bool = false
    /// 屏幕录制权限状态
    public private(set) var isScreenCaptureGranted: Bool = false
    
    /// 是否已具备全部核心权限
    public var hasAllRequiredPermissions: Bool {
        return isAccessibilityGranted && isScreenCaptureGranted
    }
    
    public init() {
        refreshStatus()
    }
    
    /// 刷新所有权限授权状态
    public func refreshStatus() {
        self.isAccessibilityGranted = Self.checkAccessibility()
        self.isScreenCaptureGranted = Self.checkScreenCapture()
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
    
    /// 打开系统偏好设置中对应的隐私选项卡
    public static func openSystemSettings(for type: PermissionType) {
        if let url = type.settingsURL {
            NSWorkspace.shared.open(url)
        }
    }
}
