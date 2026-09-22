import Foundation
import AppKit
import SwiftUI

/// 专为 CanopyDeck 定制的高精度 Hit-Test 宿主视图
/// 胶囊外的所有透明空白区域一律返回 nil，100% 物理穿透到底层应用（Chrome, Safari 等）
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    
    private let displayID: CGDirectDisplayID
    
    init(rootView: Content, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(rootView: rootView)
    }
    
    required init(rootView: Content) {
        fatalError("IslandHostingView 必须经 init(rootView:displayID:) 显式绑定屏幕")
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
    }
    
    override func hitTest(_ point: NSPoint) -> NSView? {
        let islandBounds = currentIslandBounds
        guard !islandBounds.isEmpty else {
            return nil
        }
        
        // 严格限制在胶囊有效像素区内，区外 100% 物理穿透底层应用
        guard islandBounds.contains(point) else {
            return nil
        }
        
        return super.hitTest(point)
    }
    
    /// 计算当前在本地视图坐标系内的有效灵动岛胶囊区域（布局由 IslandLayoutEngine 统一驱动）
    ///
    /// 展开画幅取自当前插槽填充者契约，命中测试层**不得识别任何具体面板身份**：
    /// 它只需问「当前谁在填充槽位、要多大画幅」，与面板是什么无关。
    private var currentIslandBounds: NSRect {
        guard let geom = ScreenManager.shared.geometry(for: displayID),
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let surface = IslandSurfaceResolver.shared.surface(for: machine.activeSurfaceID) else {
            return .zero
        }
        
        let layout = IslandLayoutEngine.layout(
            geometry: geom,
            state: machine.currentState,
            expandedSize: surface.preferredExpandedSize,
            isAwakened: machine.isAwakened,
            showsWingContent: SettingsStore.shared.settings.showWingContent
        )
        // 平直外接屏未展开常态严格归零，100% 物理穿透
        return layout.interactiveRect(inViewportSize: self.bounds.size)
    }
}
