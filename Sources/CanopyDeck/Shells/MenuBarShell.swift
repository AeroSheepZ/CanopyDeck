import AppKit
import CanopyDeckKit
import Observation
import QuartzCore
import SwiftUI

/// 菜单栏面板当前选中的工具、箭头锚点与实测高度缓存，会话期间记住上次停留页与尺寸。
@MainActor
@Observable
final class MenuBarPopoverModel {
    var selectedOwnerID: String?
    var measuredContentHeights: [String: CGFloat] = [:]
    var topBarHeight: CGFloat = 0
    var arrowCenterX: CGFloat = FluidTheme.Dimension.POPOVER_WIDTH / 2
}

/// 自定义无边框气泡面板：替代系统玻璃 `NSPopover`，让箭头、边框与纸纹完全跟随自然有机风。
private final class PopoverPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

private enum PopoverKeyCode {
    static let ansiX: UInt16 = 0x07
    static let ansi1: UInt16 = 0x12
    static let ansi2: UInt16 = 0x13
    static let ansi3: UInt16 = 0x14
    static let ansi4: UInt16 = 0x15
    static let ansi5: UInt16 = 0x17
    static let ansiO: UInt16 = 0x1F
    static let ansiP: UInt16 = 0x23
    static let returnKey: UInt16 = 0x24
    static let tab: UInt16 = 0x30
    static let space: UInt16 = 0x31
    static let delete: UInt16 = 0x33
    static let escape: UInt16 = 0x35
    static let keypadEnter: UInt16 = 0x4C
    static let forwardDelete: UInt16 = 0x75
    static let downArrow: UInt16 = 0x7D
    static let upArrow: UInt16 = 0x7E
    static let toolTabKeys: [UInt16] = [ansi1, ansi2, ansi3, ansi4, ansi5]
}

/// 承担菜单栏气泡开合缩放的根容器视图（AppKit 默认左下角原点，确保 `bounds.height` 始终对应顶部箭头尖端）。
private final class PopoverMotionContainerView: NSView {
    override var isFlipped: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
    }
}

/// 菜单栏外壳。左键打开贴着图标的下拉气泡面板，失焦即收；右键保留设置和退出。
@MainActor
final class MenuBarShell: NSObject, CanopyPlugin, NSWindowDelegate, NSMenuDelegate, @unchecked Sendable {
    let id = ShellID.menuBar
    let displayName = String(localized: "菜单栏", bundle: .module)
    let isViewport = true

    private var statusItem: NSStatusItem?
    private var popoverPanel: PopoverPanel?
    private var popoverMotionView: PopoverMotionContainerView?
    private var popoverHostingController: NSHostingController<AnyView>?
    private var popoverGlobalMouseMonitor: Any?
    private var popoverKeyMonitor: Any?
    private var popoverAllowsTransientClose = true
    private var popoverPresentingShare = false
    private var popoverIsOpenTarget = false
    private var popoverAnimationGeneration: UInt64 = 0
    private var targetPopoverHeight: CGFloat?
    private var activeModalSources: Set<ShelfModalSource> = []
    private var quickLookShownAt: TimeInterval = 0
    private var popoverPresentingModal: Bool {
        !activeModalSources.isEmpty
    }
    private var lastPopoverResignCloseAt: TimeInterval = 0
    private var pendingPopoverHeight: CGFloat?
    private var heightUpdateScheduled = false
    private let popoverModel = MenuBarPopoverModel()
    private let popoverKeyboard = PopoverKeyboardBridge()
    private let shelfDrop = ShelfDropShell()
    private var popoverDefaultLevel: NSWindow.Level?
    private var statusIconKey = ""
    private var presentingChromeMenu = false
    private var refreshTimer: Timer?
    private var isObservingMetricPreference = false
    private var metricObservationGeneration: UInt64 = 0
    private var lastObservedMetricSignature: String?
    private var mainWindow: NSWindow?
    private let mainWindowModel = MainWindowModel()
    private var languageDraft: SettingsLanguageDraft?
    private var hudPanel: NSPanel?
    private var appearanceObserver: NSObjectProtocol?

    func activate(_ kernel: Kernel) {
        ensureItem()
        startRefresh()
        observeAppearancePreference()
        ShellMessageRoute.install(kernel: kernel)
        MessageCenter.shared.onPresentationChange = { [weak self] in
            self?.syncHUD()
        }
        kernel.onCommandShortcut = { [weak self] ownerID in
            self?.showPopover(ownerID: ownerID)
        }
        kernel.onPluginOpen = { [weak self] ownerID in
            self?.showPopover(ownerID: ownerID)
        }
        kernel.onOpenSettings = { [weak self] in
            self?.presentSettings()
        }
        kernel.onOpenProjectsWindow = { [weak self] in
            self?.presentProjects()
        }
        kernel.hooks.chooseDirectory = { [weak self] in
            self?.presentDirectoryPickerWithoutClosingPopover()
        }
        kernel.addResultHandler(id: id) { [weak self] title, message, isFailure in
            self?.presentDirectResult(title: title, message: message, isFailure: isFailure)
        }
        shelfDrop.statusItemFrame = { [weak self] in
            self?.statusButtonScreenFrame()
        }
        shelfDrop.popoverFrame = { [weak self] in
            guard let self, self.popoverIsOpenTarget, let panel = self.popoverPanel, panel.isVisible else { return nil }
            return panel.frame
        }
        shelfDrop.onPresentShelf = { [weak self] in
            self?.showPopover(ownerID: ShelfIdentifier.ownerID, focusWindow: false, forDrag: true)
        }
        shelfDrop.onDismissShelf = { [weak self] in
            self?.closePopover()
        }
        shelfDrop.onSharePresentationChanged = { [weak self] presenting in
            self?.updatePopoverShareLevel(presenting)
        }
        shelfDrop.onDragCompleted = { [weak self] in
            self?.exitDragModeToTransient(makeKey: false)
        }
        ShelfEvents.onModalSourceChanged = { [weak self] source, presenting in
            self?.setModalSource(source, presenting: presenting)
        }
        shelfDrop.start()
        syncHUD()
    }

    func deactivate() {
        shelfDrop.stop()
        shelfDrop.onDragCompleted = nil
        ShelfEvents.onModalSourceChanged = nil
        closePopover(animated: false)
        if let popoverPanel {
            popoverPanel.delegate = nil
            popoverPanel.onCancel = nil
            popoverPanel.close()
        }
        popoverPanel = nil
        popoverMotionView = nil
        popoverHostingController = nil
        closeHUD()
        hudPanel?.close()
        hudPanel = nil
        MessageCenter.shared.onPresentationChange = nil
        Kernel.shared.removeResultHandler(id: id)
        Kernel.shared.onCommandShortcut = nil
        Kernel.shared.onPluginOpen = nil
        Kernel.shared.onOpenSettings = nil
        Kernel.shared.onOpenProjectsWindow = nil
        mainWindow?.close()
        mainWindow = nil
        languageDraft?.discardIfNeeded()
        languageDraft = nil
        AppActivation.setMainWindowVisible(false)
        Kernel.shared.hooks.chooseDirectory = nil
        isObservingMetricPreference = false
        metricObservationGeneration &+= 1
        lastObservedMetricSignature = nil
        stopRefreshTimer()
        if let appearanceObserver {
            NotificationCenter.default.removeObserver(appearanceObserver)
            self.appearanceObserver = nil
        }
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        statusIconKey = ""
    }

