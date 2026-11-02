import AppKit
import CanopyDeckKit
import SwiftUI

/// 菜单栏点按取消录制快捷键时用的 Esc 键码。与系统 `kVK_Escape` 相同。
private let DECK_ESCAPE_KEY_CODE: UInt16 = 53

/// 菜单栏外壳。图标旁是短指标。左键打开甲板，右键是设置和退出；有更新时菜单里多一项。
@MainActor
final class MenuBarShell: NSObject, CanopyPlugin, NSWindowDelegate, @unchecked Sendable {
    let id = ShellID.menuBar
    let displayName = String(localized: "指标和甲板", bundle: .module)
    let isViewport = true

    private var statusItem: NSStatusItem?
    /// 状态项当前这张图的内容。指标数字没变就不重画。
    private var statusIconKey = ""
    private var refreshTimer: Timer?
    private var settingsWindow: NSWindow?
    /// 本次打开设置窗时的语言草稿；关窗未重启则丢弃。
    private var languageDraft: SettingsLanguageDraft?
    private var deckPanel: NSPanel?
    private var hudPanel: NSPanel?
    private var deckMonitors: [Any] = []
    private var appearanceObserver: NSObjectProtocol?
    /// 关掉甲板时系统会话会再回调一次，避免重入。
    private var isClosingDeck = false
    /// 换包重启后，设置窗口当时开着就再打开。
    static var settingsVisible = false
    func activate(_ kernel: Kernel) {
        ensureItem()
        startRefresh()
        observeAppearancePreference()
        ShellMessageRoute.install(kernel: kernel)
        MessageCenter.shared.onPresentationChange = { [weak self] in
            self?.syncHUD()
        }
        kernel.addResultHandler(id: id) { [weak self] title, message, isFailure in
            self?.presentDirectResult(title: title, message: message, isFailure: isFailure)
        }
        ShellUpdateCenter.shared.onChange = { [weak self] in
            self?.refreshIndicator()
        }
        syncHUD()
        NotchShelfDrag.shared.deckIsVisible = { [weak self] in
            self?.isDeckVisible ?? false
        }
        NotchShelfDrag.shared.deckApproachContains = { [weak self] point in
            self?.dragApproachContains(point) ?? false
        }
        NotchShelfDrag.shared.presentDeck = { [weak self] in
            self?.presentDeckForDrag()
        }
        NotchShelfDrag.shared.closeDeck = { [weak self] in
            self?.closeDeck()
        }
        NotchShelfDrag.shared.sharePresentationChanged = { [weak self] presenting in
            self?.setDeckShareLevel(presenting)
        }
        NotchShelfDrag.shared.start()
    }

    func deactivate() {
        NotchShelfDrag.shared.deckIsVisible = nil
        NotchShelfDrag.shared.deckApproachContains = nil
        NotchShelfDrag.shared.presentDeck = nil
        NotchShelfDrag.shared.closeDeck = nil
        NotchShelfDrag.shared.sharePresentationChanged = nil
        setDeckShareLevel(false)
        NotchShelfDrag.shared.stop()
        closeDeck()
        closeHUD()
        MessageCenter.shared.onPresentationChange = nil
        ShellUpdateCenter.shared.onChange = nil
        Kernel.shared.removeResultHandler(id: id)
        ensureItem()
    }

