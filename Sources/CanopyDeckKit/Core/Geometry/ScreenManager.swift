import Foundation
import AppKit
import CoreGraphics
import Combine
import Observation

extension Notification.Name {
    static let canopyGeometryChanged = Notification.Name("CanopyDeck.GeometryChanged")
    static let canopyActiveDisplayChanged = Notification.Name("CanopyDeck.ActiveDisplayChanged")
}

/// 管理多显示器枚举与刘海几何测量
@Observable
@MainActor
public final class ScreenManager {
    public static let shared = ScreenManager()
    
    public private(set) var currentGeometry: NotchGeometry
    public private(set) var allGeometries: [NotchGeometry] = []
    
    @ObservationIgnored
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        let screens = NSScreen.screens
        let geoms = screens.map { ScreenManager.calculateGeometry(for: $0) }
        self.allGeometries = geoms
        
        let fallbackScreen = NSScreen.main ?? screens.first
        if let main = fallbackScreen, let matched = geoms.first(where: { $0.displayID == main.displayID }) {
            self.currentGeometry = matched
        } else if let first = geoms.first {
            self.currentGeometry = first
        } else {
            self.currentGeometry = ScreenManager.calculateGeometry(for: NSScreen())
        }
        
        // 监听屏幕参数变化（插拔、分辨率或旋转变更）
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.handleScreenParametersChanged()
            }
            .store(in: &cancellables)
    }
    
    /// 获取指定屏幕 ID 的几何数据
    public func geometry(for displayID: CGDirectDisplayID) -> NotchGeometry? {
        return allGeometries.first(where: { $0.displayID == displayID })
    }
    
    /// 刷新所有屏幕测绘
    public func refreshAllScreens() {
        let screens = NSScreen.screens
        self.allGeometries = screens.map { ScreenManager.calculateGeometry(for: $0) }
        
        // 更新当前主屏
        if let main = NSScreen.main, let matched = geometry(for: main.displayID) {
            self.currentGeometry = matched
        } else if let first = allGeometries.first {
            self.currentGeometry = first
        }
        
        NotificationCenter.default.post(name: .canopyGeometryChanged, object: nil)
    }
    
    /// 处理屏幕变动
    private func handleScreenParametersChanged() {
        refreshAllScreens()
    }
    
    /// 计算单个 NSScreen 的物理几何
    public static func calculateGeometry(for screen: NSScreen) -> NotchGeometry {
        let displayID = screen.displayID
        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame
        let insets = screen.safeAreaInsets
        
        let safeAreaTop = insets.top
        let hasNotch = safeAreaTop > 0
        let statusBarHeight: CGFloat = hasNotch ? safeAreaTop : FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT
        
        var notchRect: CGRect = .zero
        if hasNotch {
            // 系统安全区仅提供顶内边距，刘海物理宽度无公开 API，采用硬件实测估算值
            let estimatedNotchWidth = NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_WIDTH
            let notchX = (screenFrame.width - estimatedNotchWidth) / 2.0
            notchRect = CGRect(x: notchX, y: 0, width: estimatedNotchWidth, height: statusBarHeight)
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
            return 0
        }
        return CGDirectDisplayID(num.uint32Value)
    }
    
    /// 是否为内建屏幕
    public var isBuiltInScreen: Bool {
        return CGDisplayIsBuiltin(displayID) != 0
    }
}