    func ensureItem() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = item.button {
                button.image = StatusItemIcon.statusImage
                button.image?.accessibilityDescription = "CanopyDeck"
                button.target = self
                button.action = #selector(statusClicked(_:))
                button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            }
            statusItem = item
        }
        refreshIndicator()
    }

    private func performAfterMenuTracking(_ work: @escaping @MainActor () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated(work)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func currentMetricSignature() -> String {
        let settings = SettingsStore.shared.settings
        return "\(settings.menuBarDisplayStyle.rawValue)|\(settings.leadingStatusID ?? "")"
    }

    private func startRefresh() {
        guard !isObservingMetricPreference else { return }
        isObservingMetricPreference = true
        metricObservationGeneration &+= 1
        lastObservedMetricSignature = nil
        observeMetricPreference()
        syncMetricRefresh()
    }

    private func observeMetricPreference() {
        guard isObservingMetricPreference else { return }
        let generation = metricObservationGeneration
        let current = withObservationTracking {
            currentMetricSignature()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self,
                      self.isObservingMetricPreference,
                      self.metricObservationGeneration == generation else { return }
                let next = self.currentMetricSignature()
                if self.lastObservedMetricSignature != next {
                    self.syncMetricRefresh()
                }
                self.observeMetricPreference()
            }
        }
        lastObservedMetricSignature = current
    }

    private func syncMetricRefresh() {
        let style = SettingsStore.shared.settings.menuBarDisplayStyle
        lastObservedMetricSignature = currentMetricSignature()
        if style == .iconOnly {
            stopRefreshTimer()
            if !presentingChromeMenu, statusItem?.button != nil {
                showMetric(style: .iconOnly, systemImage: nil, indicatorLabel: "", indicator: "")
            }
        } else {
            ensureRefreshTimer()
            refreshIndicator()
        }
    }

    private func ensureRefreshTimer() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshIndicator()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func refreshIndicator() {
        guard !presentingChromeMenu else { return }
        guard statusItem?.button != nil else { return }
        let style = SettingsStore.shared.settings.menuBarDisplayStyle
        guard style != .iconOnly else {
            stopRefreshTimer()
            showMetric(style: .iconOnly, systemImage: nil, indicatorLabel: "", indicator: "")
            return
        }
        let status = Kernel.shared.leadingStatus()
        let indicator = status?.indicator ?? ""
        let indicatorLabel = indicator.isEmpty ? "" : (status?.indicatorLabel ?? "")
        showMetric(
            style: style,
            systemImage: indicator.isEmpty ? nil : status?.systemImage,
            indicatorLabel: indicatorLabel,
            indicator: indicator
        )
    }

    private func showMetric(style: MenuBarDisplayStyle, systemImage: String?, indicatorLabel: String, indicator: String) {
        let key = "\(style.rawValue)\n\(systemImage ?? "")\n\(indicatorLabel)\n\(indicator)"
        guard key != statusIconKey else { return }
        statusIconKey = key
        let image: NSImage?
        switch style {
        case .iconOnly:
            image = StatusItemIcon.statusImage
        case .iconAndMetric:
            image = indicator.isEmpty
                ? StatusItemIcon.statusImage
                : StatusItemIcon.brandedMetricImage(prefix: indicatorLabel, text: indicator)
        case .metricOnly:
            image = indicator.isEmpty
                ? StatusItemIcon.statusImage
                : StatusItemIcon.metricImage(systemName: systemImage, text: indicator)
        }
        statusItem?.button?.image = image
        let spokenValue = indicator.replacingOccurrences(of: "\n", with: " ")
        let cleanLabel = indicatorLabel.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken: String
        if style == .iconOnly || spokenValue.isEmpty {
            spoken = "CanopyDeck"
        } else if style == .iconAndMetric && !cleanLabel.isEmpty {
            spoken = "\(cleanLabel) \(spokenValue)"
        } else {
            spoken = spokenValue
        }
        statusItem?.button?.image?.accessibilityDescription = spoken
    }

    @objc private func statusClicked(_ sender: Any?) {
        if presentingChromeMenu { return }
        let event = NSApp.currentEvent
        let isRight = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isRight {
            closePopover(animated: false)
            popUpChromeMenu()
            return
        }
        togglePopover()
    }

    private func ensurePopoverPanel() -> PopoverPanel {
        if let popoverPanel { return popoverPanel }
        let initialContent = PopoverLayout.contentHeight(for: popoverModel.selectedOwnerID, model: popoverModel)
        let initialHeight = PopoverLayout.totalHeight(contentHeight: initialContent, model: popoverModel)
        let initialSize = NSSize(width: FluidTheme.Dimension.POPOVER_WIDTH, height: initialHeight)

        let controller = NSHostingController(rootView: AnyView(
            MenuBarPopoverView(
                model: popoverModel,
                onOpenSettings: { [weak self] in self?.presentSettings() },
                onHeightChange: { [weak self] height in self?.updatePopoverHeight(height) },
                onSelectTab: { [weak self] ownerID in self?.selectToolTab(ownerID: ownerID) }
            )
            .environment(\.popoverKeyboard, popoverKeyboard)
        ))
        let container = PopoverMotionContainerView(frame: NSRect(origin: .zero, size: initialSize))
        container.autoresizingMask = [.width, .height]
        controller.sizingOptions = []
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor
        controller.view.frame = container.bounds
        controller.view.autoresizingMask = [.width, .height]
        container.addSubview(controller.view)

        let panel = PopoverPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onCancel = { [weak self] in
            guard let self else { return }
            self.pruneExpiredQuickLookSource()
            guard self.popoverIsOpenTarget,
                  self.popoverAllowsTransientClose,
                  !self.popoverPresentingShare,
                  !self.popoverPresentingModal else { return }
            if let textView = self.popoverPanel?.firstResponder as? NSTextView, textView.hasMarkedText() {
                return
            }
            if self.popoverKeyboard.hasActiveMarkedText {
                return
            }
            if self.popoverKeyboard.handle(.escape) {
                return
            }
            self.closePopover()
        }
        panel.contentView = container
        AppPresentation.applyAppearance(to: panel)
        popoverDefaultLevel = panel.level
        popoverMotionView = container
        popoverHostingController = controller
        popoverPanel = panel
        return panel
    }

    private func resetMotionLayer(_ layer: CALayer?) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }

    private func anchoredScaleTransform(scaleX: CGFloat, scaleY: CGFloat, anchorX: CGFloat, anchorY: CGFloat) -> CATransform3D {
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, anchorX, anchorY, 0)
        transform = CATransform3DScale(transform, scaleX, scaleY, 1)
        transform = CATransform3DTranslate(transform, -anchorX, -anchorY, 0)
        return transform
    }

    private func positionPopoverPanel(
        _ panel: PopoverPanel,
        height: CGFloat,
        animated: Bool = false,
        invalidateShadowAfterLayout: Bool = false
    ) {
        let width = FluidTheme.Dimension.POPOVER_WIDTH
        let margin = FluidTheme.Dimension.POPOVER_SCREEN_MARGIN
        let buttonFrame = statusButtonScreenFrame()
        let anchorPoint = buttonFrame.map { NSPoint(x: $0.midX, y: $0.minY) } ?? NSEvent.mouseLocation
        // 优先取状态栏图标所在窗口的屏幕（自动隐藏滑出屏顶时仍精准），再回退矩形/锚点命中。
        let screen = statusItem?.button?.window?.screen
            ?? buttonFrame.flatMap { rect in NSScreen.screens.first { $0.frame.intersects(rect) } }
            ?? NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(anchorPoint) }
            ?? NSScreen.main
        let visible = screen?.visibleFrame
        let minX = (visible?.minX ?? 0) + margin
        let maxX = (visible?.maxX ?? (anchorPoint.x + width)) - width - margin
        let originX = min(max(anchorPoint.x - width / 2, minX), max(minX, maxX))
        let topGap = FluidTheme.Dimension.POPOVER_TOP_GAP
        let topY = (buttonFrame?.minY ?? anchorPoint.y) - topGap
        let rawOriginY = topY - height
        let originY: CGFloat
        if let visible {
            let minY = visible.minY + margin
            // 顶边按 POPOVER_TOP_GAP（2pt）钳制，避免在正常菜单栏下误用 8pt 边距把箭头下移 6pt。
            let maxY = visible.maxY - height - topGap
            originY = min(max(rawOriginY, minY), max(minY, maxY))
        } else {
            originY = rawOriginY
        }
        let arrowPadding = FluidTheme.Panel.CARD_CORNER_RADIUS + FluidTheme.Dimension.POPOVER_ARROW_WIDTH / 2 + 4
        let rawArrowX = anchorPoint.x - originX
        let clampedArrowX = min(max(rawArrowX, arrowPadding), width - arrowPadding)
        let arrowMoved = abs(popoverModel.arrowCenterX - clampedArrowX) > 0.25
        if arrowMoved {
            popoverModel.arrowCenterX = clampedArrowX
        }
        let targetFrame = NSRect(x: originX, y: originY, width: width, height: height)
        let frameChanged = abs(panel.frame.origin.x - targetFrame.origin.x) > 0.5
            || abs(panel.frame.origin.y - targetFrame.origin.y) > 0.5
            || abs(panel.frame.width - targetFrame.width) > 0.5
            || abs(panel.frame.height - targetFrame.height) > 0.5
        targetPopoverHeight = targetFrame.height
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if frameChanged {
            if animated && panel.isVisible && popoverIsOpenTarget && !reduceMotion {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = FluidTheme.Timing.POPOVER_RESIZE_DURATION
                    context.timingFunction = FluidTheme.Timing.popoverExpandTimingFunction
                    panel.animator().setFrame(targetFrame, display: true)
                } completionHandler: { [weak panel] in
                    Task { @MainActor in
                        guard let panel, panel.isVisible else { return }
                        panel.invalidateShadow()
                    }
                }
            } else {
                panel.setFrame(targetFrame, display: panel.isVisible)
                if panel.isVisible && (arrowMoved || invalidateShadowAfterLayout || !animated || reduceMotion) {
                    panel.invalidateShadow()
                }
            }
        } else if panel.isVisible && (arrowMoved || invalidateShadowAfterLayout) {
            panel.invalidateShadow()
        }
    }

    private func updatePopoverHeight(_ height: CGFloat, immediate: Bool = false) {
        guard popoverIsOpenTarget, let panel = popoverPanel, panel.isVisible else { return }
        let baseline = targetPopoverHeight ?? panel.frame.height
        guard abs(baseline - height) > 0.5 else { return }
        if immediate {
            pendingPopoverHeight = nil
            positionPopoverPanel(panel, height: height, animated: true)
            return
        }
        pendingPopoverHeight = height
        guard !heightUpdateScheduled else { return }
        heightUpdateScheduled = true
        // 偏好回调来自 SwiftUI 布局过程，延后到当前回合结束后再发起窗口尺寸过渡，避免重入告警。
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.heightUpdateScheduled = false
            guard let nextHeight = self.pendingPopoverHeight else { return }
            self.pendingPopoverHeight = nil
            guard self.popoverIsOpenTarget, let panel = self.popoverPanel, panel.isVisible else { return }
            let liveBaseline = self.targetPopoverHeight ?? panel.frame.height
            guard abs(liveBaseline - nextHeight) > 0.5 else { return }
            self.positionPopoverPanel(panel, height: nextHeight, animated: true)
        }
    }

    private func togglePopover() {
        if popoverIsOpenTarget {
            closePopover()
        } else {
            if ProcessInfo.processInfo.systemUptime - lastPopoverResignCloseAt < 0.2 {
                lastPopoverResignCloseAt = 0
                return
            }
            showPopover(ownerID: nil)
        }
    }

    private func statusButtonScreenFrame() -> NSRect? {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return nil }
        return buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func installPopoverDismissMonitor() {
        removePopoverDismissMonitor()
        popoverGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      self.popoverIsOpenTarget,
                      let panel = self.popoverPanel,
                      panel.isVisible else { return }
                self.pruneExpiredQuickLookSource()
                guard self.popoverAllowsTransientClose,
                      !self.popoverPresentingShare,
                      !self.popoverPresentingModal else { return }
                let point = NSEvent.mouseLocation
                if panel.frame.contains(point) { return }
                if self.statusButtonScreenFrame()?.contains(point) == true { return }
                self.closePopover()
            }
        }
    }

    private func removePopoverDismissMonitor() {
        if let monitor = popoverGlobalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            popoverGlobalMouseMonitor = nil
        }
    }

    private func installPopoverKeyMonitor() {
        removePopoverKeyMonitor()
        popoverKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                self?.handlePopoverKeyEvent(event) ?? false
            }
            return consumed ? nil : event
        }
    }

    private func removePopoverKeyMonitor() {
        if let monitor = popoverKeyMonitor {
            NSEvent.removeMonitor(monitor)
            popoverKeyMonitor = nil
        }
    }

    private func selectToolTab(ownerID: String) {
        exitDragModeToTransient(makeKey: true)
        popoverModel.selectedOwnerID = ownerID
        Kernel.shared.focus(ownerID: ownerID)
        // 已缓存目标页高度时同步启动窗口伸缩过渡，避免气泡先变高/变矮导致的切页闪烁；未缓存页保留当前高度待首帧实测后一次平滑到位。
        if let cached = popoverModel.measuredContentHeights[ownerID], cached > 0 {
            let nextTotal = PopoverLayout.totalHeight(contentHeight: cached, model: popoverModel)
            updatePopoverHeight(nextTotal, immediate: true)
        }
        if popoverKeyboard.isPanelInteractive {
            popoverKeyboard.requestSearchFocus()
        }
    }

    private func selectToolTab(index: Int) -> Bool {
        let tabs = PopoverLayout.toolTabs(kernel: Kernel.shared, settings: SettingsStore.shared)
        guard tabs.indices.contains(index) else { return false }
        selectToolTab(ownerID: tabs[index].id)
        return true
    }

    private func switchToolTab(byOffset delta: Int) -> Bool {
        let tabs = PopoverLayout.toolTabs(kernel: Kernel.shared, settings: SettingsStore.shared)
        guard tabs.count > 1 else { return false }
        let currentID = PopoverLayout.resolvedOwnerID(
            preferred: popoverModel.selectedOwnerID,
            kernel: Kernel.shared,
            settings: SettingsStore.shared
        )
        let currentIndex = tabs.firstIndex(where: { $0.id == currentID }) ?? 0
        let nextIndex = (currentIndex + delta + tabs.count) % tabs.count
        selectToolTab(ownerID: tabs[nextIndex].id)
        return true
    }

    private func handlePopoverKeyEvent(_ event: NSEvent) -> Bool {
        guard popoverIsOpenTarget,
              let panel = popoverPanel,
              panel.isVisible,
              event.window === panel,
              panel.isKeyWindow else {
            return false
        }
        pruneExpiredQuickLookSource()
        guard popoverAllowsTransientClose,
              !popoverPresentingShare,
              !popoverPresentingModal,
              popoverKeyboard.isPanelInteractive else {
            return false
        }
        // 中文输入法组字期间绝不拦截任何按键，全部交还输入法处理。
        if let textView = panel.firstResponder as? NSTextView, textView.hasMarkedText() {
            return false
        }
        if popoverKeyboard.hasActiveMarkedText {
            return false
        }

        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let keyCode = event.keyCode
        let isTextInputFocused = panel.firstResponder is NSTextView

        // 工具标签直切：物理键码 Cmd+1..5（不拦截系统 Cmd+Q / Cmd+, / Cmd+W / 编辑快捷键）。
        if modifiers == .command, let index = PopoverKeyCode.toolTabKeys.firstIndex(of: keyCode) {
            return selectToolTab(index: index)
        }

        // 工具标签轮切：仅保留 Ctrl+Tab / Ctrl+Shift+Tab，普通 Tab / Shift+Tab 交还页内焦点与 VoiceOver 导航。
        if keyCode == PopoverKeyCode.tab {
            if modifiers == .control {
                return switchToolTab(byOffset: 1)
            }
            if modifiers == [.control, .shift] {
                return switchToolTab(byOffset: -1)
            }
            return false
        }

        // Escape：已登记协调桥的页面由桥先清搜索再收起；未登记页面（如开发服务）交给自身 SwiftUI 与 cancelOperation。
        if keyCode == PopoverKeyCode.escape && modifiers.isEmpty {
            guard popoverKeyboard.hasRegisteredHandler else {
                return false
            }
            if !popoverKeyboard.handle(.escape) {
                closePopover()
            }
            return true
        }

        guard popoverKeyboard.hasRegisteredHandler else {
            return false
        }

        if keyCode == PopoverKeyCode.upArrow && modifiers.isEmpty {
            return popoverKeyboard.handle(.moveUp)
        }
        if keyCode == PopoverKeyCode.downArrow && modifiers.isEmpty {
            return popoverKeyboard.handle(.moveDown)
        }
        if keyCode == PopoverKeyCode.returnKey || keyCode == PopoverKeyCode.keypadEnter {
            if modifiers.isEmpty {
                return popoverKeyboard.handle(.submit(suppressPaste: false))
            }
            if modifiers == .command {
                return popoverKeyboard.handle(.submit(suppressPaste: true))
            }
            return false
        }
        if modifiers == .command && keyCode == PopoverKeyCode.ansiO {
            return popoverKeyboard.handle(.open)
        }
        if modifiers == [.command, .shift] && keyCode == PopoverKeyCode.ansiP {
            return popoverKeyboard.handle(.togglePin)
        }
        if modifiers == .control && keyCode == PopoverKeyCode.ansiX {
            return popoverKeyboard.handle(.delete)
        }

        // 暂存架快速查看与移除键仅在非文本输入态生效，避免吞掉搜索框空格与退格。
        if !isTextInputFocused {
            if keyCode == PopoverKeyCode.space && modifiers.isEmpty {
                return popoverKeyboard.handle(.preview)
            }
            if (keyCode == PopoverKeyCode.delete || keyCode == PopoverKeyCode.forwardDelete) && modifiers.isEmpty {
                return popoverKeyboard.handle(.deleteSelection)
            }
        }

        return false
    }

    private func showPopover(ownerID: String?, focusWindow: Bool = true, forDrag: Bool = false) {
        ensureItem()
        if let ownerID {
            popoverModel.selectedOwnerID = ownerID
            Kernel.shared.focus(ownerID: ownerID)
        }
        let panel = ensurePopoverPanel()
        let wasVisible = panel.isVisible
        let wasOpenTarget = popoverIsOpenTarget
        let previousHeight = panel.frame.height
        let previousArrowX = popoverModel.arrowCenterX
        let motionLayer = popoverMotionView?.layer
        let interruptedTransform = wasVisible ? (motionLayer?.presentation()?.transform ?? motionLayer?.transform) : nil
        let activeID = PopoverLayout.resolvedOwnerID(
            preferred: ownerID ?? popoverModel.selectedOwnerID,
            kernel: Kernel.shared,
            settings: SettingsStore.shared
        )
        let activeContent = PopoverLayout.contentHeight(for: activeID, model: popoverModel)
        let targetHeight = PopoverLayout.totalHeight(contentHeight: activeContent, model: popoverModel)
        AppPresentation.applyAppearance(to: panel)
        if forDrag {
            popoverAllowsTransientClose = false
            popoverKeyboard.isPanelInteractive = false
        } else {
            shelfDrop.resetSession()
            popoverAllowsTransientClose = true
            popoverKeyboard.isPanelInteractive = focusWindow
        }
        lastPopoverResignCloseAt = 0
        pruneExpiredQuickLookSource()
        syncPopoverLevel()
        popoverIsOpenTarget = true
        popoverAnimationGeneration &+= 1
        let generation = popoverAnimationGeneration
        panel.ignoresMouseEvents = false

        let shouldAnimateResize = wasVisible && wasOpenTarget
        positionPopoverPanel(panel, height: targetHeight, animated: shouldAnimateResize, invalidateShadowAfterLayout: false)
        if !wasVisible {
            // 首次打开先强制布局读取真实内容高度并同步重设 frame，避免开启动画中途二次跳变。
            panel.contentView?.layoutSubtreeIfNeeded()
            let settledContent = PopoverLayout.contentHeight(for: activeID, model: popoverModel)
            let settledHeight = PopoverLayout.totalHeight(contentHeight: settledContent, model: popoverModel)
            if abs(panel.frame.height - settledHeight) > 0.5 {
                positionPopoverPanel(panel, height: settledHeight, animated: false, invalidateShadowAfterLayout: false)
            }
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let openStartTransform = anchoredScaleTransform(
            scaleX: FluidTheme.Timing.POPOVER_OPEN_SCALE_X,
            scaleY: FluidTheme.Timing.POPOVER_OPEN_SCALE_Y,
            anchorX: popoverModel.arrowCenterX,
            anchorY: panel.frame.height
        )
        if !wasVisible {
            if let motionLayer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                motionLayer.removeAllAnimations()
                motionLayer.transform = reduceMotion ? CATransform3DIdentity : openStartTransform
                CATransaction.commit()
            }
            panel.alphaValue = reduceMotion ? 1.0 : 0.0
        }

        if focusWindow {
            panel.makeKeyAndOrderFront(nil)
            if !forDrag {
                popoverKeyboard.requestSearchFocus()
            }
        } else {
            panel.orderFrontRegardless()
        }

        if wasVisible && wasOpenTarget {
            resetMotionLayer(motionLayer)
            panel.alphaValue = 1.0
            if ownerID != nil {
                panel.invalidateShadow()
            }
        } else if reduceMotion {
            resetMotionLayer(motionLayer)
            panel.alphaValue = 1.0
            panel.invalidateShadow()
        } else {
            let startTransform: CATransform3D
            if wasVisible, let live = interruptedTransform {
                // 退场未结束即切到不同高度或锚点重新呼出时，保留实时缩放分量并按新顶部锚点重建变换，避免气泡顶边上漂。
                if abs(previousHeight - panel.frame.height) > 0.5 || abs(previousArrowX - popoverModel.arrowCenterX) > 0.5 {
                    startTransform = anchoredScaleTransform(
                        scaleX: live.m11,
                        scaleY: live.m22,
                        anchorX: popoverModel.arrowCenterX,
                        anchorY: panel.frame.height
                    )
                } else {
                    startTransform = live
                }
            } else {
                startTransform = openStartTransform
            }
            if let motionLayer {
                let anim = CABasicAnimation(keyPath: "transform")
                anim.fromValue = NSValue(caTransform3D: startTransform)
                anim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                anim.duration = FluidTheme.Timing.POPOVER_EXPAND_DURATION
                anim.timingFunction = FluidTheme.Timing.popoverExpandTimingFunction
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                motionLayer.transform = CATransform3DIdentity
                motionLayer.add(anim, forKey: "popoverScale")
                CATransaction.commit()
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = FluidTheme.Timing.POPOVER_EXPAND_DURATION
                context.timingFunction = FluidTheme.Timing.popoverExpandTimingFunction
                panel.animator().alphaValue = 1.0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self,
                          self.popoverAnimationGeneration == generation,
                          self.popoverIsOpenTarget,
                          let panel = self.popoverPanel,
                          panel.isVisible else { return }
                    panel.invalidateShadow()
                }
            }
        }

        // 仅安排一次异步复核，承接首帧之后多阶段 SwiftUI 高度偏好上报。
        DispatchQueue.main.async { [weak self] in
            guard let self, self.popoverIsOpenTarget, let panel = self.popoverPanel, panel.isVisible else { return }
            let liveID = PopoverLayout.resolvedOwnerID(
                preferred: self.popoverModel.selectedOwnerID,
                kernel: Kernel.shared,
                settings: SettingsStore.shared
            )
            let liveHeight = PopoverLayout.totalHeight(
                contentHeight: PopoverLayout.contentHeight(for: liveID, model: self.popoverModel),
                model: self.popoverModel
            )
            let baseline = self.targetPopoverHeight ?? panel.frame.height
            if abs(baseline - liveHeight) > 0.5 {
                self.positionPopoverPanel(panel, height: liveHeight, animated: true, invalidateShadowAfterLayout: true)
            }
        }
        installPopoverDismissMonitor()
        if focusWindow && !forDrag {
            installPopoverKeyMonitor()
        } else {
            removePopoverKeyMonitor()
        }
        MessageCenter.shared.popoverVisible = true
    }

    private func exitDragModeToTransient(makeKey: Bool) {
        guard popoverIsOpenTarget, let panel = popoverPanel, panel.isVisible else { return }
        guard !popoverAllowsTransientClose else { return }
        shelfDrop.resetSession()
        popoverAllowsTransientClose = true
        popoverKeyboard.isPanelInteractive = true
        installPopoverDismissMonitor()
        installPopoverKeyMonitor()
        if makeKey, !popoverPresentingShare, !popoverPresentingModal {
            panel.makeKey()
        }
    }

    private func syncPopoverLevel() {
        guard let panel = popoverPanel else { return }
        if popoverDefaultLevel == nil {
            popoverDefaultLevel = panel.level
        }
        if popoverPresentingModal {
            // 降级到 normal 确保系统 NSOpenPanel（modalPanel 层级 8）与快速查看面板不会被 popUpMenu（101）遮挡。
            panel.level = .normal
        } else if popoverPresentingShare {
            panel.level = .floating
        } else {
            panel.level = popoverDefaultLevel ?? .popUpMenu
        }
    }

    private func updatePopoverShareLevel(_ presenting: Bool) {
        popoverPresentingShare = presenting
        syncPopoverLevel()
    }

    private func pruneExpiredQuickLookSource() {
        guard activeModalSources.contains(.quickLook) else { return }
        guard ProcessInfo.processInfo.systemUptime - quickLookShownAt > 0.25 else { return }
        if !ShelfHost.isQuickLookVisible {
            activeModalSources.remove(.quickLook)
            shelfDrop.setModalPresenting(popoverPresentingModal)
            syncPopoverLevel()
        }
    }

    private func setModalSource(_ source: ShelfModalSource, presenting: Bool) {
        if presenting {
            if source == .quickLook {
                quickLookShownAt = ProcessInfo.processInfo.systemUptime
            }
            activeModalSources.insert(source)
        } else {
            activeModalSources.remove(source)
        }
        pruneExpiredQuickLookSource()
        let active = popoverPresentingModal
        shelfDrop.setModalPresenting(active)
        syncPopoverLevel()
        if !active, popoverIsOpenTarget, let panel = popoverPanel, panel.isVisible, popoverAllowsTransientClose, !popoverPresentingShare {
            panel.makeKey()
        }
    }

    private func presentDirectoryPickerWithoutClosingPopover() -> String? {
        // 已有异步面板时直接前置返回，不改写面板关闭策略也不抢回焦点。
        if ServiceDirectoryPicker.focusExistingPanelIfOpen() {
            return nil
        }
        let wasShown = popoverIsOpenTarget && popoverPanel?.isVisible == true
        if wasShown {
            setModalSource(.directoryPicker, presenting: true)
        }
        defer {
            if wasShown {
                setModalSource(.directoryPicker, presenting: false)
            }
        }
        return ServiceDirectoryPicker.chooseDirectoryDirect()
    }

    private func closePopover(animated: Bool = true) {
        removePopoverDismissMonitor()
        removePopoverKeyMonitor()
        pendingPopoverHeight = nil
        targetPopoverHeight = nil
        shelfDrop.resetSession()
        popoverAllowsTransientClose = true
        popoverKeyboard.isPanelInteractive = false
        popoverPresentingShare = false
        activeModalSources.remove(.directoryPicker)
        activeModalSources.remove(.shareFilePicker)
        if !ShelfHost.isQuickLookVisible {
            activeModalSources.remove(.quickLook)
        }
        shelfDrop.setModalPresenting(popoverPresentingModal)
        MessageCenter.shared.popoverVisible = false

        let wasOpenTarget = popoverIsOpenTarget
        let motionLayer = popoverMotionView?.layer
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // 退场动画进行中收到重复的带动画关闭请求时保持原退场进度，避免硬切断。
        if animated && !reduceMotion && !wasOpenTarget {
            return
        }

        popoverIsOpenTarget = false
        popoverAnimationGeneration &+= 1
        let generation = popoverAnimationGeneration

        guard let panel = popoverPanel, panel.isVisible else {
            return
        }
        panel.makeFirstResponder(nil)
        panel.ignoresMouseEvents = true

        if !animated || reduceMotion || !wasOpenTarget {
            resetMotionLayer(motionLayer)
            if let popoverDefaultLevel {
                panel.level = popoverDefaultLevel
            }
            panel.ignoresMouseEvents = false
            panel.orderOut(nil)
            panel.alphaValue = 1.0
            return
        }

        let startTransform = motionLayer?.presentation()?.transform ?? motionLayer?.transform ?? CATransform3DIdentity
        let endTransform = anchoredScaleTransform(
            scaleX: FluidTheme.Timing.POPOVER_CLOSE_SCALE_X,
            scaleY: FluidTheme.Timing.POPOVER_CLOSE_SCALE_Y,
            anchorX: popoverModel.arrowCenterX,
            anchorY: panel.frame.height
        )
        if let motionLayer {
            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = NSValue(caTransform3D: startTransform)
            anim.toValue = NSValue(caTransform3D: endTransform)
            anim.duration = FluidTheme.Timing.POPOVER_COLLAPSE_DURATION
            anim.timingFunction = FluidTheme.Timing.popoverCollapseTimingFunction
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            motionLayer.transform = endTransform
            motionLayer.add(anim, forKey: "popoverScale")
            CATransaction.commit()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = FluidTheme.Timing.POPOVER_COLLAPSE_DURATION
            context.timingFunction = FluidTheme.Timing.popoverCollapseTimingFunction
            panel.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self,
                      self.popoverAnimationGeneration == generation,
                      !self.popoverIsOpenTarget,
                      let panel = self.popoverPanel else { return }
                self.resetMotionLayer(self.popoverMotionView?.layer)
                if let popoverDefaultLevel = self.popoverDefaultLevel {
                    panel.level = popoverDefaultLevel
                }
                panel.ignoresMouseEvents = false
                panel.orderOut(nil)
                panel.alphaValue = 1.0
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === popoverPanel else { return }
        guard popoverIsOpenTarget else { return }
        pruneExpiredQuickLookSource()
        guard popoverAllowsTransientClose,
              !popoverPresentingShare,
              !popoverPresentingModal else { return }
        // 仅在真实鼠标按下且光标位于状态栏图标内时让位给 statusClicked，避免悬停图标时 Cmd+Tab 滞留面板。
        let eventType = NSApp.currentEvent?.type
        let clickingStatusIcon = (eventType == .leftMouseDown || eventType == .rightMouseDown)
            && statusButtonScreenFrame()?.contains(NSEvent.mouseLocation) == true
        if clickingStatusIcon {
            return
        }
        lastPopoverResignCloseAt = ProcessInfo.processInfo.systemUptime
        closePopover()
    }

    private func presentDirectResult(title: String, message: String, isFailure: Bool) {
        ShellMessageRoute.record(kernel: Kernel.shared, title: title, message: message, isFailure: isFailure)
    }

    private func popUpChromeMenu() {
        guard let item = statusItem, let button = item.button else { return }
        let menu = makeChromeMenu()
        menu.delegate = self
        presentingChromeMenu = true
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
        presentingChromeMenu = false
        refreshIndicator()
    }

    private func makeChromeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let actions = ShellChromeCatalog.actions()
        for action in actions {
            if action == .quit {
                menu.addItem(.separator())
                let version = NSMenuItem(title: AppVersion.menuTitle, action: nil, keyEquivalent: "")
                version.isEnabled = false
                menu.addItem(version)
            }
            let item = NSMenuItem(
                title: action.title,
                action: #selector(performChromeAction(_:)),
                keyEquivalent: menuKeyEquivalent(action)
            )
            item.target = self
            item.representedObject = action.rawValue
            menu.addItem(item)
        }
        return menu
    }

    func menuDidClose(_ menu: NSMenu) {
        if statusItem?.menu === menu {
            statusItem?.menu = nil
        }
    }

    private func menuKeyEquivalent(_ action: ShellChromeAction) -> String {
        switch action {
        case .openSettings:
            return ","
        case .quit:
            return "q"
        case .checkForUpdates:
            return ""
        }
    }

    @objc private func performChromeAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = ShellChromeAction(rawValue: raw) else {
            return
        }
        performAfterMenuTracking {
            ShellChromeCatalog.perform(action)
        }
    }

    private func makeHUDPanel(content: NSView) -> NSPanel {
        let panel = NSPanel(
            contentRect: content.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        AppPresentation.applyAppearance(to: panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.contentView = content
        return panel
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        mainWindowModel.isFullScreen = true
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        mainWindowModel.isFullScreen = false
    }

    private func observeAppearancePreference() {
        guard appearanceObserver == nil else { return }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: .canopyDeckAppearanceDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyAppearancePreference()
            }
        }
        applyAppearancePreference()
    }

    private func applyAppearancePreference() {
        if let popoverPanel {
            AppPresentation.applyAppearance(to: popoverPanel)
            popoverPanel.contentView?.needsDisplay = true
            popoverPanel.invalidateShadow()
        }
        AppPresentation.applyAppearance(to: mainWindow)
        if let mainWindow {
            mainWindow.backgroundColor = FluidTheme.ColorPalette.backgroundNSColor
            mainWindow.contentView?.needsDisplay = true
        }
        AppPresentation.applyAppearance(to: hudPanel)
    }

    /// 面板未打开时，在光标所在屏幕底部正中短暂放一行轻提示。
    private func syncHUD() {
        let visible = !MessageCenter.shared.popoverVisible && MessageCenter.shared.hasPrompts
        guard visible else {
            closeHUD()
            return
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else { return }
        let margin = FluidTheme.Dimension.MESSAGE_HUD_SCREEN_MARGIN
        let limit = min(
            FluidTheme.Dimension.TOAST_EXPANDED_WIDTH,
            screen.visibleFrame.width - margin * 2
        )
        guard limit > 0 else {
            closeHUD()
            return
        }
        let width = MessageCenter.shared.hudWidth(maxWidth: limit)
        let height = FluidTheme.Dimension.MESSAGE_HUD_HEIGHT
        let host = NSHostingView(rootView: MessageHUDView())
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let panel = hudPanel ?? makeHUDPanel(content: host)
        panel.contentView = host
        panel.setContentSize(NSSize(width: width, height: height))
        hudPanel = panel
        let visibleFrame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(
            x: visibleFrame.midX - width / 2,
            y: visibleFrame.minY + margin
        ))
        panel.orderFrontRegardless()
    }

    private func closeHUD() {
        hudPanel?.orderOut(nil)
    }

    func presentSettings() {
        presentMainWindow(destination: .preferences)
    }

    func presentProjects() {
        presentMainWindow(destination: .services)
    }

    /// 统一 L3 主工作台入口：窗口已存在时原地切页前置，否则创建并加载目标页。
    private func presentMainWindow(destination: MainWindowDestination) {
        closePopover(animated: false)
        mainWindowModel.destination = destination
        if languageDraft != nil, let window = mainWindow {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            AppActivation.setMainWindowVisible(true)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let draft = SettingsLanguageDraft(baseline: SettingsStore.shared.settings.appLanguage)
        languageDraft = draft
        if let window = mainWindow {
            installMainContent(draft: draft, into: window)
        } else {
            mainWindow = makeMainWindow(languageDraft: draft)
        }
        AppActivation.setMainWindowVisible(true)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === mainWindow {
            languageDraft?.discardIfNeeded()
            languageDraft = nil
            AppActivation.setMainWindowVisible(false)
        }
    }

    private func makeMainWindow(languageDraft: SettingsLanguageDraft) -> NSWindow {
        let host = makeMainHostingView(languageDraft: languageDraft)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "CanopyDeck"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isOpaque = true
        window.backgroundColor = FluidTheme.ColorPalette.backgroundNSColor
        AppPresentation.applyAppearance(to: window)
        window.isReleasedWhenClosed = false
        window.delegate = self
        mainWindowModel.isFullScreen = window.styleMask.contains(.fullScreen)
        window.contentMinSize = NSSize(
            width: FluidTheme.Dimension.MAIN_WINDOW_MIN_WIDTH,
            height: FluidTheme.Dimension.MAIN_WINDOW_MIN_HEIGHT
        )
        window.contentView = makeMainRoot(hosting: host)
        window.setContentSize(host.frame.size)
        window.center()
        return window
    }

    private func installMainContent(draft: SettingsLanguageDraft, into window: NSWindow) {
        AppPresentation.applyAppearance(to: window)
        window.backgroundColor = FluidTheme.ColorPalette.backgroundNSColor
        let host = makeMainHostingView(languageDraft: draft)
        window.contentView = makeMainRoot(hosting: host)
    }

    private func makeMainHostingView(languageDraft: SettingsLanguageDraft) -> NSHostingView<SettingsWindowView> {
        let host = NSHostingView(rootView: SettingsWindowView(model: mainWindowModel, languageDraft: languageDraft))
        host.frame = NSRect(
            x: 0,
            y: 0,
            width: FluidTheme.Dimension.MAIN_WINDOW_WIDTH,
            height: FluidTheme.Dimension.MAIN_WINDOW_HEIGHT
        )
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        return host
    }

    /// 主窗改用实心纸感容器（左栏亚麻、右区暖米），在 `updateLayer` 中按实时外观解析动态背景色。
    private func makeMainRoot(hosting: NSView) -> NSView {
        let container = OrganicWindowRootView(frame: hosting.frame)
        container.autoresizingMask = [.width, .height]
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        return container
    }
}

