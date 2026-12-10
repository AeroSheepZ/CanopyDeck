import SwiftUI
import CoreGraphics

/// 插槽填充上下文：面板拿到本屏标识，不认识其他面板。
@MainActor
public struct IslandSurfaceContext {
    /// 本面板当前所在的屏幕标识
    public let displayID: CGDirectDisplayID

    public init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }
}

/// 灵动岛插槽填充契约
///
/// 左右两侧耳翼槽与刘海下方主槽位构成稳定的通用支持层。宿主呈现层只认契约不认身份。
@MainActor
public protocol IslandSurface: AnyObject {
    /// 展开态期望画幅（宿主据此解析胶囊形变目标，是展开态画幅的唯一来源）
    var preferredExpandedSize: CGSize { get }

    /// 展开态左耳翼槽内容（nil 表示该槽留空）
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView?

    /// 展开态右耳翼槽内容（nil 表示该槽留空）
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
