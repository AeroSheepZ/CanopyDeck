import Foundation
import CoreGraphics

/// 灵动岛局部坐标系下的空间分区拓扑（原点为胶囊左上角 (0, 0)，X 向右，Y 向下）
public struct IslandSpatialLayout: Equatable, Sendable {
    /// 胶囊总体画幅尺寸
    public let capsuleSize: CGSize
    /// 物理刘海硬件绝对盲区（在此范围内的像素将被硬件黑块遮挡；平直屏为 .zero）
    public let hardwareNotchBounds: CGRect
    /// 左耳翼可用安全区域（紧凑态放置状态图标，展开态放置标题/返回/徽标）
    public let leadingWingBounds: CGRect
    /// 右耳翼可用安全区域（紧凑态放置微型状态，展开态放置快捷操作/设置入口）
    public let trailingWingBounds: CGRect
    /// 刘海下方安全内容区（卡片主视口与展开面板安全停靠区）
    public let subNotchContentBounds: CGRect
    /// 是否具有物理刘海
    public let hasPhysicalNotch: Bool
    /// 是否处于展开状态
    public let isExpanded: Bool
}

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
    /// 空间分区拓扑模型（三槽安全插槽与刘海避让唯一事实源）
    let spatial: IslandSpatialLayout
    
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
    /// 计算常驻吸顶视口在本屏屏幕坐标系（Cocoa，原点左下、Y 向上）中的 Frame
    /// 视口尺寸恒定不随交互态变化，由 2.2 常驻吸顶视口决定；渲染、Hit-Test 与悬停感知共同消费此唯一事实
    static func viewportFrame(for geometry: NotchGeometry) -> CGRect {
        let screenFrame = geometry.screenFrame
        let viewportWidth = min(screenFrame.width, FluidTheme.Dimension.MAX_VIEWPORT_WIDTH)
        let viewportHeight = FluidTheme.Dimension.VIEWPORT_HEIGHT
        let originX = screenFrame.minX + (screenFrame.width - viewportWidth) / 2.0
        let originY = screenFrame.maxY - viewportHeight
        return CGRect(x: originX, y: originY, width: viewportWidth, height: viewportHeight)
    }
    
    /// 计算灵动岛胶囊在本屏屏幕坐标系中的有效交互矩形（全局 Cocoa 坐标）
    /// 悬停感知与 Hit-Test 必须同源于此：视图层不得再自行判定 hover，否则悬停意图将出现两个所有者
    static func capsuleScreenRect(
        for geometry: NotchGeometry,
        state: IslandState,
        expandedSize: CGSize,
        isAwakened: Bool = true,
        showsWingContent: Bool
    ) -> CGRect {
        let layout = layout(
            geometry: geometry,
            state: state,
            expandedSize: expandedSize,
            isAwakened: isAwakened,
            showsWingContent: showsWingContent
        )
        let viewportFrame = viewportFrame(for: geometry)
        let localRect = layout.interactiveRect(inViewportSize: viewportFrame.size)
        guard !localRect.isEmpty else { return .zero }
        return localRect.offsetBy(dx: viewportFrame.minX, dy: viewportFrame.minY)
    }
    
    /// 计算当前灵动岛布局
    /// - Parameters:
    ///   - geometry: 本屏硬件几何测绘（耳翼延伸态紧凑宽唯一来源为 `NotchGeometry.compactIslandWidth`，耳翼收拢态为 `physicalNotchRect.width`）
    ///   - state: 本屏交互状态机当前状态
    ///   - expandedSize: 当前激活插件声明的展开态期望尺寸
    ///   - isAwakened: 是否已完成冷启动流体唤醒（未唤醒时物理刘海屏胶囊隐匿于刘海硬件死区之内）
    ///   - showsWingContent: 紧凑态是否延伸耳翼承载插件内容（唯一来源：`UserSettings.showWingContent`）。
    ///     故意**不给默认值**：这是偏好驱动几何的入参，任何调用点都必须显式表态，
    ///     否则「偏好忘记下达、耳翼静默常驻」这类缺陷会重新出现
    ///   - showsWingContent: 紧凑态是否延伸耳翼承载插件内容（唯一来源：`UserSettings.showWingContent`）。
    ///     故意**不给默认值**：这是偏好驱动几何的入参，任何调用点都必须显式表态，
    ///     否则「偏好忘记下达、耳翼静默常驻」这类缺陷会重新出现
    static func layout(
        geometry: NotchGeometry,
        state: IslandState,
        expandedSize: CGSize,
        isAwakened: Bool = true,
        showsWingContent: Bool
    ) -> IslandLayout {
        let isExpanded = state.isExpanded
        
        let compactWidth: CGFloat
        let compactHeight: CGFloat
        if geometry.hasPhysicalNotch {
            // 耳翼是紧凑态插件内容的**唯一**落点：无内容可承载时耳翼没有任何存在理由，
            // 胶囊必须收拢至物理刘海宽度——与冷启动隐匿态（AGENTS.md 2.11）收敛到同一几何目标。
            // 因此两种情形共用一条判定，严禁拆成两处各自书写。
            compactWidth = (isAwakened && showsWingContent)
                ? geometry.compactIslandWidth
                : geometry.physicalNotchRect.width
            compactHeight = geometry.statusBarHeight
        } else {
            compactWidth = geometry.compactIslandWidth
            compactHeight = geometry.statusBarHeight
        }
        
        let capsuleWidth = isExpanded ? expandedSize.width : compactWidth
        let capsuleHeight = isExpanded ? expandedSize.height : compactHeight
        let cornerRadius = isExpanded
            ? FluidTheme.CornerRadius.EXTENDED_BOTTOM
            : FluidTheme.CornerRadius.COMPACT_BOTTOM
        let isVisible = geometry.hasPhysicalNotch || isExpanded
        
        let spatial = calculateSpatialLayout(
            capsuleWidth: capsuleWidth,
            capsuleHeight: capsuleHeight,
            geometry: geometry,
            isExpanded: isExpanded
        )
        
        return IslandLayout(
            capsuleWidth: capsuleWidth,
            capsuleHeight: capsuleHeight,
            bottomCornerRadius: cornerRadius,
            isVisible: isVisible,
            spatial: spatial
        )
    }
    
    /// 计算非对称多区拓扑安全空间
    static func calculateSpatialLayout(
        capsuleWidth: CGFloat,
        capsuleHeight: CGFloat,
        geometry: NotchGeometry,
        isExpanded: Bool
    ) -> IslandSpatialLayout {
        let capsuleSize = CGSize(width: capsuleWidth, height: capsuleHeight)
        
        guard capsuleWidth > 0 && capsuleHeight > 0 else {
            return IslandSpatialLayout(
                capsuleSize: .zero,
                hardwareNotchBounds: .zero,
                leadingWingBounds: .zero,
                trailingWingBounds: .zero,
                subNotchContentBounds: .zero,
                hasPhysicalNotch: geometry.hasPhysicalNotch,
                isExpanded: isExpanded
            )
        }
        
        if geometry.hasPhysicalNotch {
            let notchWidth = geometry.physicalNotchRect.width
            let notchHeight = geometry.statusBarHeight
            let notchX = (capsuleWidth - notchWidth) / 2.0
            let hardwareNotchBounds = CGRect(x: notchX, y: 0, width: notchWidth, height: notchHeight)
            
            // 耳翼内容留白：到可见外边缘与到物理刘海边缘等宽，且紧凑/展开两态同值，视觉才统一。
            // 可见外边缘位于标称胶囊框内侧一个喇叭弧半径处（底座主竖边取 minX + topEarRadius），
            // 故外侧起点必须先退掉 earRadius——否则留白会被喇叭弧整段吃掉（紧凑态曾因此实际为 0）。
            let earRadius = FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch: geometry.hasPhysicalNotch)
            let contentPadding = FluidTheme.Dimension.WING_CONTENT_PADDING
            
            // 左耳翼：自可见体左边缘内侧留白处，延至硬件刘海左边缘的留白处
            let leadingWingBounds = CGRect(
                x: earRadius + contentPadding,
                y: 0,
                width: max(0, notchX - earRadius - contentPadding * 2.0),
                height: notchHeight
            )
            
            // 右耳翼：与左耳翼镜像对称，宽度对任意胶囊宽度自适应，左右严格恒等
            let trailingX = notchX + notchWidth + contentPadding
            let trailingWingBounds = CGRect(
                x: trailingX,
                y: 0,
                width: max(0, capsuleWidth - earRadius - contentPadding - trailingX),
                height: notchHeight
            )
            
            // 刘海下方主安全区（仅在展开态下存在延伸）
            let subNotchContentBounds: CGRect
            if isExpanded {
                let topInset = notchHeight + FluidTheme.Dimension.NOTCH_CONTENT_SPACING
                let horizontalPadding = FluidTheme.Dimension.EXPANDED_HORIZONTAL_PADDING
                let bottomPadding = FluidTheme.Dimension.EXPANDED_BOTTOM_PADDING
                let availableWidth = max(0, capsuleWidth - (horizontalPadding * 2.0))
                let availableHeight = max(0, capsuleHeight - topInset - bottomPadding)
                subNotchContentBounds = CGRect(
                    x: horizontalPadding,
                    y: topInset,
                    width: availableWidth,
                    height: availableHeight
                )
            } else {
                subNotchContentBounds = .zero
            }
            
            return IslandSpatialLayout(
                capsuleSize: capsuleSize,
                hardwareNotchBounds: hardwareNotchBounds,
                leadingWingBounds: leadingWingBounds,
                trailingWingBounds: trailingWingBounds,
                subNotchContentBounds: subNotchContentBounds,
                hasPhysicalNotch: true,
                isExpanded: isExpanded
            )
        } else {
            // 外接平直显示器：无物理硬件刘海死区，展开态从顶部舒适内边距平滑下延
            let hardwareNotchBounds = CGRect.zero
            
            if isExpanded {
                // 平直屏顶部条带：虽然没有硬件刘海需要避让，但左右耳翼槽**必须存在**——
                // 它是返回按钮、插件面孔与面板切换入口（设置齿轮）的唯一落点。
                // 归零会让外接屏展开态彻底失去设置入口，属不可接受的不可达缺陷。
                let headerHeight = FluidTheme.Dimension.FLAT_HEADER_HEIGHT
                let contentPadding = FluidTheme.Dimension.WING_CONTENT_PADDING
                let halfWidth = capsuleWidth / 2.0
                let wingWidth = max(0, halfWidth - contentPadding * 2.0)
                
                let leadingWingBounds = CGRect(
                    x: contentPadding,
                    y: 0,
                    width: wingWidth,
                    height: headerHeight
                )
                // 右耳翼与左耳翼严格镜像：两槽等宽，且到胶囊两侧可见边缘留白同值
                let trailingWingBounds = CGRect(
                    x: halfWidth + contentPadding,
                    y: 0,
                    width: wingWidth,
                    height: headerHeight
                )
                
                let topInset = headerHeight + FluidTheme.Dimension.NOTCH_CONTENT_SPACING
                let horizontalPadding = FluidTheme.Dimension.EXPANDED_HORIZONTAL_PADDING
                let bottomPadding = FluidTheme.Dimension.EXPANDED_BOTTOM_PADDING
                let availableWidth = max(0, capsuleWidth - (horizontalPadding * 2.0))
                let availableHeight = max(0, capsuleHeight - topInset - bottomPadding)
                
                let subNotchContentBounds = CGRect(
                    x: horizontalPadding,
                    y: topInset,
                    width: availableWidth,
                    height: availableHeight
                )
                
                return IslandSpatialLayout(
                    capsuleSize: capsuleSize,
                    hardwareNotchBounds: hardwareNotchBounds,
                    leadingWingBounds: leadingWingBounds,
                    trailingWingBounds: trailingWingBounds,
                    subNotchContentBounds: subNotchContentBounds,
                    hasPhysicalNotch: false,
                    isExpanded: true
                )
            } else {
                return IslandSpatialLayout(
                    capsuleSize: .zero,
                    hardwareNotchBounds: .zero,
                    leadingWingBounds: .zero,
                    trailingWingBounds: .zero,
                    subNotchContentBounds: .zero,
                    hasPhysicalNotch: false,
                    isExpanded: false
                )
            }
        }
    }
}
