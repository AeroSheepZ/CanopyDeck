import AppKit

/// 文件拖近屏幕顶部正中时打开暂存架。这不是悬停：不走悬停定时器。
/// 刘海开着且这块屏有物理刘海时，主槽展开。否则打开命令面板。菜单栏图标不接收。
@MainActor
public final class ShelfApproach {
    public static let shared = ShelfApproach()

    /// 命令面板是不是已经开着。这次拖放自己打开的，松手没放下才收回。
    public var shelfIsVisible: (() -> Bool)?
    /// 摆出暂存架，不抢键。抢键会把系统这次拖放取消。
    public var presentShelf: (() -> Void)?
    public var closeShelf: (() -> Void)?
    /// 刘海接住拖放的结果。`openedByThisDrag` 为假表示主槽里的暂存架本来就开着。
    public struct NotchShelfAdmission: Equatable, Sendable {
        public let accepted: Bool
        /// 这次拖放把暂存架从别的状态打开。离开且没放下才收起。
        public let openedByThisDrag: Bool

        public static let declined = NotchShelfAdmission(accepted: false, openedByThisDrag: false)

        /// `alreadyExpandedShelf` 必须在 `showSurface` 之前取样。展开之后看起来总是已经开着。
        public static func make(canPresent: Bool, alreadyExpandedShelf: Bool) -> NotchShelfAdmission {
            guard canPresent else { return .declined }
            return NotchShelfAdmission(accepted: true, openedByThisDrag: !alreadyExpandedShelf)
        }
    }

    /// 这次拖放结束时，刘海暂存架要怎么收。
    enum NotchDragEnd: Equatable {
        case leaveIt
        case collapse
        case releaseHold
    }

    /// 刘海接住之后，只有这次把暂存架从别的状态打开，离开且没放下才收起。
    nonisolated static func claimsNotchShelfClose(_ admission: NotchShelfAdmission) -> Bool {
        admission.accepted && admission.openedByThisDrag
    }

    /// 没放下、也没在分享时：认领了关闭就收起；只按住了已经开着的，到点只放开按住。
    nonisolated static func notchDragEnd(
        claimedClose: Bool,
        notchHeld: Bool,
        dropped: Bool,
        sharePresented: Bool
    ) -> NotchDragEnd {
        guard !dropped, !sharePresented else { return .leaveIt }
        if claimedClose { return .collapse }
        if notchHeld { return .releaseHold }
        return .leaveIt
    }

    /// 接住则不再打开命令面板。`openedByThisDrag` 为假时不认领关闭。
    public var presentInNotch: ((NSPoint) -> NotchShelfAdmission)?
    public var closeNotchShelf: (() -> Void)?
    /// 文件已经落在暂存架上。刘海据此放开按住，改由离开和点击收起。
    public var notchDropLanded: (() -> Void)?
    /// 系统分享面板打开或关闭。命令面板用来把自己降到分享窗口下面。
    public var sharePresentationChanged: ((Bool) -> Void)?
    /// 文件拖放开始为真，结束为假。监听方把自家窗口降到拖放影像下面。
    public var fileDragChanged: ((Bool) -> Void)?
    /// 系统分享打开或关闭。监听方把自家窗口降到分享窗口下面。
    public var occludingPresentationChanged: ((Bool) -> Void)?
    /// 系统分享窗口在这一层之上。挡住分享的窗口降到这里。
    public static let sharingWindowLevel = NSWindow.Level.floating

