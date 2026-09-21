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
    private var currentIslandBounds: NSRect {
        guard let geom = ScreenManager.shared.geometry(for: displayID),
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let plugin = PluginRegistry.shared.activePlugin else {
            return .zero
        }
        
        let targetExpandedSize: CGSize = (machine.presentationMode == .settings)
            ? CGSize(width: FluidTheme.Dimension.SETTINGS_EXPANDED_WIDTH, height: FluidTheme.Dimension.SETTINGS_EXPANDED_HEIGHT)
            : plugin.preferredExpandedSize
        
        let layout = IslandLayoutEngine.layout(
            geometry: geom,
            state: machine.currentState,
            expandedSize: targetExpandedSize,
            isAwakened: machine.isAwakened
        )
        // 平直外接屏未展开常态严格归零，100% 物理穿透
        return layout.interactiveRect(inViewportSize: self.bounds.size)
    }
}
