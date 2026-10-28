import Foundation

/// 系统权限类型定义
public enum PermissionType: String, Sendable, CaseIterable, Identifiable {
    /// 辅助功能权限（用于事件物理穿透判定与全局输入模拟）
    case accessibility
    /// 屏幕录制权限（用于窗口图元捕获与刘海原生状态项渲染）
    case screenCapture
    /// 自动化权限：由宿主代插件读取访达当前窗口的目标路径
    case finderAutomation
    
    public var id: String { rawValue }
    
    /// 人类可读名称
    public var displayName: String {
        switch self {
        case .accessibility:
            return String(localized: "辅助功能", bundle: .module)
        case .screenCapture:
            return String(localized: "屏幕录制", bundle: .module)
        case .finderAutomation:
            return String(localized: "自动化（Finder）", bundle: .module)
        }
    }
    
    /// 权限功能说明（严格如实描述当前版本的实际用途，严禁为未落地的能力预支说辞）
    public var explanation: String {
        switch self {
        case .accessibility:
            return String(localized: "用于感知全局光标位置，驱动顶边缘碰顶与悬停唤出。", bundle: .module)
        case .screenCapture:
            return String(localized: "当前版本尚无截图类能力，仅保留状态探针，不会索取授权。", bundle: .module)
        case .finderAutomation:
            return String(localized: "用于读取当前访达窗口里选中的文件或目录；没有选中项时读取窗口正在显示的目录。", bundle: .module)
        }
    }
    
    /// 当前版本是否存在消费本权限的功能点
    ///
    /// 本标记是「设置面板是否呈现该权限」的唯一依据：无消费点的权限一律不得向用户索取授权，
    /// 否则等于为一个用不到的能力弹系统授权框（AGENTS.md 2.7）。
    /// 维护纪律：新增屏幕捕获类能力时须同步置 true，并让设置面板自动露出该行。
    public var isConsumedByCurrentBuild: Bool {
        switch self {
        case .accessibility:
            return true
        case .screenCapture:
            return false
        case .finderAutomation:
            return true
        }
    }
    
    /// 设置面板应当呈现的权限（即当前版本真正依赖的权限，按枚举声明顺序）
    public static var presentedInSettings: [PermissionType] {
        return allCases.filter { $0.isConsumedByCurrentBuild }
    }
    
    /// 打开 macOS 系统偏好设置隐私页面的深层跳转 URL
    public var settingsURL: URL? {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .screenCapture:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case .finderAutomation:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        }
    }
}