    func ensureItem() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = item.button {
                button.image = StatusItemIcon.statusImage
                button.image?.accessibilityDescription = "CanopyDeck"
                button.target = self
                button.action = #selector(statusClicked(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            if #available(macOS 27, *) {
                item.expandedInterfaceDelegate = self
            }
            statusItem = item
        }
        refreshIndicator()
    }

    /// 菜单跟踪使用单独的 RunLoop 模式。默认模式要等这次点击结束才执行。
    private func performAfterMenuTracking(_ work: @escaping @MainActor () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated(work)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func startRefresh() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshIndicator()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func refreshIndicator() {
        guard let button = statusItem?.button else { return }
        applyUpdateTitle(button)
        guard Kernel.shared.isEnabled(id) else {
            showMetric(systemImage: nil, indicator: "", marked: ShellUpdateCenter.shared.showsButton)
            return
        }
        let status = Kernel.shared.leadingStatus()
        let indicator = status?.indicator ?? ""
        showMetric(systemImage: indicator.isEmpty ? nil : status?.systemImage, indicator: indicator, marked: ShellUpdateCenter.shared.showsButton)
    }

    private func applyUpdateTitle(_ button: NSStatusBarButton) {
        switch ShellUpdateCenter.shared.phase {
        case .downloading(let fraction):
            button.title = fraction >= 0 ? "\(Int((fraction * 100).rounded()))%" : "…"
        default:
            button.title = ""
        }
    }

    private func showMetric(systemImage: String?, indicator: String, marked: Bool) {
        let key = "\(systemImage ?? "")\n\(indicator)\n\(marked)"
        guard key != statusIconKey else { return }
        statusIconKey = key
        let base = indicator.isEmpty
            ? StatusItemIcon.statusImage
            : StatusItemIcon.metricImage(systemName: systemImage, text: indicator)
        let image = marked ? base.flatMap(StatusItemIcon.withUpdateMark) : base
        statusItem?.button?.image = image
        let spoken = indicator.replacingOccurrences(of: "\n", with: " ")
        statusItem?.button?.image?.accessibilityDescription = spoken.isEmpty ? "CanopyDeck" : spoken
    }

    @objc private func statusClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRight = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isRight || !Kernel.shared.isEnabled(id) {
            popUpChromeMenu()
            return
        }
        if #available(macOS 27, *) {
            return
        }
        if deckPanel?.isVisible == true {
            closeDeck()
        } else {
            ShellRouter.shared.userRequestedDeck()
        }
    }

    func presentDeck() {
        showDeck(makeKey: true)
    }

    /// 分享面板开着时甲板降到它下面，关掉后回到菜单层。
    private func setDeckShareLevel(_ presenting: Bool) {
        deckPanel?.level = presenting ? NotchShelfDrag.sharingWindowLevel : .popUpMenu
    }

    /// 拖放把甲板打开。不成为键窗，否则系统会取消这次拖放。
    private func presentDeckForDrag() {
        if isDeckVisible {
            deckPanel?.orderFrontRegardless()
            return
        }
        showDeck(makeKey: false)
    }

    private var isDeckVisible: Bool {
        deckPanel?.isVisible == true
    }

    private func showDeck(makeKey: Bool) {
        let width = FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH
        let height = Self.deckPanelHeight
        let host = NSHostingView(rootView: DeckPanelView())
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.wantsLayer = true
        host.layer?.isOpaque = false
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.autoresizingMask = [.width, .height]
        host.registerForDraggedTypes([.fileURL, .URL, .string])
        let root = makeDeckBubbleRoot(hosting: host, size: NSSize(width: width, height: height))
        let panel = deckPanel ?? makeDeckPanel(content: root, acceptsKey: true)
        panel.contentView = root
        panel.setContentSize(NSSize(width: width, height: height))
        deckPanel = panel
        placeDeck(panel)
        panel.orderFrontRegardless()
        if makeKey {
            panel.makeKey()
        }
        NotchShell.shared.setHoverExpandSuspended(true)
        installDeckMonitors()
        MessageCenter.shared.deckVisible = true
    }

    /// 气泡命中容器托住 SwiftUI 宿主，外形外的点击穿透。
    private func makeDeckBubbleRoot(hosting: NSView, size: NSSize) -> DeckBubbleHitContainer {
        let root = DeckBubbleHitContainer(frame: NSRect(origin: .zero, size: size))
        root.tipCenterX = DeckBubbleGeometry.shared.tipCenterX
        root.tipPointsUp = DeckBubbleGeometry.shared.tipPointsUp
        hosting.frame = root.bounds
        root.addSubview(hosting)
        return root
    }

    /// 气泡甲板总高：实况页 + 指向状态项的尖角。
    private static var deckPanelHeight: CGFloat {
        FluidTheme.Dimension.DECK_PAGE_HEIGHT + FluidTheme.Dimension.DECK_BUBBLE_TIP_HEIGHT
    }

    func closeDeck() {
        guard !isClosingDeck else { return }
        isClosingDeck = true
        defer { isClosingDeck = false }
        if #available(macOS 27, *) {
            statusItem?.expandedInterfaceSession?.cancel()
        }
        removeDeckMonitors()
        deckPanel?.orderOut(nil)
        NotchShell.shared.setHoverExpandSuspended(false)
        MessageCenter.shared.deckVisible = false
    }

    /// 刘海在记结果时这里不记第二份。甲板开着不再另画提示；都没开时在屏幕底部放一行。
    private func presentDirectResult(title: String, message: String, isFailure: Bool) {
        guard !ShellMessageRoute.notchPresents(kernel: Kernel.shared) else { return }
        ShellMessageRoute.record(kernel: Kernel.shared, title: title, message: message, isFailure: isFailure)
    }

    private func popUpChromeMenu() {
        guard let button = statusItem?.button else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let actions = ShellChromeCatalog.actions(menuBarEnabled: Kernel.shared.isEnabled(id))
        for action in actions {
            if action == .openSettings, actions.first == .resumeMenuBar {
                menu.addItem(.separator())
            }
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
        let gap = FluidTheme.Panel.ROW_LABEL_SUB_SPACING
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + gap), in: button)
    }

    private func menuKeyEquivalent(_ action: ShellChromeAction) -> String {
        switch action {
        case .openSettings:
            return ","
        case .quit:
            return "q"
        case .resumeMenuBar, .update:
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

    private func makeDeckPanel(content: NSView, acceptsKey: Bool) -> NSPanel {
        let panel: NSPanel = acceptsKey
            ? DeckPanel(contentRect: content.frame)
            : NSPanel(
                contentRect: content.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
        AppPresentation.applyAppearance(to: panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.contentView = content
        return panel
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
        AppPresentation.applyAppearance(to: settingsWindow)
        AppPresentation.applyAppearance(to: deckPanel)
        AppPresentation.applyAppearance(to: hudPanel)
    }

    /// 刘海不在、甲板也没开时，在光标所在屏的底部正中放一行。不挂在状态项下面。
    private func syncHUD() {
        let visible = Kernel.shared.isEnabled(id)
            && !ShellMessageRoute.notchPresents(kernel: Kernel.shared)
            && !MessageCenter.shared.deckVisible
            && MessageCenter.shared.hasPrompts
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
        let panel = hudPanel ?? makeDeckPanel(content: host, acceptsKey: false)
        panel.contentView = host
        panel.setContentSize(NSSize(width: width, height: height))
        hudPanel = panel
        let visibleFrame = screen.visibleFrame
        let origin = NSPoint(
            x: visibleFrame.midX - width / 2,
            y: visibleFrame.minY + margin
        )
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
    }

    private func closeHUD() {
        hudPanel?.orderOut(nil)
    }

    private func placeDeck(_ panel: NSPanel) {
        guard let placement = deckPlacement(forSize: panel.frame.size) else {
            panel.center()
            return
        }
        DeckBubbleGeometry.shared.update(
            tipCenterX: placement.tipCenterX,
            tipPointsUp: placement.tipPointsUp
        )
        if let root = panel.contentView as? DeckBubbleHitContainer {
            root.tipCenterX = placement.tipCenterX
            root.tipPointsUp = placement.tipPointsUp
        }
        panel.setFrameOrigin(placement.frame.origin)
    }

    /// 甲板即将占据的屏幕区域（含气泡尖角），外加状态项本身。状态项只负责把甲板唤出来，不接收投放。
    private func dragApproachContains(_ point: NSPoint) -> Bool {
        let size = NSSize(
            width: FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH,
            height: Self.deckPanelHeight
        )
        if let placement = deckPlacement(forSize: size),
           Self.point(point, insideBubbleFrame: placement.frame, tipCenterX: placement.tipCenterX, tipPointsUp: placement.tipPointsUp) {
            return true
        }
        guard let button = statusItem?.button, let buttonWindow = button.window else { return false }
        let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        return rect.contains(point)
    }

    /// 气泡甲板屏幕 frame、尖角相对面板 leading 的 x，以及尖角朝向（下方朝上 / 上方朝下）。
    private func deckPlacement(forSize size: NSSize) -> (frame: NSRect, tipCenterX: CGFloat, tipPointsUp: Bool)? {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return nil }
        let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = buttonWindow.screen ?? NSScreen.main else { return nil }
        let gap = FluidTheme.Dimension.DECK_BUBBLE_STATUS_GAP
        var origin = NSPoint(
            x: rect.midX - size.width / 2,
            y: rect.minY - size.height - gap
        )
        var tipPointsUp = true
        let visible = screen.visibleFrame
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        if origin.y < visible.minY {
            origin.y = rect.maxY + gap
            tipPointsUp = false
        }
        let tipCenterX = rect.midX - origin.x
        return (NSRect(origin: origin, size: size), tipCenterX, tipPointsUp)
    }

    /// 屏幕坐标是否落在气泡外形内（与 `DeckBubbleHitContainer` 同源判定）。
    private static func point(
        _ point: NSPoint,
        insideBubbleFrame frame: NSRect,
        tipCenterX: CGFloat,
        tipPointsUp: Bool
    ) -> Bool {
        guard frame.contains(point) else { return false }
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        return DeckBubbleShape.containsAppKitPoint(
            local,
            in: CGRect(origin: .zero, size: frame.size),
            tipCenterX: tipCenterX,
            tipPointsUp: tipPointsUp
        )
    }

    private func installDeckMonitors() {
        removeDeckMonitors()
        let mouse = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.closeDeckIfOutside()
            }
            return event
        }
        let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == DECK_ESCAPE_KEY_CODE else { return event }
            var consumed = false
            MainActor.assumeIsolated {
                guard self?.deckPanel?.isKeyWindow == true else { return }
                self?.closeDeck()
                consumed = true
            }
            return consumed ? nil : event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closeDeckIfOutside()
            }
        }
        deckMonitors = [mouse, key, global].compactMap { $0 }
    }

    private func removeDeckMonitors() {
        for monitor in deckMonitors {
            NSEvent.removeMonitor(monitor)
        }
        deckMonitors.removeAll()
    }

    private func closeDeckIfOutside() {
        guard let panel = deckPanel, panel.isVisible else { return }
        let location = NSEvent.mouseLocation
        let tipCenterX = (panel.contentView as? DeckBubbleHitContainer)?.tipCenterX
            ?? DeckBubbleGeometry.shared.tipCenterX
        let tipPointsUp = (panel.contentView as? DeckBubbleHitContainer)?.tipPointsUp
            ?? DeckBubbleGeometry.shared.tipPointsUp
        if Self.point(
            location,
            insideBubbleFrame: panel.frame,
            tipCenterX: tipCenterX,
            tipPointsUp: tipPointsUp
        ) {
            return
        }
        if let button = statusItem?.button, let buttonWindow = button.window {
            let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            if rect.contains(location) { return }
        }
        closeDeck()
    }

    func presentSettings() {
        closeDeck()
        // 窗未关则保持本次语言草稿；重建会把恢复默认已写入的语言当成新 baseline，关窗无法再回滚。
        if languageDraft != nil, let window = settingsWindow {
            AppActivation.setSettingsWindowVisible(true)
            Self.settingsVisible = true
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let draft = SettingsLanguageDraft(baseline: SettingsStore.shared.settings.appLanguage)
        languageDraft = draft
        if let window = settingsWindow {
            installSettingsContent(draft: draft, into: window)
        } else {
            settingsWindow = makeSettingsWindow(languageDraft: draft)
        }
        AppActivation.setSettingsWindowVisible(true)
        Self.settingsVisible = true
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        languageDraft?.discardIfNeeded()
        languageDraft = nil
        AppActivation.setSettingsWindowVisible(false)
        Self.settingsVisible = false
    }

    private func makeSettingsWindow(languageDraft: SettingsLanguageDraft) -> NSWindow {
        let host = makeSettingsHostingView(languageDraft: languageDraft)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "设置", bundle: .module)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        // 清底 + 仅 SwiftUI glass 时标题带不涂色，红绿灯会悬空。整窗用系统材质托底。
        window.isOpaque = false
        window.backgroundColor = .clear
        AppPresentation.applyAppearance(to: window)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(
            width: SettingsWindowMetrics.MIN_WIDTH,
            height: SettingsWindowMetrics.MIN_HEIGHT
        )
        window.contentView = makeSettingsRoot(hosting: host)
        window.setContentSize(host.frame.size)
        window.center()
        return window
    }

    private func installSettingsContent(draft: SettingsLanguageDraft, into window: NSWindow) {
        let host = makeSettingsHostingView(languageDraft: draft)
        window.contentView = makeSettingsRoot(hosting: host)
        AppPresentation.applyAppearance(to: window)
    }

    private func makeSettingsHostingView(languageDraft: SettingsLanguageDraft) -> NSHostingView<SettingsWindowView> {
        let host = NSHostingView(rootView: SettingsWindowView(languageDraft: languageDraft))
        host.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsWindowMetrics.WIDTH,
            height: SettingsWindowMetrics.HEIGHT
        )
        // 默认层不透明会盖住 NSVisualEffectView，标题带只剩悬空红绿灯。
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        return host
    }

    /// 标题带与内容共用一层系统材质，避免透明标题区只有交通灯。
    private func makeSettingsRoot(hosting: NSView) -> NSView {
        let effect = NSVisualEffectView(frame: hosting.frame)
        effect.material = .underWindowBackground
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        effect.autoresizingMask = [.width, .height]
        hosting.frame = effect.bounds
        hosting.autoresizingMask = [.width, .height]
        effect.addSubview(hosting)
        return effect
    }
}

