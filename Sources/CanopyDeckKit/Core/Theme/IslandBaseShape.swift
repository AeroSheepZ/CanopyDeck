import SwiftUI

/// 刘海形状路径构建器：NotchShape 与 NotchBorderShape 的唯一事实来源
private enum NotchPathBuilder {
    /// 构建刘海底座路径
    /// - Parameters:
    ///   - rect: 目标矩形
    ///   - bottomCornerRadius: 底部圆角半径
    ///   - topEarRadius: 顶部喇叭弧半径
    ///   - closesTopEdge: 是否闭合顶部吸顶边缘（填充形状闭合，描边形状开口避免顶边反光白线）
    static func path(in rect: CGRect, bottomCornerRadius: CGFloat, topEarRadius: CGFloat, closesTopEdge: Bool) -> Path {
        var path = Path()
        let clampedBottomRadius = max(0, min(bottomCornerRadius, rect.height / 2))
        let clampedTopEarRadius = max(0, min(topEarRadius, FluidTheme.CornerRadius.TOP_EAR_MAX))
        
        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY
        
        // 1. 左上喇叭口最外缘
        path.move(to: CGPoint(x: minX, y: minY))
        
        // 2. 左上喇叭口向内凹平滑过渡
        if clampedTopEarRadius > 0 {
            path.addCurve(
                to: CGPoint(x: minX + clampedTopEarRadius, y: minY + clampedTopEarRadius),
                control1: CGPoint(x: minX + clampedTopEarRadius * 0.55, y: minY),
                control2: CGPoint(x: minX + clampedTopEarRadius, y: minY + clampedTopEarRadius * 0.45)
            )
        }
        
        // 3. 左侧主边缘向下
        path.addLine(to: CGPoint(x: minX + clampedTopEarRadius, y: maxY - clampedBottomRadius))
        
        // 4. 左下连续曲率平滑圆角
        if clampedBottomRadius > 0 {
            path.addCurve(
                to: CGPoint(x: minX + clampedTopEarRadius + clampedBottomRadius, y: maxY),
                control1: CGPoint(x: minX + clampedTopEarRadius, y: maxY - clampedBottomRadius * 0.45),
                control2: CGPoint(x: minX + clampedTopEarRadius + clampedBottomRadius * 0.45, y: maxY)
            )
        }
        
        // 5. 底部平直主边缘
        path.addLine(to: CGPoint(x: maxX - clampedTopEarRadius - clampedBottomRadius, y: maxY))
        
        // 6. 右下连续曲率平滑圆角
        if clampedBottomRadius > 0 {
            path.addCurve(
                to: CGPoint(x: maxX - clampedTopEarRadius, y: maxY - clampedBottomRadius),
                control1: CGPoint(x: maxX - clampedTopEarRadius - clampedBottomRadius * 0.45, y: maxY),
                control2: CGPoint(x: maxX - clampedTopEarRadius, y: maxY - clampedBottomRadius * 0.45)
            )
        }
        
        // 7. 右侧主边缘向上
        path.addLine(to: CGPoint(x: maxX - clampedTopEarRadius, y: minY + clampedTopEarRadius))
        
        // 8. 右上喇叭口向外展平滑过渡
        if clampedTopEarRadius > 0 {
            path.addCurve(
                to: CGPoint(x: maxX, y: minY),
                control1: CGPoint(x: maxX - clampedTopEarRadius, y: minY + clampedTopEarRadius * 0.45),
                control2: CGPoint(x: maxX - clampedTopEarRadius * 0.55, y: minY)
            )
        }
        
        // 9. 顶部吸顶边缘闭合（仅填充形状需要）
        if closesTopEdge {
            path.addLine(to: CGPoint(x: minX, y: minY))
            path.closeSubpath()
        }
        
        return path
    }
}

/// 物理级刘海闭合形状：纯黑吸光底座填充
struct NotchShape: Shape {
    var bottomCornerRadius: CGFloat
    var topEarRadius: CGFloat
    
    var animatableData: CGFloat {
        get { bottomCornerRadius }
        set { bottomCornerRadius = newValue }
    }
    
    init(
        bottomCornerRadius: CGFloat = FluidTheme.CornerRadius.COMPACT_BOTTOM,
        topEarRadius: CGFloat = FluidTheme.CornerRadius.TOP_EAR
    ) {
        self.bottomCornerRadius = bottomCornerRadius
        self.topEarRadius = topEarRadius
    }
    
    func path(in rect: CGRect) -> Path {
        return NotchPathBuilder.path(
            in: rect,
            bottomCornerRadius: bottomCornerRadius,
            topEarRadius: topEarRadius,
            closesTopEdge: true
        )
    }
    
