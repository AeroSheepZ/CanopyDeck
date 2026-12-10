import Foundation
import AppKit
import WebKit

/// CanopyDeck 核心吸顶浮动 NSPanel
/// 采用 StableViewport 模式：窗口 Frame 固定且常驻吸顶，杜绝频繁创建/销毁导致的渲染撕裂
final class IslandPanel: NSPanel {
    let displayID: CGDirectDisplayID
    /// 刘海固定深色。不读 `appAppearance`，浅色界面下也和物理刘海同色。
    static let appearanceLock: NSAppearance = {
        guard let appearance = NSAppearance(named: .darkAqua) else {
            fatalError("系统缺少深色外观")
        }
        return appearance
    }()
    /// 平时高于全屏窗口。拖放进行时必须降到拖放影像下面，影像才能盖住岛，系统也才会把投放交过来。
    static let restingLevel = NSWindow.Level.screenSaver
    static let fileDragLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)) - 1)
    /// 系统分享窗口在这一层之上。分享开着时岛降到这里，面板才看得见。
    static let sharingLevel = ShelfApproach.sharingWindowLevel

    init(contentRect: NSRect, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        
        // 1. 窗口外观与全透明度保证
        // 刘海不跟界面外观。始终深色，和物理刘海同色。只锁这块面板，不改 NSApp.appearance。
        self.appearance = Self.appearanceLock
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

    /// 盖住网页的空点击层与网页宽高允许的偏差。底栏和芯片比网页小，超过这段就不改交。
    private static let WEB_OVERLAY_SIZE_SLOP: CGFloat = 1

    /// 网页的鼠标事件里若再进来一次，按普通点击送出，避免同一下点击递归。
    private var deliveringWebClick = false
    /// 正在把视口里岛外的点击交回下面的窗口。同一下事件再进来时丢掉，避免来回投递。
    private var passingClickThrough = false
    /// 这一下按下落在可见岛外。后续拖动和松开也交回去，岛内开始的拖动不走这里。
    private var forwardingOutsideClick = false
    /// 这一下网页点击的按下交给了谁。拖动和松开必须还交给它：重新命中会打到盖住网页的空点击层，文本框收不到松开，光标放不下来。
    private weak var webClickTarget: NSView?

    /// 点击先到这里，此时面板往往还不是键窗。
    /// 可编辑文本仍交给系统往下送：那些控件自己接受第一下并成为第一响应者。
    /// 网页不行。内部内容视图不接受用来激活窗口的第一下，只把窗口变成键窗，文本框仍然没有光标。
    /// 所以网页先持键，按下、拖动、松开都交给按下时命中的那一层。
    /// 点在可见岛外时，键窗会把整块视口的点击留下。这里交回下面的窗口。
    override func sendEvent(_ event: NSEvent) {
        if passingClickThrough {
            return
        }
        if !deliveringWebClick {
            if shouldPassThrough(event) {
                passClickThrough(event)
                return
            }
            switch event.type {
            case .leftMouseDown:
                if let web = webView(at: event) {
                    beginWebClick(event, web: web)
                    return
                }
                webClickTarget = nil
                if claimsEditableField(at: event) {
                    MainActor.assumeIsolated {
                        IslandWindowCoordinator.shared.requestKeyboard(on: displayID)
                    }
                }
            case .leftMouseDragged:
                if let target = webClickTarget {
                    deliver(event, to: target) { $0.mouseDragged(with: $1) }
                    return
                }
            case .leftMouseUp:
                if let target = webClickTarget {
                    webClickTarget = nil
                    deliver(event, to: target) { $0.mouseUp(with: $1) }
                    return
                }
            default:
                break
            }
        }
        super.sendEvent(event)
    }

    /// 可见岛外的按下、以及这次按下带出的拖动和松开。岛内的点击留在本窗口。
    private func shouldPassThrough(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if claimsIsland(at: event) {
                forwardingOutsideClick = false
                return false
            }
            webClickTarget = nil
            forwardingOutsideClick = true
            return true
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return forwardingOutsideClick
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if forwardingOutsideClick {
                forwardingOutsideClick = false
                return true
            }
            return false
        default:
            return false
        }
    }

    private func claimsIsland(at event: NSEvent) -> Bool {
        guard let content = contentView else { return false }
        return Self.hitTest(content, withWindowPoint: event.locationInWindow) != nil
    }

    /// 这一下已经进了本窗口。先不再接收鼠标，再把同一事件投回去，下面的窗口才能拿到。
    private func passClickThrough(_ event: NSEvent) {
        ignoresMouseEvents = true
        if let cgEvent = event.cgEvent?.copy() {
            passingClickThrough = true
            cgEvent.post(tap: .cghidEventTap)
            passingClickThrough = false
        }
        DispatchQueue.main.async { [weak self] in
            self?.ignoresMouseEvents = false
        }
    }

    /// 键窗已经成立之后，让网页成为第一响应者，并把按下交给光标下面那一层。
    private func beginWebClick(_ event: NSEvent, web: WKWebView) {
        MainActor.assumeIsolated {
            IslandWindowCoordinator.shared.requestKeyboard(on: displayID)
        }
        makeFirstResponder(web)
        let target = Self.hitTest(web, withWindowPoint: event.locationInWindow) ?? web
        webClickTarget = target
        deliver(event, to: target) { $0.mouseDown(with: $1) }
    }

    private func deliver(_ event: NSEvent, to target: NSView, _ send: (NSView, NSEvent) -> Void) {
        deliveringWebClick = true
        send(target, event)
        deliveringWebClick = false
    }

    /// `hitTest` 要的是父视图坐标。宿主视图是翻转的，换成它自己的坐标后，顶部刘海会落到胶囊外面，整块视口的点击都被当成岛外交走。
    private static func hitTest(_ view: NSView, withWindowPoint point: NSPoint) -> NSView? {
        let inSuperview: NSPoint
        if let superview = view.superview {
            inSuperview = superview.convert(point, from: nil)
        } else {
            inSuperview = point
        }
        return view.hitTest(inSuperview)
    }

    /// 命中视图沿父链走到的网页。盖住网页、并且和网页一样大的空层也算。
    /// 底栏、芯片比网页小，或本身是控件，留在原处，不改交给下面的网页。
    private func webView(at event: NSEvent) -> WKWebView? {
        guard let content = contentView else { return nil }
        guard let hit = Self.hitTest(content, withWindowPoint: event.locationInWindow) else { return nil }
        if let web = Self.enclosingWebView(of: hit) { return web }
        if Self.isControl(hit) { return nil }
        let point = content.convert(event.locationInWindow, from: nil)
        guard let web = Self.webView(at: point, in: content) else { return nil }
        let webFrame = web.convert(web.bounds, to: content)
        let hitFrame = hit.convert(hit.bounds, to: content)
        let closeEnough = abs(hitFrame.width - webFrame.width) <= Self.WEB_OVERLAY_SIZE_SLOP
            && abs(hitFrame.height - webFrame.height) <= Self.WEB_OVERLAY_SIZE_SLOP
        return closeEnough ? web : nil
    }

    private static func isControl(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let view = current {
            if view is NSControl { return true }
            current = view.superview
        }
        return false
    }

    private static func enclosingWebView(of view: NSView) -> WKWebView? {
        var current: NSView? = view
        while let view = current {
            if let web = view as? WKWebView { return web }
            current = view.superview
        }
        return nil
    }

    private static func webView(at point: NSPoint, in view: NSView) -> WKWebView? {
        if let web = view as? WKWebView, view.bounds.contains(point) {
            return web
        }
        for subview in view.subviews.reversed() {
            let local = view.convert(point, to: subview)
            guard subview.bounds.contains(local) else { continue }
            if let found = webView(at: local, in: subview) {
                return found
            }
        }
        return nil
    }

    /// 命中视图自身、它的直接子视图，或沿父视图走到的可编辑文本。搜索框的留白容器靠直接子视图这条认出来。
    private func claimsEditableField(at event: NSEvent) -> Bool {
        guard let content = contentView else { return false }
        guard let hit = Self.hitTest(content, withWindowPoint: event.locationInWindow) else { return false }
        if hit.subviews.contains(where: Self.isEditableField) { return true }
        var view: NSView? = hit
        while let current = view {
            if Self.isEditableField(current) { return true }
            view = current.superview
        }
        return false
    }

    private static func isEditableField(_ view: NSView) -> Bool {
        if let field = view as? NSTextField { return field.isEditable }
        if let editor = view as? NSTextView { return editor.isEditable }
        return false
    }
}
