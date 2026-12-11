import AppKit
import CanopyDeckKit
import SwiftUI

/// 菜单栏外壳。图标旁是短指标。左键打开命令面板，不看指标开没开。右键是设置和退出；有更新时菜单里多一项。
@MainActor
final class MenuBarShell: NSObject, CanopyPlugin, NSWindowDelegate, NSMenuDelegate, @unchecked Sendable {
    let id = ShellID.menuBar
    let displayName = String(localized: "指标", bundle: .module)
    let isViewport = true

    private var statusItem: NSStatusItem?
    /// 状态项当前这张图的内容。指标数字没变就不重画。
    private var statusIconKey = ""
    /// 右键菜单由状态项自己跟踪。这段时间不再改图标，也不把这次点击当成打开命令面板。
    private var presentingChromeMenu = false
    private var refreshTimer: Timer?
    private var settingsWindow: NSWindow?
    /// 本次打开设置窗时的语言草稿；关窗未重启则丢弃。
    private var languageDraft: SettingsLanguageDraft?
    private var hudPanel: NSPanel?
    private var appearanceObserver: NSObjectProtocol?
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
        attachPaletteLink()
    }

    func deactivate() {
        if #available(macOS 27, *) {
            statusItem?.expandedInterfaceSession?.cancel()
        }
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
        attachPaletteLink()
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
        guard !presentingChromeMenu else { return }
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
        if presentingChromeMenu { return }
        let event = NSApp.currentEvent
        let isRight = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isRight {
            popUpChromeMenu()
            return
        }
        if #available(macOS 27, *) {
            return
        }
        if CommandPaletteShell.shared.isVisible {
            CommandPaletteShell.shared.close()
        } else {
            ShellRouter.shared.userRequestedPalette()
        }
    }

    /// 刘海在记结果时这里不记第二份。命令面板开着不再另画提示；都没开时在屏幕底部放一行。
    private func presentDirectResult(title: String, message: String, isFailure: Bool) {
        guard !ShellMessageRoute.notchPresents(kernel: Kernel.shared) else { return }
        ShellMessageRoute.record(kernel: Kernel.shared, title: title, message: message, isFailure: isFailure)
    }

    private func popUpChromeMenu() {
        guard let item = statusItem, let button = item.button else { return }
        let menu = makeChromeMenu()
        menu.delegate = self
        presentingChromeMenu = true
        item.menu = menu
        if #available(macOS 27, *) {
            item.expandedInterfaceSession?.cancel()
        }
        button.performClick(nil)
        item.menu = nil
        presentingChromeMenu = false
        refreshIndicator()
    }

    private func makeChromeMenu() -> NSMenu {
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
        AppPresentation.applyAppearance(to: hudPanel)
    }

    /// 刘海不在、命令面板也没开时，在光标所在屏的底部正中放一行。不挂在状态项下面。
    private func syncHUD() {
        let visible = Kernel.shared.isEnabled(id)
            && !ShellMessageRoute.notchPresents(kernel: Kernel.shared)
            && !MessageCenter.shared.hidesLoosePrompts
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
        let panel = hudPanel ?? makeHUDPanel(content: host)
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

    /// 状态项按钮的屏幕矩形。点在图标上时不把命令面板当成点到外面。
    private func statusButtonContains(_ point: NSPoint) -> Bool {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return false }
        let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        return rect.contains(point)
    }

    /// 图标还在，这两条就还在。指标开关会停掉外壳，不能把命令面板的点击协作一起撤掉。
    private func attachPaletteLink() {
        guard StatusItemPaletteLink.clickOnItemIsInside(itemPresent: statusItem != nil),
              StatusItemPaletteLink.mustEndSessionOnClose(itemPresent: statusItem != nil) else {
            return
        }
        CommandPaletteShell.shared.statusItemContains = { [weak self] point in
            self?.statusButtonContains(point) ?? false
        }
        CommandPaletteShell.shared.onDismiss = { [weak self] in
            guard let self else { return }
            if #available(macOS 27, *) {
                self.statusItem?.expandedInterfaceSession?.cancel()
            }
        }
    }

    func presentSettings() {
        CommandPaletteShell.shared.close()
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
        if presentingChromeMenu {
            session.cancel()
            return
        }
        // 指标关掉只是不画数字。左键仍打开命令面板，只要面板本身开着。
        guard Kernel.shared.isEnabled(ShellID.palette) else {
            session.cancel()
            return
        }
        ShellRouter.shared.userRequestedPalette()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        CommandPaletteShell.shared.close()
    }
}

