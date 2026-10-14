import AppKit
import CanopyDeckKit
import SwiftUI

/// 菜单栏点按取消录制快捷键时用的 Esc 键码。与系统 `kVK_Escape` 相同。
private let DECK_ESCAPE_KEY_CODE: UInt16 = 53

/// 菜单栏外壳。图标旁是短指标。左键打开甲板，右键是设置和退出。
@MainActor
final class MenuBarShell: NSObject, CanopyPlugin, NSWindowDelegate, @unchecked Sendable {
    let id = ShellID.menuBar
    let displayName = "指标和甲板"

    private var statusItem: NSStatusItem?
    /// 状态项当前这张图的内容。指标数字没变就不重画。
    private var statusIconKey = ""
    private var refreshTimer: Timer?
    private var settingsWindow: NSWindow?
    private var deckPanel: NSPanel?
    private var deckMonitors: [Any] = []
    private var resultPanel: NSPanel?
    private var resultTimer: Timer?

    func activate(_ kernel: Kernel) {
        ensureItem()
        startRefresh()
        kernel.addResultHandler(id: id) { [weak self] title, message, isFailure in
            self?.presentDirectResult(title: title, message: message, isFailure: isFailure)
        }
    }

    func deactivate() {
        closeDeck()
        closeDirectResult()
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
        button.title = ""
        guard Kernel.shared.isEnabled(id) else {
            showMetric(systemImage: nil, indicator: "")
            return
        }
        let status = Kernel.shared.leadingStatus()
        let indicator = status?.indicator ?? ""
        showMetric(systemImage: indicator.isEmpty ? nil : status?.systemImage, indicator: indicator)
    }

    private func showMetric(systemImage: String?, indicator: String) {
        let key = "\(systemImage ?? "")\n\(indicator)"
        guard key != statusIconKey else { return }
        statusIconKey = key
        let image = indicator.isEmpty
            ? StatusItemIcon.statusImage
            : StatusItemIcon.metricImage(systemName: systemImage, text: indicator)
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
        if deckPanel?.isVisible == true {
            closeDeck()
        } else {
            ShellRouter.shared.userRequestedDeck()
        }
    }

    func presentDeck() {
        let width = FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH
        let height = FluidTheme.Dimension.DECK_PAGE_HEIGHT
        let host = NSHostingView(rootView: DeckPanelView())
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let panel = deckPanel ?? makeDeckPanel(content: host)
        panel.contentView = host
        panel.setContentSize(NSSize(width: width, height: height))
        deckPanel = panel
        placeDeck(panel)
        panel.orderFrontRegardless()
        panel.makeKey()
        NotchShell.shared.setHoverExpandSuspended(true)
        installDeckMonitors()
    }

    func closeDeck() {
        removeDeckMonitors()
        deckPanel?.orderOut(nil)
        NotchShell.shared.setHoverExpandSuspended(false)
    }

    /// 刘海开着时结果由刘海的轻提示画。这里只在刘海关掉时，在状态项下短暂显示。
    private func presentDirectResult(title: String, message: String, isFailure: Bool) {
        guard !Kernel.shared.isEnabled(ShellID.notch), !message.isEmpty else { return }
        let width = FluidTheme.Dimension.TOAST_EXPANDED_WIDTH
        let height = FluidTheme.Dimension.TOAST_EXPANDED_HEIGHT
        let host = NSHostingView(rootView: DirectResultView(title: title, message: message, isFailure: isFailure))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let panel = resultPanel ?? makeDeckPanel(content: host)
        panel.contentView = host
        panel.setContentSize(NSSize(width: width, height: height))
        resultPanel = panel
        placeDeck(panel)
        panel.orderFrontRegardless()
        resultTimer?.invalidate()
        let timer = Timer(timeInterval: FluidTheme.Timing.TOAST_DISPLAY_DURATION, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closeDirectResult()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        resultTimer = timer
    }

    private func closeDirectResult() {
        resultTimer?.invalidate()
        resultTimer = nil
        resultPanel?.orderOut(nil)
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
        case .resumeMenuBar:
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

    private func makeDeckPanel(content: NSView) -> NSPanel {
        let panel = NSPanel(
            contentRect: content.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.appearance = NSAppearance(named: .darkAqua)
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

    private func placeDeck(_ panel: NSPanel) {
        guard let button = statusItem?.button, let buttonWindow = button.window else {
            panel.center()
            return
        }
        let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        guard let screen = buttonWindow.screen ?? NSScreen.main else {
            panel.center()
            return
        }
        var origin = NSPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height)
        let visible = screen.visibleFrame
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        if origin.y < visible.minY {
            origin.y = rect.maxY
        }
        panel.setFrameOrigin(origin)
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
        if panel.frame.contains(location) { return }
        if let button = statusItem?.button, let buttonWindow = button.window {
            let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            if rect.contains(location) { return }
        }
        closeDeck()
    }

    func presentSettings() {
        closeDeck()
        if settingsWindow == nil {
            settingsWindow = makeSettingsWindow()
        }
        AppActivation.setSettingsWindowVisible(true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        AppActivation.setSettingsWindowVisible(false)
    }

    private func makeSettingsWindow() -> NSWindow {
        let host = NSHostingView(rootView: SettingsWindowView())
        host.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsWindowMetrics.WIDTH,
            height: SettingsWindowMetrics.HEIGHT
        )
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(
            width: SettingsWindowMetrics.MIN_WIDTH,
            height: SettingsWindowMetrics.MIN_HEIGHT
        )
        window.contentView = host
        window.setContentSize(host.frame.size)
        window.center()
        return window
    }
}

/// 贴在状态项下面的甲板。页面和岛的展开主槽是同一块，窗口本身再补圆角和黑底。
private struct DeckPanelView: View {
    var body: some View {
        DeckPageView(showsOwnerName: true)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.CornerRadius.EXTENDED_BOTTOM, style: .continuous))
    }
}

/// 刘海关掉时，直接执行的结果贴在状态项下面。
private struct DirectResultView: View {
    let title: String
    let message: String
    let isFailure: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
            Text(message)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                .foregroundStyle(isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                .lineLimit(2)
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(FluidTheme.ColorPalette.BACKGROUND)
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.CornerRadius.EXTENDED_BOTTOM, style: .continuous))
    }
}
