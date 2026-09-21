import SwiftUI

/// 插件优先级枚举
public enum PluginPriority: Int, Comparable, Sendable {
    /// 被动状态指示器（如系统网速、时钟）
    case passiveStatus = 100
    /// 实时上下文媒体（如正在播放的音乐/播客）
    case contextualMedia = 200
    /// 物理高频交互（如拖放暂存、来电等）
    case physicalInteraction = 300
    
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 插件元数据描述
public struct PluginManifest: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
    public let iconSystemName: String
    public let priority: PluginPriority
    
    public init(
        id: String,
        name: String,
        description: String = "",
        iconSystemName: String = "cube.fill",
        priority: PluginPriority = .passiveStatus
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.iconSystemName = iconSystemName
        self.priority = priority
    }
}

/// CanopyDeck 插件标准声明式契约（整体主线程隔离，契合 120Hz 渲染树直读铁律）
@MainActor
public protocol CanopyPlugin: AnyObject {
    /// 插件静态描述信息
    var manifest: PluginManifest { get }
    
    /// 紧凑态（Compact）左侧耳翼小部件（可选）
    func compactLeadingView() -> AnyView?
    
    /// 紧凑态（Compact）右侧耳翼小部件（可选）
    func compactTrailingView() -> AnyView?
    
    /// 展开态（Expanded）完整功能面板
    func expandedView() -> AnyView
    
    /// 期望的展开态画幅尺寸（用于宿主底座平滑贴合拉伸）
    var preferredExpandedSize: CGSize { get }
    
    /// 插件当前是否持有实况内容（参与 PluginRegistry 激活仲裁）
    var isEngaged: Bool { get }
    
    /// 灵动岛展开时触发的生命周期通知（按需启动高频资源）
    func onExpand()
    
    /// 灵动岛收起时触发的生命周期通知（按需释放或暂停计时器）
    func onCollapse()
    
    /// 展开态（Expanded）左侧耳翼小部件（可选；nil 时回落宿主默认 Logo/返回按钮）
    func expandedLeadingView() -> AnyView?
    
    /// 展开态（Expanded）右侧耳翼小部件（可选；nil 时回落宿主默认设置/状态按钮）
    func expandedTrailingView() -> AnyView?
}

public extension CanopyPlugin {
    /// 默认视为始终持有实况内容，保持既有插件的仲裁行为不变
    var isEngaged: Bool { true }
    
    func onExpand() {}
    func onCollapse() {}
    func expandedLeadingView() -> AnyView? { nil }
    func expandedTrailingView() -> AnyView? { nil }
}
