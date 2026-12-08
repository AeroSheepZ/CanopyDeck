import SwiftUI
import CoreGraphics

/// 宿主统一注入的面板切换入口描述（供面板自建跳转引导，面板无需知道目标面板的身份）
public struct IslandSwitchDescriptor: Equatable, Sendable {
    /// 目标面板标识
    public let id: IslandSurfaceID
    /// 切换按钮 SF Symbol 名
    public let iconSystemName: String
    /// 目标面板显示名（用作无障碍标签与引导文案）
    public let name: String
}

/// 插槽填充上下文：宿主向面板提供的通用能力
///
/// 面板借此导航与自我描述，全程无需认识任何其他面板的身份，从而与宿主呈现层保持零耦合。
@MainActor
public struct IslandSurfaceContext {
    /// 本面板当前所在的屏幕标识（面板据此读取本屏几何，例如判断某项偏好是否适用于本屏形态）
    public let displayID: CGDirectDisplayID
    /// 请求切换到指定面板（状态机流转由宿主统一执行）
    public let showSurface: (IslandSurfaceID) -> Void
    /// 当前可从本面板跳转过去的面板列表（已排除当前面板自身）
    public let switchableSurfaces: [IslandSwitchDescriptor]
    
    public init(
        displayID: CGDirectDisplayID,
        showSurface: @escaping (IslandSurfaceID) -> Void,
        switchableSurfaces: [IslandSwitchDescriptor] = []
    ) {
        self.displayID = displayID
        self.showSurface = showSurface
        self.switchableSurfaces = switchableSurfaces
    }
}

/// 灵动岛插槽填充契约
///
/// 左右两侧耳翼槽与刘海下方主槽位构成稳定的通用支持层。插件实况、内嵌设置面板以及未来任何界面，
/// 一律实现本契约接入：宿主呈现层只认契约不认身份，新增面板无需改动任何呈现代码。
@MainActor
public protocol IslandSurface: AnyObject {
    /// 面板显示名（用于宿主统一注入的切换按钮无障碍标签与通用引导文案）
    var displayName: String { get }
    
    /// 展开态期望画幅（宿主据此解析胶囊形变目标，是展开态画幅的唯一来源）
    var preferredExpandedSize: CGSize { get }
    
    /// 展开态左耳翼槽内容（nil 表示该槽留空）
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView?
    
    /// 展开态右耳翼槽内容（nil 表示该槽留空；宿主统一注入的面板切换按钮不在此列）
    func expandedTrailingView(context: IslandSurfaceContext) -> AnyView?
    
    /// 展开态主槽位内容（刘海下方全宽安全区）
    func expandedMainView(context: IslandSurfaceContext) -> AnyView
    
    /// 紧凑态左耳翼槽内容（nil 表示紧凑态该槽留空）
    func compactLeadingView() -> AnyView?
    
    /// 紧凑态右耳翼槽内容（nil 表示紧凑态该槽留空）
    func compactTrailingView() -> AnyView?
    
    /// 紧凑态左耳翼是否存在可展示内容（布局引擎「按内容动态伸缩」的输入之一）
    ///
    /// 默认实现为 `compactLeadingView() != nil`；高频消费方（悬停/Hit-Test）可覆盖为轻量判定，
    /// 避免在热路径上构建 AnyView。**只回答「有没有内容」，不消费任何展示偏好**（展示判定见 `compactWingVisibility(settings:)`）。
    var hasCompactLeadingContent: Bool { get }
    
    /// 紧凑态右耳翼是否存在可展示内容（布局引擎「按内容动态伸缩」的输入之一）
    ///
    /// 默认实现为 `compactTrailingView() != nil`；高频消费方（悬停/Hit-Test）可覆盖为轻量判定。
    /// **只回答「有没有内容」，不消费任何展示偏好**（展示判定见 `compactWingVisibility(settings:)`）。
    var hasCompactTrailingContent: Bool { get }
}

public extension IslandSurface {
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? { nil }
    func expandedTrailingView(context: IslandSurfaceContext) -> AnyView? { nil }
    func compactLeadingView() -> AnyView? { nil }
    func compactTrailingView() -> AnyView? { nil }
    var hasCompactLeadingContent: Bool { compactLeadingView() != nil }
    var hasCompactTrailingContent: Bool { compactTrailingView() != nil }
    
    /// 紧凑态左右耳翼的**最终展示判定**（渲染层、Hit-Test 层与悬停感知层共同的单一出处）
    ///
    /// 每侧展示 = 总开关 `showWingContent` && 该侧子开关 && 该侧存在紧凑内容。
    /// 渲染层与 `InteractionMonitor` 必须以同一判定调用同一布局引擎，任一处不同源，
    /// 都会让某个消费方按错误的耳翼形态计算，表现为「看不见的耳翼照样能唤起」或反之。
    func compactWingVisibility(settings: UserSettings) -> (leading: Bool, trailing: Bool) {
        (
            leading: settings.showWingContent && settings.showLeadingWingContent && hasCompactLeadingContent,
            trailing: settings.showWingContent && settings.showTrailingWingContent && hasCompactTrailingContent
        )
    }
}

/// 可被用户主动唤出的面板
///
/// 声明本契约后，宿主自动在展开态右侧耳翼注入切换按钮，并把它列入其他面板的跳转引导中，
/// 全程无需宿主改动任何一行呈现代码。
@MainActor
public protocol IslandSwitchableSurface: IslandSurface {
    /// 切换按钮的 SF Symbol 名
    var switchIconSystemName: String { get }
}
