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
    /// 内弧到外弧的填色层数。每一层边界都是同一条曲线，纯黑停在内弧上。
    private static let joinFadeSteps = 32

    let cornerRadius: CGFloat
    let hasPhysicalNotch: Bool
    /// 胶囊与物理刘海等宽（耳翼全收）时纯黑隐匿。
    let matchesHardwareDeadZone: Bool
    /// 展开态：主槽用实心 `BACKGROUND`，黑带只留在顶上硬件那一条，不拉通主槽。
    let isExpanded: Bool
    /// 紧凑耳翼渐变：硬件死区左缘 / 胶囊宽（0…1）。
    let voidLeadingStop: CGFloat
    /// 紧凑耳翼渐变：硬件死区右缘 / 胶囊宽（0…1）。
    let voidTrailingStop: CGFloat
    /// 展开态顶上硬件死区（局部坐标）。渐变带与它同高；无刘海时为零。
    let hardwareNotchBounds: CGRect

    @Environment(\.self) private var environment
    @Environment(\.colorScheme) private var colorScheme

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
                // 展开：主槽与顶带耳翼都是外观色。黑只盖物理刘海，下沿用圆弧接进岛体。
                NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .fill(FluidTheme.ColorPalette.BACKGROUND)
                if hardwareNotchBounds.height > 0 {
                    expandedNotchBand
                }
            } else {
                // 紧凑伸出：底层黑。深色两侧渐变到外观色；浅色是硬边，中心不再发灰。
                NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .fill(FluidTheme.ColorPalette.HARDWARE_VOID)
                NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
                    .fill(compactFill)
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

    /// 深色紧凑伸出仍用水平渐变。浅色在刘海两侧直接切到外观色。
    private var compactFill: LinearGradient {
        if colorScheme == .dark {
            return FluidTheme.ColorPalette.capsuleFillGradient(
                voidLeadingStop: voidLeadingStop,
                voidTrailingStop: voidTrailingStop
            )
        }
        return FluidTheme.ColorPalette.capsuleHardFill(
            voidLeadingStop: voidLeadingStop,
            voidTrailingStop: voidTrailingStop
        )
    }

    /// 黑只盖住物理刘海。下沿是一条圆弧，接进岛体。浅色不画这条渐变。
    /// 菜单栏高度上，刘海左右仍是外观色。
    ///
    /// 展开态刘海在胶囊内居中，见 `IslandLayoutEngine` 的 `notchX`。
    /// 胶囊宽由流体弹簧插值，`hardwareNotchBounds.minX` 却是终态坐标。
    /// 用终态 x 去除以实时帧宽，黑区会在展开过程中偏到一侧。
    /// 因此按当前帧宽重新居中，宽度仍用硬件宽度，紧凑态不走这里。
    private var expandedNotchBand: some View {
        let shape = NotchShape(cornerRadius: cornerRadius, hasPhysicalNotch: hasPhysicalNotch)
        return shape
            .fill(Color.clear)
            .overlay {
                Canvas { context, size in
                    drawExpandedNotchJoin(in: &context, size: size)
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)
    }

    /// 深色：硬件矩形盖住刘海，下沿用圆弧把黑过渡到外观色。
    /// 浅色不画这条过渡，只留一块盖住硬件的黑。
    private func drawExpandedNotchJoin(in context: inout GraphicsContext, size: CGSize) {
        let notchWidth = hardwareNotchBounds.width
        let notchHeight = hardwareNotchBounds.height
        guard notchWidth > 0, notchHeight > 0, size.width > 0 else { return }
        let originX = (size.width - notchWidth) / 2
        if colorScheme != .dark {
            context.fill(
                Path(CGRect(x: originX, y: 0, width: notchWidth, height: notchHeight)),
                with: .color(FluidTheme.ColorPalette.HARDWARE_VOID)
            )
            return
        }
        let radius = FluidTheme.Dimension.EXPANDED_NOTCH_JOIN_RADIUS
        let solidStop = FluidTheme.Dimension.EXPANDED_NOTCH_JOIN_SOLID_STOP
        let outerDrop = radius
        let innerDrop = radius * solidStop
        let black = FluidTheme.ColorPalette.HARDWARE_VOID.resolve(in: environment)
        let background = FluidTheme.ColorPalette.BACKGROUND.resolve(in: environment)
        let steps = Self.joinFadeSteps
        for step in stride(from: steps, through: 0, by: -1) {
            let amount = CGFloat(step) / CGFloat(steps)
            let drop = innerDrop + (outerDrop - innerDrop) * amount
            context.fill(
                expandedNotchJoinPath(
                    originX: originX,
                    notchWidth: notchWidth,
                    notchHeight: notchHeight,
                    drop: drop
                ),
                with: .color(Self.joinFadeColor(from: black, to: background, amount: amount))
            )
        }
    }

    /// `amount` 为 0 时是纯黑，为 1 时是外观色。在线性光下混合。
    private static func joinFadeColor(
        from black: Color.Resolved,
        to background: Color.Resolved,
        amount: CGFloat
    ) -> Color {
        let t = Float(amount)
        var mixed = black
        mixed.linearRed = black.linearRed + (background.linearRed - black.linearRed) * t
        mixed.linearGreen = black.linearGreen + (background.linearGreen - black.linearGreen) * t
        mixed.linearBlue = black.linearBlue + (background.linearBlue - black.linearBlue) * t
        mixed.opacity = black.opacity + (background.opacity - black.opacity) * t
        return Color(mixed)
    }

    /// 上沿贴屏幕，两侧到刘海下沿，底边是一条两端切线竖直的三次曲线。
    /// 控制点在两端正下方 `drop` 处，中点下沉为 `drop` 的 3/4。
    private func expandedNotchJoinPath(
        originX: CGFloat,
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        drop: CGFloat
    ) -> Path {
        let left = originX
        let right = originX + notchWidth
        var path = Path()
        path.move(to: CGPoint(x: left, y: 0))
        path.addLine(to: CGPoint(x: right, y: 0))
        path.addLine(to: CGPoint(x: right, y: notchHeight))
        path.addCurve(
            to: CGPoint(x: left, y: notchHeight),
            control1: CGPoint(x: right, y: notchHeight + drop),
            control2: CGPoint(x: left, y: notchHeight + drop)
        )
        path.closeSubpath()
        return path
    }
}
