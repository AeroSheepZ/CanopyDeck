import AppKit
import CanopyDeckKit
import Observation
import SwiftUI

/// 菜单栏面板当前选中的工具，会话期间记住上次停留页。
@MainActor
@Observable
final class MenuBarPopoverModel {
    var selectedOwnerID: String?
}

/// 菜单栏外壳。左键打开贴着图标的下拉面板，失焦即收；右键保留设置和退出。
@MainActor
final class MenuBarShell: NSObject, CanopyPlugin, NSWindowDelegate, NSMenuDelegate, NSPopoverDelegate, @unchecked Sendable {
    let id = ShellID.menuBar
    let displayName = String(localized: "菜单栏", bundle: .module)
    let isViewport = true

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let popoverModel = MenuBarPopoverModel()
    private let shelfDrop = ShelfDropShell()
    private var popoverDefaultLevel: NSWindow.Level?
    private var statusIconKey = ""
    private var presentingChromeMenu = false
    private var refreshTimer: Timer?
    private var settingsWindow: NSWindow?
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
            guard let popover = self?.popover, popover.isShown else { return nil }
            return popover.contentViewController?.view.window?.frame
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
        shelfDrop.start()
        syncHUD()
    }

    func deactivate() {
        shelfDrop.stop()
        closePopover()
        closeHUD()
        MessageCenter.shared.onPresentationChange = nil
        Kernel.shared.removeResultHandler(id: id)
        Kernel.shared.hooks.chooseDirectory = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let appearanceObserver {
            NotificationCenter.default.removeObserver(appearanceObserver)
            self.appearanceObserver = nil
        }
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
        guard statusItem?.button != nil else { return }
        guard SettingsStore.shared.settings.showMenuBarMetric else {
            showMetric(systemImage: nil, indicator: "")
            return
        }
        let status = Kernel.shared.leadingStatus()
        let indicator = status?.indicator ?? ""
        showMetric(
            systemImage: indicator.isEmpty ? nil : status?.systemImage,
            indicator: indicator
        )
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
        if presentingChromeMenu { return }
        let event = NSApp.currentEvent
        let isRight = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isRight {
            closePopover()
            popUpChromeMenu()
            return
        }
        togglePopover()
    }

    private func ensurePopover() -> NSPopover {
        if let popover { return popover }
        let created = NSPopover()
        created.behavior = .transient
        created.animates = true
        created.delegate = self
        let initialHeight = PopoverLayout.height(ownerID: popoverModel.selectedOwnerID, kernel: Kernel.shared)
        let initialSize = NSSize(
            width: FluidTheme.Dimension.POPOVER_WIDTH,
            height: initialHeight
        )
        created.contentSize = initialSize
        let controller = NSHostingController(rootView: MenuBarPopoverView(
            model: popoverModel,
            onOpenSettings: { [weak self] in self?.presentSettings() },
            onQuit: { NSApp.terminate(nil) },
            onHeightChange: { [weak self] height in self?.updatePopoverHeight(height) }
        ))
        controller.preferredContentSize = initialSize
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor
        created.contentViewController = controller
        created.appearance = SettingsStore.shared.settings.appAppearance.windowAppearance
        popover = created
        return created
    }

    private func updatePopoverHeight(_ height: CGFloat) {
        guard let popover else { return }
        let target = NSSize(width: FluidTheme.Dimension.POPOVER_WIDTH, height: height)
        guard abs(popover.contentSize.height - target.height) > 0.5 else { return }
        popover.contentSize = target
        popover.contentViewController?.preferredContentSize = target
    }

    private func togglePopover() {
        if popover?.isShown == true {
            closePopover()
        } else {
            showPopover(ownerID: nil)
        }
    }

    private func statusButtonScreenFrame() -> NSRect? {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return nil }
        return buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func showPopover(ownerID: String?, focusWindow: Bool = true, forDrag: Bool = false) {
        ensureItem()
        guard let button = statusItem?.button else { return }
        if let ownerID {
            popoverModel.selectedOwnerID = ownerID
            Kernel.shared.focus(ownerID: ownerID)
        }
        let target = ensurePopover()
        let activeID = ownerID ?? popoverModel.selectedOwnerID ?? PopoverLayout.firstToolID(kernel: Kernel.shared, settings: SettingsStore.shared)
        updatePopoverHeight(PopoverLayout.height(ownerID: activeID, kernel: Kernel.shared))
        target.appearance = SettingsStore.shared.settings.appAppearance.windowAppearance
        if forDrag {
            target.behavior = .applicationDefined
        } else {
            shelfDrop.resetSession()
            target.behavior = .transient
        }
        if !target.isShown {
            target.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        if let window = target.contentViewController?.view.window {
            if popoverDefaultLevel == nil {
                popoverDefaultLevel = window.level
            }
            AppPresentation.applyAppearance(to: window)
            if focusWindow {
                window.makeKey()
            }
        }
        MessageCenter.shared.popoverVisible = true
    }

    private func updatePopoverShareLevel(_ presenting: Bool) {
        guard let window = popover?.contentViewController?.view.window else { return }
        if popoverDefaultLevel == nil {
            popoverDefaultLevel = window.level
        }
        window.level = presenting ? .floating : (popoverDefaultLevel ?? .popUpMenu)
    }

    private func presentDirectoryPickerWithoutClosingPopover() -> String? {
        let wasShown = popover?.isShown == true
        let previousBehavior = popover?.behavior ?? .transient
        if wasShown {
            // 临时切换为 applicationDefined，防止 NSOpenPanel 抢走焦点触发 .transient 自动收起。
            popover?.behavior = .applicationDefined
        }
        let chosen = ServiceDirectoryPicker.chooseDirectoryDirect()
        // 模态运行循环期间 Popover 可能已被外部关闭，仅在仍处于展开态时恢复 behavior 与焦点。
        if wasShown, popover?.isShown == true {
            popover?.behavior = previousBehavior
            popover?.contentViewController?.view.window?.makeKey()
        }
        return chosen
    }

    private func closePopover() {
        shelfDrop.resetSession()
        popover?.behavior = .transient
        popover?.performClose(nil)
        MessageCenter.shared.popoverVisible = false
    }

    func popoverWillShow(_ notification: Notification) {
        MessageCenter.shared.popoverVisible = true
    }

    func popoverDidClose(_ notification: Notification) {
        shelfDrop.resetSession()
        popover?.behavior = .transient
        if let window = popover?.contentViewController?.view.window, let popoverDefaultLevel {
            window.level = popoverDefaultLevel
        }
        MessageCenter.shared.popoverVisible = false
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
        let appearance = SettingsStore.shared.settings.appAppearance.windowAppearance
        popover?.appearance = appearance
        AppPresentation.applyAppearance(to: popover?.contentViewController?.view.window)
        AppPresentation.applyAppearance(to: settingsWindow)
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
        closePopover()
        if languageDraft != nil, let window = settingsWindow {
            AppActivation.setSettingsWindowVisible(true)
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
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        languageDraft?.discardIfNeeded()
        languageDraft = nil
        AppActivation.setSettingsWindowVisible(false)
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

    static func firstToolID(kernel: Kernel, settings: SettingsStore) -> String? {
        toolTabs(kernel: kernel, settings: settings).first?.id
    }

    static func height(ownerID: String?, kernel: Kernel) -> CGFloat {
        guard let ownerID else { return FluidTheme.Dimension.POPOVER_MIN_HEIGHT }
        let panels = kernel.panels.filter { $0.ownerID == ownerID }
        if panels.contains(where: \.shelf) {
            let count = ShelfHost.itemCount
            guard count > 0 else { return FluidTheme.Dimension.POPOVER_SHELF_EMPTY_HEIGHT }
            let cols = max(1, FluidTheme.Dimension.POPOVER_SHELF_COLUMNS)
            let rows = (count + cols - 1) / cols
            let raw = FluidTheme.Dimension.POPOVER_SHELF_BASE_HEIGHT
                + CGFloat(rows) * FluidTheme.Dimension.POPOVER_SHELF_ROW_HEIGHT
            return min(FluidTheme.Dimension.POPOVER_SHELF_MAX_HEIGHT, max(FluidTheme.Dimension.POPOVER_SHELF_EMPTY_HEIGHT, raw))
        }
        if panels.contains(where: \.services) {
            let dirs = SettingsStore.shared.settings.serviceScanDirectories
            let snapshot = kernel.servicesSnapshot
            let uiState = ServicesPanelUIState.shared
            // 仍有运行中服务时不得收窄为空态，保留查看与停止入口。
            guard !dirs.isEmpty || !snapshot.services.isEmpty else {
                return FluidTheme.Dimension.POPOVER_SERVICES_EMPTY_HEIGHT
            }
            if uiState.isSearching {
                return min(FluidTheme.Dimension.POPOVER_SERVICES_MAX_HEIGHT, FluidTheme.Dimension.POPOVER_SERVICES_SEARCH_HEIGHT)
            }
            let running = snapshot.services
            let runningPaths = Set(running.map(\.projectPath))
            let recentCount = min(
                FluidTheme.Dimension.SERVICES_RECENT_PROJECT_LIMIT,
                snapshot.projects.filter { !runningPaths.contains($0.path) }.count
            )
            let runningHeader = running.isEmpty ? 0 : FluidTheme.Dimension.POPOVER_SERVICES_HEADER_HEIGHT
            let recentHeader = recentCount == 0 ? 0 : FluidTheme.Dimension.POPOVER_SERVICES_HEADER_HEIGHT
            let logExtra = uiState.expandedLogKey == nil ? 0 : FluidTheme.Dimension.POPOVER_SERVICES_LOG_EXTRA_HEIGHT
            let errorExtra = uiState.hasErrorBanner ? FluidTheme.Dimension.POPOVER_SERVICES_ERROR_EXTRA_HEIGHT : 0
            let bodyHeight = runningHeader
                + CGFloat(running.count) * FluidTheme.Dimension.POPOVER_SERVICES_RUNNING_ROW_HEIGHT
                + recentHeader
                + CGFloat(recentCount) * FluidTheme.Dimension.POPOVER_SERVICES_PROJECT_ROW_HEIGHT
                + logExtra
                + errorExtra
            let raw = FluidTheme.Dimension.POPOVER_SERVICES_BASE_HEIGHT + max(FluidTheme.Dimension.POPOVER_SERVICES_MIN_BODY_HEIGHT, bodyHeight)
            return min(FluidTheme.Dimension.POPOVER_SERVICES_MAX_HEIGHT, max(FluidTheme.Dimension.POPOVER_SERVICES_EMPTY_HEIGHT, raw))
        }
        if let listPanel = panels.first {
            let items = kernel.items(for: listPanel.id)
            guard !items.isEmpty else { return FluidTheme.Dimension.POPOVER_MIN_HEIGHT }
            let distinctCategories = Set(items.map { $0.category.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
            let categoryHeight = distinctCategories.count > 1 ? FluidTheme.Dimension.POPOVER_CLIPBOARD_CATEGORIES_HEIGHT : 0
            let raw = FluidTheme.Dimension.POPOVER_CLIPBOARD_BASE_HEIGHT
                + categoryHeight
                + CGFloat(items.count) * FluidTheme.Dimension.POPOVER_CLIPBOARD_ROW_HEIGHT
            return min(FluidTheme.Dimension.POPOVER_HEIGHT, max(FluidTheme.Dimension.POPOVER_CLIPBOARD_MIN_WITH_ITEMS, raw))
        }
        let commandCount = kernel.commands.filter { $0.ownerID == ownerID && $0.listed && !$0.showsPage }.count
        let raw = FluidTheme.Dimension.POPOVER_COMMANDS_BASE_HEIGHT
            + CGFloat(commandCount) * FluidTheme.Dimension.POPOVER_COMMANDS_ROW_HEIGHT
        return min(FluidTheme.Dimension.POPOVER_COMMANDS_MAX_HEIGHT, max(FluidTheme.Dimension.POPOVER_MIN_HEIGHT, raw))
    }
}

/// 贴着菜单栏图标下拉的紧凑面板。单行顶栏集成工具切换与设置/退出，高度随当前页内容贴合。
@MainActor
private struct MenuBarPopoverView: View {
    @Bindable var model: MenuBarPopoverModel
    var onOpenSettings: () -> Void
    var onQuit: () -> Void
    var onHeightChange: (CGFloat) -> Void

    var kernel = Kernel.shared
    var settings = SettingsStore.shared

    private var toolTabs: [PopoverToolTab] {
        PopoverLayout.toolTabs(kernel: kernel, settings: settings)
    }

    private var activeOwnerID: String? {
        let tabs = toolTabs
        if let selected = model.selectedOwnerID, tabs.contains(where: { $0.id == selected }) {
            return selected
        }
        return tabs.first?.id
    }

    var body: some View {
        let _ = kernel.resultGeneration
        let _ = kernel.servicesSnapshot
        let _ = ServicesPanelUIState.shared.expandedLogKey
        let _ = ServicesPanelUIState.shared.isSearching
        let _ = ServicesPanelUIState.shared.hasErrorBanner
        let _ = settings.settings.serviceScanDirectories
        let _ = ShelfHost.itemCount
        let targetHeight = PopoverLayout.height(ownerID: activeOwnerID, kernel: kernel)
        VStack(spacing: 0) {
            topBar
            divider
            contentArea
        }
        .frame(
            width: FluidTheme.Dimension.POPOVER_WIDTH,
            height: targetHeight
        )
        .onAppear {
            if model.selectedOwnerID == nil {
                model.selectedOwnerID = toolTabs.first?.id
            }
            onHeightChange(targetHeight)
        }
        .onChange(of: targetHeight) { _, next in
            onHeightChange(next)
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
            if settings.settings.showMenuBarMetric,
               let status = kernel.leadingStatus(),
               !status.indicator.isEmpty {
                HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                    Image(systemName: status.systemImage)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(status.level.usesAccent ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.secondary)
                    Text(status.indicator.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.secondary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
                headerIconButton(
                    systemImage: "slider.horizontal.3",
                    help: String(localized: "设置…", bundle: .module),
                    action: onOpenSettings
                )
                headerIconButton(
                    systemImage: "power",
                    help: String(localized: "退出 CanopyDeck", bundle: .module),
                    action: onQuit
                )
            }
        }
        .padding(.horizontal, FluidTheme.Chrome.FACE_CARD_PADDING)
        .padding(.vertical, FluidTheme.Panel.SECTION_SPACING)
    }

    private var toolTabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
                ForEach(toolTabs) { tab in
                    let selected = activeOwnerID == tab.id
                    Button {
                        model.selectedOwnerID = tab.id
                        kernel.focus(ownerID: tab.id)
                    } label: {
                        HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                            Text(tab.title)
                                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: selected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(selected ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                                    .fill(FluidTheme.Surface.selected)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                    }
                    .buttonStyle(PressButtonStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headerIconButton(systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        PopoverHeaderIconButton(systemImage: systemImage, help: help, action: action)
    }

    @ViewBuilder
    private var contentArea: some View {
        if let ownerID = activeOwnerID {
            ToolPageView(kernel: kernel, ownerID: ownerID, showsTitle: false)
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
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                            .fill(FluidTheme.Surface.card)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
        }
        .buttonStyle(PressButtonStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct PopoverToolTab: Identifiable {
    let id: String
    let title: String
    let systemImage: String
}
