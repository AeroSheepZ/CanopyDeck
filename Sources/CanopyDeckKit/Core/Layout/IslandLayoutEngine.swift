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
    /// 胶囊在视口坐标系中的水平起始 X 坐标（刘海屏紧凑态以硬件刘海为锚，左右非对称时精准对齐）
    let capsuleOriginX: CGFloat
    /// 底部圆角半径
    let bottomCornerRadius: CGFloat
    /// 胶囊是否可见并参与交互（平直外接屏未展开常态严格隐藏）
    let isVisible: Bool
    /// 空间分区拓扑模型（三槽安全插槽与刘海避让唯一事实源）
    let spatial: IslandSpatialLayout
    
    /// SwiftUI 不透明度（不可见时取极限小值而非严格 0，缘由见 `FluidTheme.Scale.HIDDEN_OPACITY_FLOOR`）
    var opacity: Double {
        isVisible ? 1.0 : FluidTheme.Scale.HIDDEN_OPACITY_FLOOR
    }
    
    /// 胶囊在 AppKit 窗口坐标系（原点在左下角，y 向上增长）中的交互矩形：以物理刘海为锚、吸顶贴合 (originY = viewportSize.height - capsuleHeight)
    func capsuleRect(inViewportSize viewportSize: CGSize) -> CGRect {
        let originY = viewportSize.height - capsuleHeight
        return CGRect(x: capsuleOriginX, y: originY, width: capsuleWidth, height: capsuleHeight)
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

    /// 展开画幅钳制到视口已有的具名上限。非有限或非正的声明改用默认展开尺寸。
    static func clampedExpandedSize(_ size: CGSize) -> CGSize {
        let width = (size.width.isFinite && size.width > 0)
            ? size.width
            : FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH
        let height = (size.height.isFinite && size.height > 0)
            ? size.height
            : FluidTheme.Dimension.DEFAULT_EXTENDED_HEIGHT
        return CGSize(
            width: min(width, FluidTheme.Dimension.MAX_VIEWPORT_WIDTH),
            height: min(height, FluidTheme.Dimension.VIEWPORT_HEIGHT)
        )
    }

    /// 计算灵动岛胶囊在本屏屏幕坐标系中的有效交互矩形（全局 Cocoa 坐标）
    /// 悬停感知与 Hit-Test 必须同源于此：视图层不得再自行判定 hover，否则悬停意图将出现两个所有者
    static func capsuleScreenRect(
        for geometry: NotchGeometry,
        state: IslandState,
        expandedSize: CGSize,
        isAwakened: Bool = true,
        showsLeadingWingContent: Bool,
        showsTrailingWingContent: Bool
    ) -> CGRect {
        let layout = layout(
            geometry: geometry,
            state: state,
            expandedSize: expandedSize,
            isAwakened: isAwakened,
            showsLeadingWingContent: showsLeadingWingContent,
            showsTrailingWingContent: showsTrailingWingContent
        )
        let viewportFrame = viewportFrame(for: geometry)
        let localRect = layout.interactiveRect(inViewportSize: viewportFrame.size)
        guard !localRect.isEmpty else { return .zero }
        return localRect.offsetBy(dx: viewportFrame.minX, dy: viewportFrame.minY)
    }
    
    /// 计算当前灵动岛布局
    /// - Parameters:
    ///   - geometry: 本屏硬件几何测绘（紧凑宽 = 物理刘海宽 + 左右各自独立的耳翼跨度，见下方计算）
    ///   - state: 本屏交互状态机当前状态
    ///   - expandedSize: 当前激活插件声明的展开态期望尺寸
    ///   - isAwakened: 是否已完成冷启动流体唤醒（未唤醒时物理刘海屏胶囊隐匿于刘海硬件死区之内）
    ///   - showsLeadingWingContent: 紧凑态左耳翼是否展示内容（单一来源：`IslandSurface.compactWingVisibility(settings:)`）。
    ///   - showsTrailingWingContent: 紧凑态右耳翼是否展示内容（单一来源：同上）。
    ///     故意**不给默认值**：这是偏好驱动几何的入参，任何调用点都必须显式表态，
    ///     否则「偏好忘记下达、耳翼静默常驻」这类缺陷会重新出现
    static func layout(
        geometry: NotchGeometry,
        state: IslandState,
        expandedSize: CGSize,
        isAwakened: Bool = true,
        showsLeadingWingContent: Bool,
        showsTrailingWingContent: Bool
    ) -> IslandLayout {
        let isExpanded = state.isExpanded
        
        let leadingSpan: CGFloat
        let trailingSpan: CGFloat
        let compactWidth: CGFloat
        let compactHeight: CGFloat
        if geometry.hasPhysicalNotch {
            // 左右耳翼各自独立伸缩：该侧「唤醒完成 && 展示判定为真」才延伸一个 EAR_WING_SPAN，
            // 否则该侧跨度归零。胶囊宽度 = 物理刘海宽 + 左跨度 + 右跨度，两侧全收拢时与物理刘海全等宽
            // （与冷启动隐匿态 AGENTS.md 2.11 收敛到同一几何目标）。
            // 耳翼是紧凑态插件内容的**唯一**落点：无内容可承载的一侧没有任何存在理由。
            // 判定唯一定夺于布局引擎的入参，严禁在渲染层或交互层另立同义判定。
            leadingSpan = (isAwakened && showsLeadingWingContent)
                ? FluidTheme.Dimension.EAR_WING_SPAN
                : 0
            trailingSpan = (isAwakened && showsTrailingWingContent)
                ? FluidTheme.Dimension.EAR_WING_SPAN
                : 0
            compactWidth = geometry.physicalNotchRect.width + leadingSpan + trailingSpan
            compactHeight = geometry.statusBarHeight
        } else {
            leadingSpan = 0
            trailingSpan = 0
            compactWidth = geometry.compactIslandWidth
            compactHeight = geometry.statusBarHeight
        }
        
        let expanded = Self.clampedExpandedSize(expandedSize)
        let capsuleWidth = isExpanded ? expanded.width : compactWidth
        let capsuleHeight = isExpanded ? expanded.height : compactHeight
        let cornerRadius = isExpanded
            ? FluidTheme.CornerRadius.EXTENDED_BOTTOM
            : FluidTheme.CornerRadius.COMPACT_BOTTOM
        let isVisible = geometry.hasPhysicalNotch || isExpanded
        let viewportWidth = min(geometry.screenFrame.width, FluidTheme.Dimension.MAX_VIEWPORT_WIDTH)
        let capsuleOriginX: CGFloat
        if geometry.hasPhysicalNotch && !isExpanded {
            // 紧凑态以物理刘海为锚：视口内硬件刘海绝对水平居中，胶囊左缘自刘海左缘向左延伸 leadingSpan
            let notchWidth = geometry.physicalNotchRect.width
            let notchXInViewport = (viewportWidth - notchWidth) / 2.0
            capsuleOriginX = notchXInViewport - leadingSpan
        } else {
            // 展开态或平直屏：胶囊在视口内整体居中
            capsuleOriginX = (viewportWidth - capsuleWidth) / 2.0
        }
        
        let spatial = calculateSpatialLayout(
            capsuleWidth: capsuleWidth,
            capsuleHeight: capsuleHeight,
            geometry: geometry,
            isExpanded: isExpanded,
            leadingWingSpan: leadingSpan,
            trailingWingSpan: trailingSpan
        )
        
        return IslandLayout(
            capsuleWidth: capsuleWidth,
            capsuleHeight: capsuleHeight,
            capsuleOriginX: capsuleOriginX,
            bottomCornerRadius: cornerRadius,
            isVisible: isVisible,
            spatial: spatial
        )
    }
    
    /// 计算非对称多区拓扑安全空间
    /// - Parameters:
    ///   - leadingWingSpan / trailingWingSpan: 紧凑态左右耳翼各自的实际延伸跨度（0 或 `EAR_WING_SPAN`）。
    ///     紧凑态以**物理刘海为锚**（刘海左缘即左跨度起点，左右可不对称）；展开态不消费这两个参数，
    ///     展开画幅大、两翼对称分配，保持胶囊居中。
    static func calculateSpatialLayout(
        capsuleWidth: CGFloat,
        capsuleHeight: CGFloat,
        geometry: NotchGeometry,
        isExpanded: Bool,
        leadingWingSpan: CGFloat = 0,
        trailingWingSpan: CGFloat = 0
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
            // 紧凑态以物理刘海为锚：刘海左缘位于左跨度起点（左右可不对称，见 layout 的跨度计算）；
            // 展开态保持胶囊居中、两翼对称分配（isExpanded 时不消费 span 参数）。
            let notchX = isExpanded ? (capsuleWidth - notchWidth) / 2.0 : leadingWingSpan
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
