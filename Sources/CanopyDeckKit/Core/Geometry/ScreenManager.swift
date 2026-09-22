import Foundation
import AppKit
import CoreGraphics
import Combine
import Observation

extension Notification.Name {
    static let canopyGeometryChanged = Notification.Name("CanopyDeck.GeometryChanged")
}

/// 管理多显示器枚举与刘海几何测量（按 displayID 严格隔离，无上限）
@Observable
@MainActor
public final class ScreenManager {
    public static let shared = ScreenManager()
    
    public private(set) var allGeometries: [NotchGeometry] = []
    
    @ObservationIgnored
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        let screens = NSScreen.screens
        self.allGeometries = screens.map { ScreenManager.calculateGeometry(for: $0) }
        
        // 监听屏幕参数变化（插拔、分辨率或旋转变更）
        // 必须使用 .receive(on: RunLoop.main) 切断重入调度栈，杜绝 libdispatch 递归死锁
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshAllScreens()
            }
            .store(in: &cancellables)
    }
    
    /// 获取指定屏幕 ID 的几何数据（未命中时遵循 Fail-Fast 返回 nil，杜绝跨屏兜底）
    public func geometry(for displayID: CGDirectDisplayID) -> NotchGeometry? {
        return allGeometries.first(where: { $0.displayID == displayID })
    }
    
    /// 刷新所有屏幕测绘
    public func refreshAllScreens() {
        let screens = NSScreen.screens
        self.allGeometries = screens.map { ScreenManager.calculateGeometry(for: $0) }
        NotificationCenter.default.post(name: .canopyGeometryChanged, object: nil)
    }
    
    /// 计算单个 NSScreen 的物理几何
    public static func calculateGeometry(for screen: NSScreen) -> NotchGeometry {
        let displayID = screen.displayID
        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame
        let insets = screen.safeAreaInsets
        
        let safeAreaTop = insets.top
        // 物理刘海只可能存在于内建屏：外接屏（含「显示器有单独空间」带来的菜单栏安全区）
        // 一律不得判为刘海，否则会伪造一个不存在的估算刘海矩形，把外接屏误引入「刘海屏」形态
        // （凭空多出耳翼胶囊与硬件死区避让），故必须叠加内建屏限定。
        let hasNotch = screen.isBuiltInScreen && safeAreaTop > 0
        let statusBarHeight: CGFloat = hasNotch ? safeAreaTop : FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT
        
        var notchRect: CGRect = .zero
        if hasNotch {
            // 优先通过 Apple 官方公开 API 实测像素级硬件物理刘海矩形
            if let leftArea = screen.auxiliaryTopLeftArea,
               let rightArea = screen.auxiliaryTopRightArea {
                let notchWidth = rightArea.minX - leftArea.maxX
                let notchX = leftArea.maxX - screenFrame.minX
                let notchHeight = leftArea.height
                notchRect = CGRect(x: notchX, y: 0, width: notchWidth, height: notchHeight)
            } else {
                // 辅助区域未就绪时安全回落至实测估算值
                let estimatedNotchWidth = NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_WIDTH
                let notchX = (screenFrame.width - estimatedNotchWidth) / 2.0
                notchRect = CGRect(x: notchX, y: 0, width: estimatedNotchWidth, height: statusBarHeight)
            }
        }
        
        return NotchGeometry(
            displayID: displayID,
            displayName: screen.localizedName,
            isBuiltIn: screen.isBuiltInScreen,
            hasPhysicalNotch: hasNotch,
            scaleFactor: screen.backingScaleFactor,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeAreaInsets: insets,
            physicalNotchRect: notchRect,
            statusBarHeight: statusBarHeight
        )
    }
}

extension NSScreen {
    /// 提取屏幕的 CGDirectDisplayID
    public var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let num = deviceDescription[key] as? NSNumber else {
            fatalError("CanopyDeck: 严重底层硬件异常，NSScreen 缺失系统 NSScreenNumber 描述字段")
        }
        return CGDirectDisplayID(num.uint32Value)
    }
    
    /// 是否为内建屏幕
    public var isBuiltInScreen: Bool {
        return CGDisplayIsBuiltin(displayID) != 0
    }
}
