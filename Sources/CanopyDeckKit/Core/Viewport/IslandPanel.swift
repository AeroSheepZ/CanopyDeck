import Foundation
import AppKit

/// CanopyDeck 核心吸顶浮动 NSPanel
/// 采用 StableViewport 模式：窗口 Frame 固定且常驻吸顶，杜绝频繁创建/销毁导致的渲染撕裂
final class IslandPanel: NSPanel {
    let displayID: CGDirectDisplayID

    init(contentRect: NSRect, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        
        // 1. 窗口外观与全透明度保证
        // 岛体底座恒为吸光纯黑（见 AGENTS.md 2.3），故外观必须在此显式锁定为深色：
        // borderless 透明面板默认继承系统外观，浅色系统下 AppKit 桥接控件（Segmented Picker
        // 未选中标签、Stepper 等）会取到浅色外观的深色前景色，落在纯黑底座上等同隐形。
        // 只锁面板不改 NSApp.appearance：菜单栏状态项菜单仍应随系统外观走。
        self.appearance = NSAppearance(named: .darkAqua)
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
        
        // 4. 悬停展开不抢键盘。只有启动器搜索或快捷键录制把本屏登记为持键屏后，才能成为 key window
        self.hidesOnDeactivate = false
        // ARC 下 isReleasedWhenClosed 会在 close() 里再释放一次，自动释放池结束时进程直接退出。
        // 面板从登记表移除后不再复用，由 ARC 回收。
        self.isReleasedWhenClosed = false
        self.acceptsMouseMovedEvents = true
    }
    
    override var canBecomeKey: Bool {
        MainActor.assumeIsolated {
            IslandWindowCoordinator.shared.allowsKey(for: displayID)
        }
    }
    
    override var canBecomeMain: Bool {
        return false
    }
}
