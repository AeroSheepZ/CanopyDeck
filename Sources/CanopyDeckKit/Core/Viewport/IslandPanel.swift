import Foundation
import AppKit

/// CanopyDeck 核心吸顶浮动 NSPanel
/// 采用 StableViewport 模式：窗口 Frame 固定且常驻吸顶，杜绝频繁创建/销毁导致的渲染撕裂
final class IslandPanel: NSPanel {
    
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        
        // 1. 窗口外观与全透明度保证
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovable = false
        self.isMovableByWindowBackground = false
        
        // 2. 窗口层级：高于普通应用与全屏窗口，但不遮挡系统级安全面板
        self.level = .screenSaver
        
        // 3. 空间集合行为：漫游所有 Spaces、全屏辅助、不参与 Cmd+` 循环
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        
        // 4. 默认绝不抢占前台键盘焦点
        self.hidesOnDeactivate = false
        // 面板为一次性生命周期：屏幕拔出即关闭释放，绝不复用已关闭窗口，杜绝悬挂
        self.isReleasedWhenClosed = true
        self.acceptsMouseMovedEvents = true
    }
    
    override var canBecomeKey: Bool {
        return false
    }
    
    override var canBecomeMain: Bool {
        return false
    }
}