    /// 由灵动岛底座度量构建填充形状
    ///
    /// 顶部喇叭弧半径经 `FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch:)` 唯一定夺——
    /// 底座填充、描边与内容裁剪一律经此构建，耳翼布局留白亦消费同一判定，严禁各自重算导致轮廓漂移。
    init(cornerRadius: CGFloat, hasPhysicalNotch: Bool) {
        self.init(
            bottomCornerRadius: cornerRadius,
            topEarRadius: FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch: hasPhysicalNotch)
        )
    }
}

/// 刘海下半部与侧边缘描边形状（顶部贴屏平直开口，绝无顶边反光白线）
struct NotchBorderShape: Shape {
    var bottomCornerRadius: CGFloat
    var topEarRadius: CGFloat
    
    var animatableData: CGFloat {
        get { bottomCornerRadius }
        set { bottomCornerRadius = newValue }
    }
    
    init(
        bottomCornerRadius: CGFloat = FluidTheme.CornerRadius.COMPACT_BOTTOM,
        topEarRadius: CGFloat = FluidTheme.CornerRadius.TOP_EAR
    ) {
        self.bottomCornerRadius = bottomCornerRadius
        self.topEarRadius = topEarRadius
    }
    
    func path(in rect: CGRect) -> Path {
        return NotchPathBuilder.path(
            in: rect,
            bottomCornerRadius: bottomCornerRadius,
            topEarRadius: topEarRadius,
            closesTopEdge: false
        )
    }
    
    /// 由灵动岛底座度量构建描边形状（耳半径判定与 `NotchShape` 同源）
    init(cornerRadius: CGFloat, hasPhysicalNotch: Bool) {
        self.init(
            bottomCornerRadius: cornerRadius,
            topEarRadius: FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch: hasPhysicalNotch)
        )
    }
}

/// 统一灵动岛流体底座视图
struct IslandBaseShape: View {
    let cornerRadius: CGFloat
    let hasPhysicalNotch: Bool
    /// 胶囊与物理刘海等宽（耳翼全收）时纯黑隐匿。
    let matchesHardwareDeadZone: Bool
    /// 展开态：主槽用实心 `BACKGROUND`，禁止把紧凑耳翼水平黑带拉通整颗胶囊。
    let isExpanded: Bool
    /// 紧凑耳翼渐变：硬件死区左缘 / 胶囊宽（0…1）。
    let voidLeadingStop: CGFloat
    /// 紧凑耳翼渐变：硬件死区右缘 / 胶囊宽（0…1）。
    let voidTrailingStop: CGFloat
    /// 展开态顶上盖住物理刘海的矩形（局部坐标）；无刘海时为零。
    let hardwareNotchBounds: CGRect
    
    init(
        cornerRadius: CGFloat = FluidTheme.CornerRadius.COMPACT_BOTTOM,
        hasPhysicalNotch: Bool = true,
        matchesHardwareDeadZone: Bool = false,
        isExpanded: Bool = false,
        voidLeadingStop: CGFloat = 0,
        voidTrailingStop: CGFloat = 1,
        hardwareNotchBounds: CGRect = .zero
    ) {
        self.cornerRadius = cornerRadius
        self.hasPhysicalNotch = hasPhysicalNotch
        self.matchesHardwareDeadZone = matchesHardwareDeadZone
        self.isExpanded = isExpanded
        self.voidLeadingStop = voidLeadingStop
        self.voidTrailingStop = voidTrailingStop
        self.hardwareNotchBounds = hardwareNotchBounds
    }
    
    var body: some View {
        ZStack {
            if matchesHardwareDeadZone {
                NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .fill(FluidTheme.ColorPalette.HARDWARE_VOID)
            } else if isExpanded {
                // 展开：整颗胶囊跟外观色；只在顶上硬件死区盖黑，避免黑带竖直贯穿实况页。
                NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .fill(FluidTheme.ColorPalette.BACKGROUND)
                if hardwareNotchBounds.width > 0, hardwareNotchBounds.height > 0 {
                    Rectangle()
                        .fill(FluidTheme.ColorPalette.HARDWARE_VOID)
                        .frame(width: hardwareNotchBounds.width, height: hardwareNotchBounds.height)
                        .position(
                            x: hardwareNotchBounds.midX,
                            y: hardwareNotchBounds.midY
                        )
                }
            } else {
                // 紧凑伸出：底层黑 + 水平渐变（中心对齐物理刘海，外沿跟外观）。
                NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .fill(FluidTheme.ColorPalette.HARDWARE_VOID)
                NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .fill(
                        FluidTheme.ColorPalette.capsuleFillGradient(
                            voidLeadingStop: voidLeadingStop,
                            voidTrailingStop: voidTrailingStop
                        )
                    )
            }

            // 收拢隐匿态不描边，避免硬件死区露边。
            if !matchesHardwareDeadZone {
                NotchBorderShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .stroke(
                        FluidTheme.ColorPalette.BORDER_GRADIENT,
                        style: StrokeStyle(
                            lineWidth: FluidTheme.Dimension.BORDER_LINE_WIDTH,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
            }
        }
    }
}
