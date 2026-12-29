import AppKit
import CanopyDeckKit

/// 拖动文件/链接/文本时轻轻摇晃鼠标（或拖到菜单栏图标上），直接展开菜单栏 Popover 并切到暂存架页。
/// 采用轻量 `pressedMouseButtons` + `dragPasteboard.changeCount` 轮询，不依赖辅助功能权限，
/// 也不受访达拖拽循环吞掉全局鼠标事件的影响。
@MainActor
final class ShelfDropShell {
    /// 返回菜单栏图标按钮的屏幕坐标矩形，用于命中判定和避免点击图标关闭时竞态重开。
    var statusItemFrame: (() -> NSRect?)?
    /// 返回当前已展示的菜单栏 Popover 窗口矩形；未展示时返回 nil。
    var popoverFrame: (() -> NSRect?)?
    /// 以非激活拖拽会话模式展开菜单栏 Popover 并切到暂存架页。
    var onPresentShelf: (() -> Void)?
    /// 收起由拖拽会话接管的菜单栏 Popover。
    var onDismissShelf: (() -> Void)?
    /// 分享面板弹出/关闭时回调宿主调整 Popover 层级，避免遮挡系统分享面板。
    var onSharePresentationChanged: ((Bool) -> Void)?
    /// 文件已放下并结束拖拽会话时回调宿主切回瞬态关闭监听。
    var onDragCompleted: (() -> Void)?

    private static let POLL_INTERVAL: TimeInterval = 0.04
    private static let SUPPORTED_PASTEBOARD_TYPES: [NSPasteboard.PasteboardType] = [
        .fileURL,
        .URL,
        .string,
        .tiff,
        .png,
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        NSPasteboard.PasteboardType("com.apple.finder.node")
    ]

    private var pollTimer: Timer?
    private var closeTask: Task<Void, Never>?

    private var wasPressed = false
    private var lastIdleChangeCount = 0
    private var downChangeCount = 0
    private var contentDrag = false
    private var startedInsidePanel = false
    private var isDragSession = false
    private var openedForDrag = false
    private var dropped = false
    private var sharePresenting = false
    private var modalPresenting = false
    private var shake = DragShakeDetector()
    private let dragPasteboard = NSPasteboard(name: .drag)

    func start() {
        guard pollTimer == nil else { return }
        lastIdleChangeCount = dragPasteboard.changeCount
        ShelfEvents.onDropLanded = { [weak self] in
            self?.noteDropLanded()
        }
        ShelfEvents.onSharePresentationChanged = { [weak self] presenting in
            self?.noteSharePresentation(presenting)
        }
        let timer = Timer(timeInterval: Self.POLL_INTERVAL, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.poll()
            }
        }
        // 禁止系统合并该高频采样定时器，避免拖拽折返在两次回调之间丢失。
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        ShelfEvents.onDropLanded = nil
        ShelfEvents.onSharePresentationChanged = nil
        resetSession()
    }

    /// 清理当前拖拽会话状态（由宿主在 Popover 关闭或切换为普通打开时调用，不反向触发关闭）。
    func resetSession() {
        closeTask?.cancel()
        closeTask = nil
        isDragSession = false
        openedForDrag = false
        dropped = false
        shake.reset()
    }

    /// 通知拖拽轮询当前是否存在模态文件框或快速查看面板，避免点击子窗口时误收起 Popover。
    func setModalPresenting(_ presenting: Bool) {
        modalPresenting = presenting
        if presenting {
            cancelScheduledClose()
        }
    }

    private func poll() {
        let isPressed = (NSEvent.pressedMouseButtons & 1) != 0
        let changeCount = dragPasteboard.changeCount
        let point = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime

        if isPressed && !wasPressed {
            wasPressed = true
            // 使用空闲态最后一次记录的 changeCount，避免快速拖拽在两次采样间隔内同时发生按住和写入剪贴板。
            downChangeCount = lastIdleChangeCount
            contentDrag = false
            let activeFrame = popoverFrame?()
            startedInsidePanel = isDragSession && activeFrame?.contains(point) == true
            shake.reset()

            let clickedStatusIcon = statusItemFrame?()?.contains(point) == true
            if isDragSession, activeFrame != nil, !sharePresenting, !modalPresenting, !startedInsidePanel, !clickedStatusIcon {
                onDismissShelf?()
            }
            return
        }

        if !isPressed && wasPressed {
            wasPressed = false
            lastIdleChangeCount = changeCount
            let wasContentDrag = contentDrag
            contentDrag = false
            startedInsidePanel = false
            shake.reset()
            if wasContentDrag, openedForDrag, !dropped, !sharePresenting, !modalPresenting {
                scheduleClose()
            }
            return
        }

        if !isPressed {
            lastIdleChangeCount = changeCount
            return
        }

        guard !startedInsidePanel else { return }
        guard Kernel.shared.isEnabled(ShelfIdentifier.ownerID) else { return }

        if !contentDrag, changeCount != downChangeCount, hasDroppableContent {
            contentDrag = true
            dropped = false
            shake.reset()
        }
        guard contentDrag else { return }

        if isDragSession, popoverFrame?() != nil {
            cancelScheduledClose()
            return
        }

        let hitIcon = statusItemFrame?()?.contains(point) == true
        let didShake = shake.feed(point: point, at: now)
        if hitIcon || didShake {
            present()
        }
    }

    private func present() {
        isDragSession = true
        openedForDrag = true
        cancelScheduledClose()
        onPresentShelf?()
    }

    private func noteDropLanded() {
        resetSession()
        contentDrag = false
        startedInsidePanel = false
        onDragCompleted?()
    }

    private func noteSharePresentation(_ presenting: Bool) {
        sharePresenting = presenting
        onSharePresentationChanged?(presenting)
        if presenting {
            cancelScheduledClose()
        }
    }

    private func scheduleClose() {
        guard closeTask == nil else { return }
        closeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(FluidTheme.Timing.SHELF_CLOSE_DELAY))
            guard !Task.isCancelled, let self else { return }
            self.closeTask = nil
            guard self.isDragSession, !self.dropped, !self.sharePresenting, !self.modalPresenting, !self.contentDrag else { return }
            self.onDismissShelf?()
        }
    }

    private func cancelScheduledClose() {
        closeTask?.cancel()
        closeTask = nil
    }

    private var hasDroppableContent: Bool {
        dragPasteboard.types?.contains(where: Self.SUPPORTED_PASTEBOARD_TYPES.contains) ?? false
    }
}