private final class OrganicWindowRootView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = FluidTheme.ColorPalette.backgroundNSColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// 菜单栏面板工具列表与动态贴合高度计算，避免固定大窗留白。
@MainActor
private enum PopoverLayout {
    static func toolTabs(kernel: Kernel, settings: SettingsStore) -> [PopoverToolTab] {
        _ = settings.settings.pluginOrder
        _ = settings.settings.disabledPluginIDs
        return kernel.orderedPlugins().compactMap { plugin in
            guard !plugin.isViewport, !plugin.isService, kernel.isEnabled(plugin.id) else { return nil }
            let symbol = kernel.panels.first { $0.ownerID == plugin.id }?.systemImage
                ?? kernel.statuses.first { $0.ownerID == plugin.id && StatusRole.isIndicator($0) }?.systemImage
                ?? kernel.commands.first { $0.ownerID == plugin.id && $0.listed }?.systemImage
                ?? "square.grid.2x2"
            let hasContent = kernel.panels.contains { $0.ownerID == plugin.id }
                || kernel.statuses.contains { $0.ownerID == plugin.id && StatusRole.isIndicator($0) }
                || kernel.commands.contains { $0.ownerID == plugin.id && $0.listed }
            guard hasContent else { return nil }
            return PopoverToolTab(id: plugin.id, title: plugin.displayName, systemImage: symbol)
        }
    }