@available(macOS 27, *)
extension MenuBarShell: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(
        _ statusItem: NSStatusItem,
        didBegin session: NSStatusItemExpandedInterfaceSession
    ) {
        guard Kernel.shared.isEnabled(id) else {
            session.cancel()
            return
        }
        ShellRouter.shared.userRequestedDeck()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        closeDeck()
    }
}

/// 无边框面板默认不能成为键窗。甲板打开后要能在搜索框里打字，所以这里放开。
private final class DeckPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
    }

    override var canBecomeKey: Bool { true }

    override var canBecomeMain: Bool { false }
}

/// 贴在状态项下面的气泡甲板。尖角对准图标；翻到上方时尖角朝下。
private struct DeckPanelView: View {
    private var bubble = DeckBubbleGeometry.shared

    var body: some View {
        let tipHeight = FluidTheme.Dimension.DECK_BUBBLE_TIP_HEIGHT
        let shape = DeckBubbleShape(
            tipCenterX: bubble.tipCenterX,
            tipPointsUp: bubble.tipPointsUp
        )
        Group {
            if bubble.tipPointsUp {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: tipHeight)
                        .frame(maxWidth: .infinity)
                    DeckPageView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    DeckPageView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Color.clear
                        .frame(height: tipHeight)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .workbenchBackdrop(.panel, in: shape)
        // 玻璃不写窗口 alpha。不透明底留在玻璃后面，气泡内点击才进得了这个面板。
        .background {
            shape.fill(FluidTheme.ColorPalette.BACKGROUND)
        }
        .clipShape(shape)
        .contentShape(shape)
    }
}

