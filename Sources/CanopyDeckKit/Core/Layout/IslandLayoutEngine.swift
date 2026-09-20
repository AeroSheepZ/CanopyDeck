import Foundation
import CoreGraphics

/// 灵动岛布局结果：渲染层（SwiftUI）与 Hit-Test 层（AppKit）共同消费的唯一事实
struct IslandLayout: Equatable, Sendable {
    /// 胶囊有效宽度
    let capsuleWidth: CGFloat
    /// 胶囊有效高度
    let capsuleHeight: CGFloat
    /// 底部圆角半径
    let bottomCornerRadius: CGFloat
    /// 胶囊是否可见并参与交互（平直外接屏未展开常态严格隐藏）
    let isVisible: Bool
    
    /// SwiftUI 不透明度（不可见时严格为 0，不制造视觉污染）
    var opacity: Double {
        return isVisible ? 1.0 : 0.0
    }
    
    /// 胶囊在 AppKit 窗口坐标系（原点在左下角，y 向上增长）中的交互矩形：水平居中、吸顶贴合 (originY = viewportSize.height - capsuleHeight)
    func capsuleRect(inViewportSize viewportSize: CGSize) -> CGRect {
        let originX = (viewportSize.width - capsuleWidth) / 2.0
        let originY = viewportSize.height - capsuleHeight
        return CGRect(x: originX, y: originY, width: capsuleWidth, height: capsuleHeight)
    }
    
    /// Hit-Test 有效交互区：不可见时严格归零，透明区域 100% 物理穿透底层应用
    func interactiveRect(inViewportSize viewportSize: CGSize) -> CGRect {
        guard isVisible else { return .zero }
        return capsuleRect(inViewportSize: viewportSize)
    }
}

/// 灵动岛布局引擎：纯函数计算，消灭渲染与 Hit-Test 双份算法的漂移风险
enum IslandLayoutEngine {
    /// 计算当前灵动岛布局
    /// - Parameters:
    ///   - geometry: 本屏硬件几何测绘（紧凑宽唯一来源为 NotchGeometry.compactIslandWidth）
    ///   - state: 本屏交互状态机当前状态
    ///   - expandedSize: 当前激活插件声明的展开态期望尺寸
    static func layout(
        geometry: NotchGeometry,
        state: IslandState,
        expandedSize: CGSize
    ) -> IslandLayout {
        let isExpanded = state.isExpanded
        
        let capsuleWidth = isExpanded ? expandedSize.width : geometry.compactIslandWidth
        let capsuleHeight = isExpanded ? expandedSize.height : geometry.statusBarHeight
        let cornerRadius = isExpanded
            ? FluidTheme.CornerRadius.EXTENDED_BOTTOM
            : FluidTheme.CornerRadius.COMPACT_BOTTOM
        let isVisible = geometry.hasPhysicalNotch || isExpanded
        
        return IslandLayout(
            capsuleWidth: capsuleWidth,
            capsuleHeight: capsuleHeight,
            bottomCornerRadius: cornerRadius,
            isVisible: isVisible
        )
    }
}