    private var monitors: [Any] = []
    private var clientCount = 0
    private var dragging = false
    private var contentDrag = false
    private var inside = false
    private var openedForDrag = false
    private var openedNotch = false
    /// 这次拖放已经让刘海按住暂存架。没认领关闭时，到点只放开按住，不收起。
    private var notchHeld = false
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
                NSLog("CanopyDeck: 辅助功能未授权，拖近屏幕顶部不会打开暂存架")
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
        openedNotch = false
        notchHeld = false
        dropped = false
        fileDragChanged?(false)
    }

    func noteDropped() {
        dropped = true
        notchHeld = false
        closeTask?.cancel()
        closeTask = nil
        notchDropLanded?()
    }

    /// 分享面板打开或关闭。收起要让路，命令面板也从这里降到分享窗口下面。
    func noteSharePresentation(_ presenting: Bool) {
        sharePresented = presenting
        occludingPresentationChanged?(presenting)
        sharePresentationChanged?(presenting)
    }

    /// 紧凑岛接住的文件。先记下已经放下，再入库并打开命令面板里的暂存架。没有标明的拖放时不接。
    func receiveCompact(_ urls: [URL]) -> Bool {
        guard let id = Kernel.shared.preferredDropID() else { return false }
        noteDropped()
        let ownerID = Kernel.shared.preferredDropOwnerID()
        Task { @MainActor in
            await Kernel.shared.deliverDrop(id, urls: urls)
            if let ownerID {
                Kernel.shared.focus(ownerID: ownerID)
            }
            self.presentShelf?()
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
            if !dropped && (openedNotch || notchHeld) {
                notchDropLanded?()
            }
            pasteboardCount = dragPasteboard.changeCount
            dragging = true
            contentDrag = false
            inside = false
            dropped = false
            openedForDrag = false
            openedNotch = false
            notchHeld = false
        case .leftMouseDragged:
            guard dragging else { return }
            if !contentDrag, dragPasteboard.changeCount != pasteboardCount, hasFileDrag {
                contentDrag = true
                fileDragChanged?(true)
            }
            guard contentDrag else { return }
            let point = NSEvent.mouseLocation
            let nowInside = regionContains(point)
            if nowInside && !inside {
                inside = true
                entered(at: point)
            } else if !nowInside && inside {
                inside = false
                if openedForDrag || openedNotch || notchHeld {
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
                self.fileDragChanged?(false)
            }
        default:
            break
        }
    }

    private func entered(at point: NSPoint) {
        closeTask?.cancel()
        closeTask = nil
        guard Kernel.shared.preferredDropOwnerID() != nil else { return }
        let admission = presentInNotch?(point) ?? .declined
        if admission.accepted {
            notchHeld = true
            if !openedNotch {
                openedNotch = Self.claimsNotchShelfClose(admission)
            }
            return
        }
        guard Kernel.shared.isEnabled(ShellID.palette) else { return }
        guard let ownerID = Kernel.shared.preferredDropOwnerID() else { return }
        if !openedForDrag {
            openedForDrag = !(shelfIsVisible?() ?? false)
        }
        Kernel.shared.focus(ownerID: ownerID)
        presentShelf?()
    }

    private func scheduleClose() {
        let closePalette = openedForDrag && !dropped && !sharePresented
        let notchAction = Self.notchDragEnd(
            claimedClose: openedNotch,
            notchHeld: notchHeld,
            dropped: dropped,
            sharePresented: sharePresented
        )
        guard notchAction != .leaveIt || closePalette else { return }
        closeTask?.cancel()
        closeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(FluidTheme.Timing.SHELF_DRAG_CLOSE_DELAY))
            guard !Task.isCancelled else { return }
            guard !self.inside else { return }
            switch Self.notchDragEnd(
                claimedClose: self.openedNotch,
                notchHeld: self.notchHeld,
                dropped: self.dropped,
                sharePresented: self.sharePresented
            ) {
            case .collapse:
                self.openedNotch = false
                self.notchHeld = false
                self.closeNotchShelf?()
            case .releaseHold:
                self.notchHeld = false
                self.notchDropLanded?()
            case .leaveIt:
                break
            }
            if self.openedForDrag, !self.dropped, !self.sharePresented {
                self.openedForDrag = false
                self.closeShelf?()
            }
        }
    }

    private var hasFileDrag: Bool {
        let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]
        return dragPasteboard.types?.contains(where: types.contains) ?? false
    }

    private func regionContains(_ point: NSPoint) -> Bool {
        NSScreen.screens.contains { approachRect(on: $0).contains(point) }
    }

    /// 与展开后的实况页同宽同高，贴在这块屏幕的顶边正中。命令面板拖放时用同一块。
    public func approachRect(on screen: NSScreen) -> NSRect {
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
