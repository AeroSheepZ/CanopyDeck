import AppKit
import SwiftUI

/// 菜单栏甲板气泡轮廓：圆角主体 + 尖角；尖角水平对准状态项，上下朝向随面板落在图标下/上切换。
public struct DeckBubbleShape: Shape {
    /// 尖角顶点相对面板 leading 的 x（点）。
    public var tipCenterX: CGFloat
    /// `true`：尖角在顶边朝上（面板在状态项下方）；`false`：尖角在底边朝下。
    public var tipPointsUp: Bool
    public var tipHeight: CGFloat
    public var tipWidth: CGFloat
    public var cornerRadius: CGFloat

    public init(
        tipCenterX: CGFloat,
        tipPointsUp: Bool = true,
        tipHeight: CGFloat = FluidTheme.Dimension.DECK_BUBBLE_TIP_HEIGHT,
        tipWidth: CGFloat = FluidTheme.Dimension.DECK_BUBBLE_TIP_WIDTH,
        cornerRadius: CGFloat = FluidTheme.CornerRadius.EXTENDED_BOTTOM
    ) {
        self.tipCenterX = tipCenterX
        self.tipPointsUp = tipPointsUp
        self.tipHeight = tipHeight
        self.tipWidth = tipWidth
        self.cornerRadius = cornerRadius
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get {
            AnimatablePair(tipCenterX, tipPointsUp ? 1 : 0)
        }
        set {
            tipCenterX = newValue.first
            tipPointsUp = newValue.second >= 0.5
        }
    }

    public func path(in rect: CGRect) -> Path {
        Self.makePath(
            in: rect,
            tipCenterX: tipCenterX,
            tipPointsUp: tipPointsUp,
            tipHeight: tipHeight,
            tipWidth: tipWidth,
            cornerRadius: cornerRadius
        )
    }

    /// AppKit 命中：把底左原点点翻到与本 Shape 相同的顶左坐标系再测。
    public static func containsAppKitPoint(
        _ point: CGPoint,
        in bounds: CGRect,
        tipCenterX: CGFloat,
        tipPointsUp: Bool,
        tipHeight: CGFloat = FluidTheme.Dimension.DECK_BUBBLE_TIP_HEIGHT,
        tipWidth: CGFloat = FluidTheme.Dimension.DECK_BUBBLE_TIP_WIDTH,
        cornerRadius: CGFloat = FluidTheme.CornerRadius.EXTENDED_BOTTOM
    ) -> Bool {
        let flipped = CGPoint(x: point.x, y: bounds.height - point.y)
        return makePath(
            in: CGRect(origin: .zero, size: bounds.size),
            tipCenterX: tipCenterX,
            tipPointsUp: tipPointsUp,
            tipHeight: tipHeight,
            tipWidth: tipWidth,
            cornerRadius: cornerRadius
        ).contains(flipped)
    }

    private static func makePath(
        in rect: CGRect,
        tipCenterX: CGFloat,
        tipPointsUp: Bool,
        tipHeight: CGFloat,
        tipWidth: CGFloat,
        cornerRadius: CGFloat
    ) -> Path {
        let tipH = max(0, min(tipHeight, rect.height))
        let tipW = max(0, tipWidth)
        let body = CGRect(
            x: rect.minX,
            y: tipPointsUp ? rect.minY + tipH : rect.minY,
            width: rect.width,
            height: max(0, rect.height - tipH)
        )
        let radius = max(0, min(cornerRadius, min(body.width, body.height) / 2))
        let halfTip = tipW / 2
        let minTipX = body.minX + radius + halfTip
        let maxTipX = body.maxX - radius - halfTip
        let apexX: CGFloat
        if maxTipX >= minTipX {
            apexX = min(max(tipCenterX, minTipX), maxTipX)
        } else {
            apexX = body.midX
        }
        let tipLeft = apexX - halfTip
        let tipRight = apexX + halfTip
        let apexY = tipPointsUp ? rect.minY : rect.maxY
        let tipBaseY = tipPointsUp ? body.minY : body.maxY

        var path = Path()
        if tipPointsUp {
            path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
            path.addLine(to: CGPoint(x: tipLeft, y: tipBaseY))
            path.addLine(to: CGPoint(x: apexX, y: apexY))
            path.addLine(to: CGPoint(x: tipRight, y: tipBaseY))
            path.addLine(to: CGPoint(x: body.maxX - radius, y: body.minY))
            path.addArc(
                center: CGPoint(x: body.maxX - radius, y: body.minY + radius),
                radius: radius,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - radius))
            path.addArc(
                center: CGPoint(x: body.maxX - radius, y: body.maxY - radius),
                radius: radius,
                startAngle: .degrees(0),
                endAngle: .degrees(90),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: body.minX + radius, y: body.maxY))
            path.addArc(
                center: CGPoint(x: body.minX + radius, y: body.maxY - radius),
                radius: radius,
                startAngle: .degrees(90),
                endAngle: .degrees(180),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: body.minX, y: body.minY + radius))
            path.addArc(
                center: CGPoint(x: body.minX + radius, y: body.minY + radius),
                radius: radius,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        } else {
            path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
            path.addLine(to: CGPoint(x: body.maxX - radius, y: body.minY))
            path.addArc(
                center: CGPoint(x: body.maxX - radius, y: body.minY + radius),
                radius: radius,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - radius))
            path.addArc(
                center: CGPoint(x: body.maxX - radius, y: body.maxY - radius),
                radius: radius,
                startAngle: .degrees(0),
                endAngle: .degrees(90),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: tipRight, y: tipBaseY))
            path.addLine(to: CGPoint(x: apexX, y: apexY))
            path.addLine(to: CGPoint(x: tipLeft, y: tipBaseY))
            path.addLine(to: CGPoint(x: body.minX + radius, y: body.maxY))
            path.addArc(
                center: CGPoint(x: body.minX + radius, y: body.maxY - radius),
                radius: radius,
                startAngle: .degrees(90),
                endAngle: .degrees(180),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: body.minX, y: body.minY + radius))
            path.addArc(
                center: CGPoint(x: body.minX + radius, y: body.minY + radius),
                radius: radius,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        }
        path.closeSubpath()
        return path
    }
}

/// 甲板气泡尖角相对面板的水平锚点与朝向。由菜单栏外壳在定位时写入。
@MainActor
@Observable
public final class DeckBubbleGeometry {
    public static let shared = DeckBubbleGeometry()

    /// 尖角顶点 x（相对面板 leading）。
    public var tipCenterX: CGFloat = FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH / 2
    /// 面板在状态项下方时朝上；翻到上方时朝下。
    public var tipPointsUp: Bool = true

    public func update(tipCenterX: CGFloat, tipPointsUp: Bool) {
        self.tipCenterX = tipCenterX
        self.tipPointsUp = tipPointsUp
    }
}

/// 只在气泡外形内认领鼠标；外形外穿透到底层窗口。
public final class DeckBubbleHitContainer: NSView {
    public var tipCenterX: CGFloat = FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH / 2
    public var tipPointsUp: Bool = true

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard DeckBubbleShape.containsAppKitPoint(
            local,
            in: bounds,
            tipCenterX: tipCenterX,
            tipPointsUp: tipPointsUp
        ) else {
            return nil
        }
        // 玻璃与留白经常不命中。非不透明面板在 hitTest 为 nil 时会把点击交给下层窗口。
        // 外形内必须留下一个视图，控件仍优先走子树。
        return super.hitTest(point) ?? subviews.first ?? self
    }
}
