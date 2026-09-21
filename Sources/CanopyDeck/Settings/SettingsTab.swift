import Foundation

/// 灵动岛内嵌设置面板的导航分组
enum SettingsTab: String, CaseIterable, Identifiable {
    /// 偏好：交互时序、唤出行为与外观呈现
    case preferences = "偏好"
    /// 插件：启用状态与优先级仲裁视图
    case plugins = "插件"
    /// 系统：权限状态、通用选项与关于信息
    case system = "系统"
    
    var id: String { rawValue }
    
    /// 分组图标（系统符号名，供导航与空态复用）
    var iconSystemName: String {
        switch self {
        case .preferences:
            return "slider.horizontal.3"
        case .plugins:
            return "puzzlepiece.extension"
        case .system:
            return "gearshape"
        }
    }
}
