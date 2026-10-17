import Foundation
import AppKit
import WebKit

/// CanopyDeck 核心吸顶浮动 NSPanel
/// 采用 StableViewport 模式：窗口 Frame 固定且常驻吸顶，杜绝频繁创建/销毁导致的渲染撕裂
final class IslandPanel: NSPanel {
    let displayID: CGDirectDisplayID
    /// 平时高于全屏窗口。拖放进行时必须降到拖放影像下面，影像才能盖住岛，系统也才会把投放交过来。
    static let restingLevel = NSWindow.Level.screenSaver
    static let fileDragLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)) - 1)
    /// 系统分享窗口在这一层之上。分享开着时岛降到这里，面板才看得见。
    static let sharingLevel = NSWindow.Level.floating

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
        self.level = Self.restingLevel
        
        // 3. 空间集合行为：漫游所有 Spaces、全屏辅助、不参与 Cmd+` 循环
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        
        // 4. 悬停展开不抢键盘。点中可编辑文本或网页时，才由送出点击前的检查把本屏登记为持键屏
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

    /// 点击先到这里，此时面板往往还不是键窗。文本和网页在这一步登记，后面的控件不用各自再要一次键盘。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, wantsTextInput(at: event) {
            MainActor.assumeIsolated {
                IslandWindowCoordinator.shared.requestKeyboard(on: displayID)
            }
        }
        super.sendEvent(event)
    }

    /// 命中视图自身、它的直接子视图，或沿父视图走到的可编辑文本和网页。
    private func wantsTextInput(at event: NSEvent) -> Bool {
        guard let content = contentView else { return false }
        let point = content.convert(event.locationInWindow, from: nil)
        guard let hit = content.hitTest(point) else { return false }
        if hit.subviews.contains(where: Self.isTextInput) { return true }
        var view: NSView? = hit
        while let current = view {
            if Self.isTextInput(current) { return true }
            view = current.superview
        }
        return false
    }

    private static func isTextInput(_ view: NSView) -> Bool {
        if view is WKWebView { return true }
        if let field = view as? NSTextField { return field.isEditable }
        if let editor = view as? NSTextView { return editor.isEditable }
        return false
    }
}
