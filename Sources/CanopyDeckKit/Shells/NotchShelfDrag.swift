import AppKit

/// 文件拖近屏幕顶部正中时打开暂存架。这不是悬停：不走悬停定时器。
/// 刘海开着就展开岛；刘海关着、菜单栏开着就打开甲板。菜单栏图标本身不接收拖放。
@MainActor
public final class NotchShelfDrag {
    public static let shared = NotchShelfDrag()

    /// 光标是否落在甲板即将出现的位置，或状态项上。只用来决定要不要把甲板打开。
    public var deckApproachContains: ((NSPoint) -> Bool)?
    /// 甲板是不是已经开着。这次拖放自己打开的，松手没放下才收回。
    public var deckIsVisible: (() -> Bool)?
    /// 摆出甲板，不抢键。抢键会把系统这次拖放取消。
    public var presentDeck: (() -> Void)?
    public var closeDeck: (() -> Void)?
    /// 系统分享面板打开或关闭。甲板用来把自己降到分享窗口下面。
    public var sharePresentationChanged: ((Bool) -> Void)?
    public static var sharingWindowLevel: NSWindow.Level { IslandPanel.sharingLevel }

    private var monitors: [Any] = []
    private var clientCount = 0
    private var dragging = false
    private var contentDrag = false
    private var inside = false
    private var openedForDrag = false
    private var openedDeckForDrag = false
    private var dropped = false
    /// 系统分享开着。这段时间不因为拖放结束而收起。
    private var sharePresented = false
    private var pasteboardCount = -1
    private var closeTask: Task<Void, Never>?
    private let dragPasteboard = NSPasteboard(name: .drag)
    private var loggedMissingAccessibility = false

    private init() {}

    public func start() {
        clientCount += 1
        guard clientCount == 1 else { return }
        guard PermissionManager.checkAccessibility() else {
            if !loggedMissingAccessibility {
                loggedMissingAccessibility = true
                NSLog("CanopyDeck: 辅助功能未授权，拖近刘海不会打开暂存架")
            }
            return
        }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(monitor)
        }
    }

    public func stop() {
        guard clientCount > 0 else { return }
        clientCount -= 1
        guard clientCount == 0 else { return }
        closeTask?.cancel()
        closeTask = nil
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors.removeAll()
        dragging = false
        contentDrag = false
        inside = false
        openedForDrag = false
        openedDeckForDrag = false
        dropped = false
        IslandWindowCoordinator.shared.endFileDrag()
    }

    func noteDropped() {
        dropped = true
        closeTask?.cancel()
        closeTask = nil
    }

    /// 分享面板打开或关闭。收起要让路，甲板也从这里降到分享窗口下面。
    func noteSharePresentation(_ presenting: Bool) {
        sharePresented = presenting
        sharePresentationChanged?(presenting)
    }

    /// 紧凑岛接住的文件。先记下已经放下，再入库并展开，不另弹提示。没有标明的拖放时不接。
    func receiveCompact(_ urls: [URL]) -> Bool {
        guard let id = Kernel.shared.preferredDropID() else { return false }
        noteDropped()
        let ownerID = Kernel.shared.preferredDropOwnerID()
        Task { @MainActor in
            await Kernel.shared.deliverDrop(id, urls: urls)
            if let ownerID {
                Kernel.shared.focus(ownerID: ownerID)
            }
            NotchShell.shared.expand()
        }
        return true
    }

    /// 正在拖文件，且光标落在这块屏幕顶部的展开页范围内。
    func claims(_ screenPoint: NSPoint) -> Bool {
        contentDrag && regionContains(screenPoint)
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            closeTask?.cancel()
            closeTask = nil
            pasteboardCount = dragPasteboard.changeCount
            dragging = true
            contentDrag = false
            inside = false
            dropped = false
            openedForDrag = false
            openedDeckForDrag = false
        case .leftMouseDragged:
            guard dragging else { return }
            if !contentDrag, dragPasteboard.changeCount != pasteboardCount, hasFileDrag {
                contentDrag = true
                IslandWindowCoordinator.shared.beginFileDrag()
            }
            guard contentDrag else { return }
            let point = NSEvent.mouseLocation
            let nowInside = regionContains(point)
            if nowInside && !inside {
                inside = true
                entered()
            } else if !nowInside && inside {
                inside = false
                if openedForDrag {
                    scheduleClose()
                }
            }
        case .leftMouseUp:
            guard dragging else { return }
            dragging = false
            if !dropped {
                scheduleClose()
            }
            inside = false
            // 投放回调晚于鼠标抬起。先留住这一拍，让紧凑胶囊还能接住；层级再多留一会，岛不要立刻盖回影像上。
            Task { @MainActor in
                self.contentDrag = false
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(FluidTheme.Timing.SHELF_DRAG_CLOSE_DELAY))
                guard !self.dragging, !self.contentDrag else { return }
                IslandWindowCoordinator.shared.endFileDrag()
            }
        default:
            break
        }
    }

    private func entered() {
        closeTask?.cancel()
        closeTask = nil
        guard let ownerID = Kernel.shared.preferredDropOwnerID() else { return }
        if opensIsland {
            if !openedForDrag {
                openedForDrag = !IslandWindowCoordinator.shared.hasExpandedIsland
            }
            Kernel.shared.focus(ownerID: ownerID)
            NotchShell.shared.expand()
            return
        }
        guard Kernel.shared.isEnabled(ShellID.menuBar) else { return }
        if !openedDeckForDrag {
            openedDeckForDrag = !(deckIsVisible?() ?? false)
        }
        Kernel.shared.focus(ownerID: ownerID)
        presentDeck?()
    }

    private func scheduleClose() {
        guard openedForDrag || openedDeckForDrag else { return }
        guard !dropped, !sharePresented else { return }
        closeTask?.cancel()
        closeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(FluidTheme.Timing.SHELF_DRAG_CLOSE_DELAY))
            guard !Task.isCancelled else { return }
            guard !self.dropped, !self.sharePresented else { return }
            if self.openedForDrag, !self.inside {
                self.openedForDrag = false
                NotchShell.shared.collapse()
            }
            if self.openedDeckForDrag {
                self.openedDeckForDrag = false
                self.closeDeck?()
            }
        }
    }

    private var opensIsland: Bool {
        Kernel.shared.isEnabled(ShellID.notch) && NotchShell.shared.hasNotchScreen
    }

    private var hasFileDrag: Bool {
        let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]
        return dragPasteboard.types?.contains(where: types.contains) ?? false
    }

    private func regionContains(_ point: NSPoint) -> Bool {
        if opensIsland {
            return NSScreen.screens.contains { screen in
                guard let geometry = ScreenManager.shared.geometry(for: screen.displayID), geometry.hasPhysicalNotch else {
                    return false
                }
                return approachRect(on: screen).contains(point)
            }
        }
        if deckApproachContains?(point) == true {
            return true
        }
        return NSScreen.screens.contains { approachRect(on: $0).contains(point) }
    }

    /// 与展开后的实况页同宽同高，贴在这块屏幕的顶边正中。
    private func approachRect(on screen: NSScreen) -> NSRect {
        let width = FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH
        let height = FluidTheme.Dimension.DECK_PAGE_HEIGHT
        let frame = screen.frame
        return NSRect(
            x: frame.midX - width / 2,
            y: frame.maxY - height,
            width: width,
            height: height
        )
    }
}
