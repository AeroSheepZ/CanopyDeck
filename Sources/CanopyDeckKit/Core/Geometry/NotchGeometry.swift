import Foundation
import CoreGraphics
import AppKit

/// 屏幕与刘海硬件级几何测量数据模型
public struct NotchGeometry: Equatable, Sendable, Identifiable {
    public var id: CGDirectDisplayID { displayID }
    
    /// 物理刘海屏顶边缘唤醒热区的垂直深度阈值（光标碰触顶边缘 <= 该值即触发）
    public static let NOTCH_TOP_EDGE_HOT_ZONE_THRESHOLD: CGFloat = 4.0
    /// 平直外接屏顶边缘唤醒热区的垂直深度阈值
    ///
    /// 两类屏幕的语义截然不同，故严禁共用一个常量：
    /// - 刘海屏：紧凑胶囊常态可见且可悬停，顶边热区只是补位的一层极浅带；
    /// - 平直屏：紧凑态胶囊宽度恒为 0、完全隐退（2.2 直通不变量），顶边热区是**唯一**唤出通路，
    ///   且没有任何视觉目标可供瞄准。沿用刘海屏的浅阈值会让唤出退化为「盲戳一条 4pt 的线」。
    public static let FLAT_TOP_EDGE_HOT_ZONE_THRESHOLD: CGFloat = 20.0
    
    /// 顶边缘唤醒热区深度的唯一出处（按屏形态取值，与 `CornerRadius.topEarRadius` 同一模式）
    public static func topEdgeHotZoneThreshold(hasPhysicalNotch: Bool) -> CGFloat {
        return hasPhysicalNotch ? NOTCH_TOP_EDGE_HOT_ZONE_THRESHOLD : FLAT_TOP_EDGE_HOT_ZONE_THRESHOLD
    }
    /// 外接平直屏中央受限热区的水平宽度
    public static let EXTERNAL_CENTER_HOT_ZONE_SPAN: CGFloat = 280.0
    /// 物理刘海估算宽度（MacBook Pro 14/16 硬件实测值，系统未公开精确宽度 API）
    public static let ESTIMATED_PHYSICAL_NOTCH_WIDTH: CGFloat = 160.0
    
    public let displayID: CGDirectDisplayID
    public let displayName: String
    public let isBuiltIn: Bool
    public let hasPhysicalNotch: Bool
    public let scaleFactor: CGFloat
    public let screenFrame: CGRect
    public let visibleFrame: CGRect
    public let safeAreaInsets: NSEdgeInsets
    public let physicalNotchRect: CGRect
    public let statusBarHeight: CGFloat
    
    public init(
        displayID: CGDirectDisplayID,
        displayName: String = "Display",
        isBuiltIn: Bool,
        hasPhysicalNotch: Bool,
        scaleFactor: CGFloat = 2.0,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        safeAreaInsets: NSEdgeInsets = NSEdgeInsets(),
        physicalNotchRect: CGRect,
        statusBarHeight: CGFloat = FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT
    ) {
        self.displayID = displayID
        self.displayName = displayName
        self.isBuiltIn = isBuiltIn
        self.hasPhysicalNotch = hasPhysicalNotch
        self.scaleFactor = scaleFactor
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.safeAreaInsets = safeAreaInsets
        self.physicalNotchRect = physicalNotchRect
        self.statusBarHeight = statusBarHeight
    }
    
    /// 屏幕在全局屏幕拓扑中的绝对中心 X 坐标
    public var screenCenterX: CGFloat {
        return screenFrame.midX
    }
    
    /// 紧凑态胶囊有效宽度（全仓库唯一来源：渲染与 Hit-Test 均以此为唯一事实）
    /// 刘海屏：物理刘海宽度 + 左右两侧耳翼延伸；平直外接屏：折叠常态严格归零
    public var compactIslandWidth: CGFloat {
        guard hasPhysicalNotch else { return 0.0 }
        let totalSpan = physicalNotchRect.width + (FluidTheme.Dimension.EAR_WING_SPAN * 2.0)
        return max(totalSpan, FluidTheme.Dimension.COMPACT_MIN_WIDTH)
    }
    
    /// 展开态内容呈现的顶部安全内边距（确保文字、按钮与交互内容 100% 位于物理刘海下方安全区域）
    /// 刘海屏：状态栏硬件刘海高度 + 呼吸边距；外接平直屏：顶边缘舒适间距
    public var contentSafeTopInset: CGFloat {
        if hasPhysicalNotch {
            return statusBarHeight + FluidTheme.Dimension.NOTCH_CONTENT_SPACING
        } else {
            return FluidTheme.Dimension.FLAT_CONTENT_TOP_PADDING
        }
    }
    
    /// 刘海屏紧凑态单侧耳翼宽度
    public var singleEarWingWidth: CGFloat {
        guard hasPhysicalNotch else { return 0.0 }
        return (compactIslandWidth - physicalNotchRect.width) / 2.0
    }
    
    /// 判断全局光标位置是否落在当前屏幕的顶边缘唤醒热区内
    /// - Parameters:
    ///   - mouseLocation: 全局屏幕坐标系下的光标点位
    ///   - enableExternalHotZone: 平直外接屏是否开启中央受限热区唤出开关
    ///   - externalHotZoneSpan: 平直外接屏中央受限热区的水平跨度（默认值派生自常量，单一来源不断链）
    public func isPointInTopHotZone(
        _ mouseLocation: CGPoint,
        enableExternalHotZone: Bool = true,
        externalHotZoneSpan: CGFloat = Self.EXTERNAL_CENTER_HOT_ZONE_SPAN
    ) -> Bool {
        let distanceToTop = screenFrame.maxY - mouseLocation.y
        let threshold = Self.topEdgeHotZoneThreshold(hasPhysicalNotch: hasPhysicalNotch)
        guard distanceToTop >= 0 && distanceToTop <= threshold else {
            return false
        }
        
        if hasPhysicalNotch {
            return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= screenFrame.maxX
        } else {
            guard enableExternalHotZone else { return false }
            let centerX = screenFrame.midX
            let halfSpan = externalHotZoneSpan / 2.0
            return abs(mouseLocation.x - centerX) <= halfSpan
        }
    }
    
    /// 紧凑态默认尺寸
    public var defaultCompactBounds: CGRect {
        if hasPhysicalNotch {
            return CGRect(
                x: (screenFrame.width - compactIslandWidth) / 2.0,
                y: 0,
                width: compactIslandWidth,
                height: statusBarHeight
            )
        } else {
            // 平直外接屏折叠常态为 0 宽隐退
            return CGRect(
                x: screenFrame.width / 2.0,
                y: 0,
                width: 0,
                height: statusBarHeight
            )
        }
    }
    
    public static func == (lhs: NotchGeometry, rhs: NotchGeometry) -> Bool {
        return lhs.displayID == rhs.displayID &&
            lhs.isBuiltIn == rhs.isBuiltIn &&
            lhs.hasPhysicalNotch == rhs.hasPhysicalNotch &&
            lhs.scaleFactor == rhs.scaleFactor &&
            lhs.screenFrame == rhs.screenFrame &&
            lhs.visibleFrame == rhs.visibleFrame &&
            lhs.physicalNotchRect == rhs.physicalNotchRect &&
            lhs.statusBarHeight == rhs.statusBarHeight
    }
}
