import Foundation

/// 系统权限类型定义
public enum PermissionType: String, Sendable, CaseIterable, Identifiable {
    /// 辅助功能权限（用于事件物理穿透判定与全局输入模拟）
    case accessibility
    /// 屏幕录制权限（用于窗口图元捕获与刘海原生状态项渲染）
    case screenCapture
    
    public var id: String { rawValue }
    
    /// 人类可读名称
    public var displayName: String {
        switch self {
        case .accessibility:
            return "辅助功能"
        case .screenCapture:
            return "屏幕录制"
        }
    }
    
    /// 权限功能说明
    public var explanation: String {
        switch self {
        case .accessibility:
            return "用于感知全局窗口拓扑与菜单项事件响应。"
        case .screenCapture:
            return "用于无感截取菜单栏状态项并进行 GPU 实时流体渲染。"
        }
    }
    
    /// 打开 macOS 系统偏好设置隐私页面的深层跳转 URL
    public var settingsURL: URL? {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .screenCapture:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
    }
}

/// 权限授权状态
public enum PermissionStatus: String, Sendable, Equatable {
    /// 已获得系统授权
    case granted
    /// 尚未获得系统授权
    case denied
}