    static func resolvedOwnerID(preferred: String?, kernel: Kernel, settings: SettingsStore) -> String? {
        let tabs = toolTabs(kernel: kernel, settings: settings)
        if let preferred, tabs.contains(where: { $0.id == preferred }) {
            return preferred
        }
        return tabs.first?.id
    }

    static func clampedContentHeight(_ raw: CGFloat) -> CGFloat {
        min(
            FluidTheme.Dimension.POPOVER_MAX_CONTENT_HEIGHT,
            max(FluidTheme.Dimension.POPOVER_MIN_CONTENT_HEIGHT, ceil(raw))
        )
    }

    static func contentHeight(for ownerID: String?, model: MenuBarPopoverModel) -> CGFloat {
        guard let ownerID else { return FluidTheme.Dimension.POPOVER_MIN_CONTENT_HEIGHT }
        guard let cached = model.measuredContentHeights[ownerID], cached > 0 else {
            return FluidTheme.Dimension.POPOVER_INITIAL_CONTENT_HEIGHT
        }
        return clampedContentHeight(cached)
    }

    static func totalHeight(contentHeight: CGFloat, model: MenuBarPopoverModel) -> CGFloat {
        let bar = model.topBarHeight > 0
            ? model.topBarHeight
            : (FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE + FluidTheme.Panel.SECTION_SPACING * 2)
        return FluidTheme.Dimension.POPOVER_ARROW_HEIGHT + bar + FluidTheme.Panel.ROW_DIVIDER_HEIGHT + clampedContentHeight(contentHeight)
    }
}

