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
///
/// **耳翼槽位契约（两层，别混）**：
/// 1. **需保持一致的量是「槽位」的两段留白**——槽位到岛体可见外边缘、到物理刘海边缘各
///    `FluidTheme.Dimension.WING_CONTENT_PADDING`，且跨紧凑/展开两态恒定。由
///    `IslandLayoutEngine` 自可见体边缘（已退掉 `topEarRadius`）对称起算，与插件无关。
/// 2. **内容在槽内撑满并贴可见外沿**，留白集中到靠刘海一侧。耳翼空间宝贵，**严禁居中**——
///    居中会在内容两侧各摊一大块空白，那是真正的浪费空间。
///
/// 因此 `compactLeadingView` / `compactTrailingView` / `expandedLeadingView` /
/// `expandedTrailingView` 一律只提供**固有尺寸**内容，**严禁**在插件内声明槽内对齐
/// （如 `.frame(maxWidth: .infinity, alignment: .leading/.trailing)`）或自行撑满宽度：
/// 插件内若先撑满宽度，会吃掉整个槽位，使支持层的排布设置形同虚设（曾发生的分层漂移）。
/// 「撑满 + 贴外沿」与溢出兜底（`lineLimit(1) + minimumScaleFactor`）统一由支持层
/// （`PluginLiveSurface` / `IslandHostView`）施加，插件无需自行钳制宽度。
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