/// 自然有机风菜单栏气泡轮廓（含顶部指向图标的三角形箭头，内缩 0.5pt 确保 1pt 暖线完整渲染）。
private struct PopoverBubbleShape: Shape {
    let cornerRadius: CGFloat
    let arrowWidth: CGFloat
    let arrowHeight: CGFloat
    let arrowCenterX: CGFloat

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: 0.5, dy: 0.5)
        let bodyTop = box.minY + arrowHeight
        let bodyHeight = max(0, box.height - arrowHeight)
        let radius = min(cornerRadius, min(box.width / 2, bodyHeight / 2))
        let halfArrow = arrowWidth / 2
        let clampedArrowX = min(
            max(arrowCenterX, box.minX + radius + halfArrow + 2),
            box.maxX - radius - halfArrow - 2
        )
        let arrowLeft = clampedArrowX - halfArrow
        let arrowRight = clampedArrowX + halfArrow

        var path = Path()
        path.move(to: CGPoint(x: box.minX + radius, y: bodyTop))
        path.addLine(to: CGPoint(x: arrowLeft, y: bodyTop))
        // 用 C1 连续的三次贝塞尔曲线衔接顶边与圆润顶点，呈现原生般丝滑柔和的气泡箭头。
        path.addCurve(
            to: CGPoint(x: clampedArrowX, y: box.minY),
            control1: CGPoint(x: arrowLeft + halfArrow * 0.42, y: bodyTop),
            control2: CGPoint(x: clampedArrowX - halfArrow * 0.30, y: box.minY)
        )
        path.addCurve(
            to: CGPoint(x: arrowRight, y: bodyTop),
            control1: CGPoint(x: clampedArrowX + halfArrow * 0.30, y: box.minY),
            control2: CGPoint(x: arrowRight - halfArrow * 0.42, y: bodyTop)
        )
        path.addLine(to: CGPoint(x: box.maxX - radius, y: bodyTop))
        path.addArc(
            center: CGPoint(x: box.maxX - radius, y: bodyTop + radius),
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - radius))
        path.addArc(
            center: CGPoint(x: box.maxX - radius, y: box.maxY - radius),
            radius: radius,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: box.minX + radius, y: box.maxY))
        path.addArc(
            center: CGPoint(x: box.minX + radius, y: box.maxY - radius),
            radius: radius,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: box.minX, y: bodyTop + radius))
        path.addArc(
            center: CGPoint(x: box.minX + radius, y: bodyTop + radius),
            radius: radius,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// 贴着菜单栏图标下拉的紧凑面板。单行顶栏集成工具切换与设置入口，高度随当前页真实内容贴合。
@MainActor
private struct MenuBarPopoverView: View {
    @Bindable var model: MenuBarPopoverModel
    var onOpenSettings: () -> Void
    var onHeightChange: (CGFloat) -> Void
    var onSelectTab: (String) -> Void

    var kernel = Kernel.shared
    var settings = SettingsStore.shared

    private var toolTabs: [PopoverToolTab] {
        PopoverLayout.toolTabs(kernel: kernel, settings: settings)
    }

    private var activeOwnerID: String? {
        PopoverLayout.resolvedOwnerID(preferred: model.selectedOwnerID, kernel: kernel, settings: settings)
    }

    var body: some View {
        let bubble = PopoverBubbleShape(
            cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS,
            arrowWidth: FluidTheme.Dimension.POPOVER_ARROW_WIDTH,
            arrowHeight: FluidTheme.Dimension.POPOVER_ARROW_HEIGHT,
            arrowCenterX: model.arrowCenterX
        )
        VStack(spacing: 0) {
            topBar
                .onMeasureHeight { measured in
                    if measured > 0, abs(model.topBarHeight - measured) > 0.5 {
                        model.topBarHeight = measured
                    }
                }
            divider
            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
        }
        .padding(.top, FluidTheme.Dimension.POPOVER_ARROW_HEIGHT)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                bubble.fill(FluidTheme.Canvas.page)
                PaperGrainOverlay()
            }
        }
        .clipShape(bubble)
        .overlay {
            bubble.stroke(FluidTheme.Surface.inputBorder, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                .allowsHitTesting(false)
        }
        .onAppear {
            if model.selectedOwnerID == nil {
                model.selectedOwnerID = toolTabs.first?.id
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if toolTabs.count > 1 {
                toolTabStrip
            } else if let sole = toolTabs.first {
                HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                    Image(systemName: sole.systemImage)
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(FluidTheme.Ink.secondary)
                    Text(sole.title)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            } else {
                Text("CanopyDeck")
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            if toolTabs.count <= 1,
               settings.settings.menuBarDisplayStyle != .iconOnly,
               let status = kernel.leadingStatus(),
               !status.indicator.isEmpty {
                HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                    Image(systemName: status.systemImage)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(status.level.usesAccent ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.Ink.secondary)
                    Text(status.indicator.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.secondary)
                        .lineLimit(1)
                }
            }
            PopoverHeaderIconButton(
                systemImage: "slider.horizontal.3",
                help: String(localized: "设置…", bundle: .module),
                action: onOpenSettings
            )
        }
        .padding(.horizontal, FluidTheme.Chrome.FACE_CARD_PADDING)
        .padding(.vertical, FluidTheme.Panel.SECTION_SPACING)
    }

    private var toolTabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
                ForEach(toolTabs) { tab in
                    let selected = activeOwnerID == tab.id
                    PopoverToolTabButton(tab: tab, selected: selected) {
                        onSelectTab(tab.id)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var contentArea: some View {
        if let ownerID = activeOwnerID {
            ToolPageView(kernel: kernel, ownerID: ownerID, showsTitle: false)
                .id(ownerID)
                // 在单页子树内绑定偏好回调并捕获 ownerID，避免切页过渡期旧页高度写进新页缓存。
                .onPreferenceChange(PopoverContentHeightKey.self) { raw in
                    guard raw > 0 else { return }
                    let clamped = PopoverLayout.clampedContentHeight(raw)
                    let previous = model.measuredContentHeights[ownerID] ?? 0
                    if abs(previous - clamped) > 0.5 {
                        model.measuredContentHeights[ownerID] = clamped
                    }
                    if ownerID == activeOwnerID {
                        onHeightChange(PopoverLayout.totalHeight(contentHeight: clamped, model: model))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            Text(String(localized: "没有已启用的工具", bundle: .module))
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(FluidTheme.Surface.hairline)
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }
}

/// 顶栏高频图标按钮（悬停态独立隔离，避免划过时重绘整栏）。
private struct PopoverHeaderIconButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                .foregroundStyle(hovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                .frame(
                    width: FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE,
                    height: FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE
                )
                .background {
                    if hovering {
                        Capsule()
                            .fill(FluidTheme.Surface.actionHover)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct PopoverToolTabButton: View {
    let tab: PopoverToolTab
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                Text(tab.title)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(selected || hovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background {
                if selected {
                    Capsule().fill(FluidTheme.Surface.sageTint)
                } else if hovering {
                    Capsule().fill(FluidTheme.Surface.action)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PopoverToolTab: Identifiable {
    let id: String
    let title: String
    let systemImage: String
}
