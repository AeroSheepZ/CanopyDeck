import AppKit
import CanopyDeckKit
import SwiftUI

private let PALETTE_ESCAPE_KEY_CODE: UInt16 = 53
private let PALETTE_RETURN_KEY_CODE: UInt16 = 36
private let PALETTE_KEYPAD_RETURN_KEY_CODE: UInt16 = 76
private let PALETTE_UP_KEY_CODE: UInt16 = 126
private let PALETTE_DOWN_KEY_CODE: UInt16 = 125

/// 搜索根上的选中行和当前叠着的工具页。窗口不在这里。
@MainActor
@Observable
final class CommandPaletteModel {
    var query = "" {
        didSet {
            if oldValue != query {
                selection = 0
            }
        }
    }
    var selection = 0
    var pageOwnerID: String?
    private(set) var hits: [CommandSearchHit] = []
    var onPerform: (@MainActor (String) -> Void)?

    func showSearch() {
        pageOwnerID = nil
        query = ""
        selection = 0
    }

    func showTool(ownerID: String) {
        pageOwnerID = ownerID
    }

    func replaceHits(_ next: [CommandSearchHit]) {
        hits = next
        if hits.isEmpty {
            selection = 0
        } else if selection >= hits.count {
            selection = hits.count - 1
        }
    }

    func moveSelection(_ delta: Int) {
        guard !hits.isEmpty else { return }
        selection = min(max(selection + delta, 0), hits.count - 1)
    }

    /// 工具页退回搜索。已经在搜索根时返回 false，调用方关闭窗口。
    func escapeToSearch() -> Bool {
        guard pageOwnerID != nil else { return false }
        showSearch()
        return true
    }

    func activateSelection() {
        guard pageOwnerID == nil else { return }
        guard hits.indices.contains(selection) else { return }
        let hit = hits[selection]
        if hit.showsPage {
            showTool(ownerID: hit.ownerID)
        } else {
            onPerform?(hit.id)
        }
    }
}

/// 命令面板。盖在光标所在屏幕上，不从刘海长出，也不挂在状态项下面。
@MainActor
final class CommandPaletteShell: NSObject, CanopyPlugin, @unchecked Sendable {
    static let shared = CommandPaletteShell()

    let id = ShellID.palette
    let displayName = String(localized: "命令面板", bundle: .module)
    let isViewport = true

    /// 点在状态项上时不当成点到面板外面，好让左键能把它关掉。
    var statusItemContains: ((NSPoint) -> Bool)?
    /// 面板自己关上时调用。菜单栏用它结束展开会话。
    var onDismiss: (@MainActor () -> Void)?

    private var panel: NSPanel?
    private var host: NSHostingView<CommandPaletteView>?
    private let model = CommandPaletteModel()
    private let closeGate = PaletteCloseGate()
    private var monitors: [Any] = []
    private var appearanceObserver: NSObjectProtocol?
    private var running = false

    private enum Placement {
        case center
        case top
    }

    private override init() {
        super.init()
    }

    func activate(_ kernel: Kernel) {
        guard !running else { return }
        running = true
        model.onPerform = { [weak self] commandID in
            Task { @MainActor in
                _ = await Kernel.shared.performCommand(commandID)
                self?.close()
            }
        }
        observeAppearance()
        ShelfApproach.shared.shelfIsVisible = { [weak self] in
            self?.isVisible ?? false
        }
        ShelfApproach.shared.presentShelf = { [weak self] in
            self?.presentShelf()
        }
        ShelfApproach.shared.closeShelf = { [weak self] in
            self?.close()
        }
        ShelfApproach.shared.sharePresentationChanged = { [weak self] presenting in
            self?.panel?.level = presenting ? ShelfApproach.sharingWindowLevel : .popUpMenu
        }
        ShelfApproach.shared.start()
    }

    func deactivate() {
        guard running else { return }
        running = false
        ShelfApproach.shared.shelfIsVisible = nil
        ShelfApproach.shared.presentShelf = nil
        ShelfApproach.shared.closeShelf = nil
        ShelfApproach.shared.sharePresentationChanged = nil
        panel?.level = .popUpMenu
        ShelfApproach.shared.stop()
        close()
        if let appearanceObserver {
            NotificationCenter.default.removeObserver(appearanceObserver)
            self.appearanceObserver = nil
        }
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func presentSearch() {
        guard running else { return }
        model.showSearch()
        show(makeKey: true, placement: .center)
    }

    func presentTool(ownerID: String) {
        guard running else { return }
        model.showTool(ownerID: ownerID)
        show(makeKey: true, placement: .center)
    }

    /// 拖到屏幕顶部正中。不抢键，否则系统会取消这次拖放。
    func presentShelf() {
        guard running else { return }
        if let ownerID = Kernel.shared.preferredDropOwnerID() {
            model.showTool(ownerID: ownerID)
        }
        show(makeKey: false, placement: .top)
    }

    func close() {
        closeGate.perform(cancelSession: { self.onDismiss?() }) {
            self.removeMonitors()
            self.panel?.orderOut(nil)
            MessageCenter.shared.paletteFrame = nil
            MessageCenter.shared.paletteVisible = false
        }
    }

    private func show(makeKey: Bool, placement: Placement) {
        let size = panelSize(placement)
        let hosting = ensureHost(size: size)
        let panel = ensurePanel(content: hosting)
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setContentSize(size)
        place(panel, size: size, placement: placement)
        self.panel = panel
        AppPresentation.applyAppearance(to: panel)
        panel.orderFrontRegardless()
        if makeKey {
            panel.makeKey()
        }
        MessageCenter.shared.paletteFrame = panel.frame
        MessageCenter.shared.paletteVisible = true
        installMonitors()
    }

    private func panelSize(_ placement: Placement) -> NSSize {
        let width = FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH
        let height = placement == .top
            ? FluidTheme.Dimension.DECK_PAGE_HEIGHT
            : FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT
        return NSSize(width: width, height: height)
    }

    private func ensureHost(size: NSSize) -> NSHostingView<CommandPaletteView> {
        if let host { return host }
        let host = NSHostingView(rootView: CommandPaletteView(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layer?.isOpaque = false
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.autoresizingMask = [.width, .height]
        host.registerForDraggedTypes([.fileURL, .URL, .string])
        self.host = host
        return host
    }

    private func ensurePanel(content: NSView) -> NSPanel {
        if let panel { return panel }
        let panel = PalettePanel(contentRect: content.frame)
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
        self.panel = panel
        return panel
    }

    private func place(_ panel: NSPanel, size: NSSize, placement: Placement) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else {
            panel.center()
            return
        }
        switch placement {
        case .top:
            panel.setFrame(ShelfApproach.shared.approachRect(on: screen), display: true)
        case .center:
            let visible = screen.visibleFrame
            panel.setFrame(
                NSRect(
                    x: visible.midX - size.width / 2,
                    y: visible.midY - size.height / 2,
                    width: size.width,
                    height: size.height
                ),
                display: true
            )
        }
    }

    private func observeAppearance() {
        guard appearanceObserver == nil else { return }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: .canopyDeckAppearanceDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                AppPresentation.applyAppearance(to: self?.panel)
            }
        }
    }

    private func installMonitors() {
        removeMonitors()
        let mouse = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.closeIfOutside()
            }
            return event
        }
        let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            var consumed = false
            MainActor.assumeIsolated {
                consumed = self?.handleKey(event) == nil
            }
            return consumed ? nil : event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closeIfOutside()
            }
        }
        monitors = [mouse, key, global].compactMap { $0 }
    }

    private func removeMonitors() {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors.removeAll()
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard panel?.isKeyWindow == true else { return event }
        switch event.keyCode {
        case PALETTE_ESCAPE_KEY_CODE:
            if model.escapeToSearch() {
                return nil
            }
            close()
            return nil
        case PALETTE_RETURN_KEY_CODE, PALETTE_KEYPAD_RETURN_KEY_CODE:
            guard model.pageOwnerID == nil else { return event }
            model.activateSelection()
            return nil
        case PALETTE_UP_KEY_CODE:
            guard model.pageOwnerID == nil else { return event }
            model.moveSelection(-1)
            return nil
        case PALETTE_DOWN_KEY_CODE:
            guard model.pageOwnerID == nil else { return event }
            model.moveSelection(1)
            return nil
        default:
            return event
        }
    }

    private func closeIfOutside() {
        guard let panel, panel.isVisible else { return }
        let location = NSEvent.mouseLocation
        if panel.frame.contains(location) { return }
        if statusItemContains?(location) == true { return }
        close()
    }
}

/// 无边框面板默认不能成为键窗。搜索框要能打字，所以这里放开。
private final class PalettePanel: NSPanel {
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

private struct CommandPaletteView: View {
    @Bindable var model: CommandPaletteModel
    private var kernel = Kernel.shared
    private var settings = SettingsStore.shared
    @FocusState private var searchFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: FluidTheme.Dimension.PALETTE_CORNER_RADIUS,
            style: .continuous
        )
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .workbenchBackdrop(.panel, in: shape)
            .background { shape.fill(FluidTheme.ColorPalette.BACKGROUND) }
            .clipShape(shape)
            .onAppear {
                refreshHits()
                searchFocused = model.pageOwnerID == nil
            }
            .onChange(of: model.query) { _, _ in
                refreshHits()
            }
            .onChange(of: commandSignature) { _, _ in
                refreshHits()
            }
            .onChange(of: model.pageOwnerID) { _, owner in
                searchFocused = owner == nil
            }
    }

    @ViewBuilder
    private var content: some View {
        if let ownerID = model.pageOwnerID {
            ToolPageView(kernel: kernel, ownerID: ownerID)
        } else {
            searchRoot
                .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
        }
    }

    private var searchRoot: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            TextField(String(localized: "搜索命令", bundle: .module), text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE, weight: .medium))
                .foregroundStyle(FluidTheme.Ink.primary)
                .focused($searchFocused)
            Rectangle()
                .fill(FluidTheme.Surface.hairline)
                .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
            if model.hits.isEmpty {
                Text(emptyTitle)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                            ForEach(Array(model.hits.enumerated()), id: \.element.id) { index, hit in
                                row(hit, index: index)
                                    .id(hit.id)
                            }
                        }
                    }
                    .onChange(of: model.selection) { _, index in
                        guard model.hits.indices.contains(index) else { return }
                        proxy.scrollTo(model.hits[index].id, anchor: .center)
                    }
                }
            }
        }
    }

    private var emptyTitle: String {
        if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "没有已登记的命令", bundle: .module)
        }
        return String(localized: "没有匹配的命令", bundle: .module)
    }

    private var commandSignature: String {
        let commands = kernel.commands.map {
            "\($0.id)\t\($0.title)\t\($0.listed)\t\($0.showsPage)\t\($0.ownerID)"
        }.joined(separator: "\n")
        let names = kernel.plugins.map {
            "\($0.id)\t\($0.displayName)\t\($0.isViewport)\t\($0.isService)\t\(kernel.isEnabled($0.id))"
        }.joined(separator: "\n")
        let statuses = kernel.statuses.map {
            "\($0.ownerID)\t\($0.systemImage)\t\(StatusRole.isIndicator($0))"
        }.joined(separator: "\n")
        let panels = kernel.panels.map {
            "\($0.id)\t\($0.ownerID)\t\($0.systemImage)"
        }.joined(separator: "\n")
        return commands + "\n" + names + "\n" + statuses + "\n" + panels + "\n" + settings.settings.pluginOrder.joined(separator: ",")
    }

    private func refreshHits() {
        let commands = kernel.commands.map { command in
            CommandSearchEntry(
                id: command.id,
                ownerID: command.ownerID,
                ownerName: kernel.plugins.first { $0.id == command.ownerID }?.displayName ?? command.ownerID,
                title: command.title,
                systemImage: command.systemImage,
                shortcut: kernel.effectiveShortcut(for: command),
                showsPage: command.showsPage,
                listed: command.listed
            )
        }
        let plugins = kernel.plugins.map { plugin in
            let indicator = kernel.statuses.first {
                $0.ownerID == plugin.id && StatusRole.isIndicator($0)
            }
            let panel = kernel.panels.first { $0.ownerID == plugin.id }
            return StatusPagePlugin(
                id: plugin.id,
                name: plugin.displayName,
                isViewport: plugin.isViewport,
                isService: plugin.isService,
                enabled: kernel.isEnabled(plugin.id),
                hasIndicator: indicator != nil,
                hasPanel: panel != nil,
                symbol: indicator?.systemImage ?? panel?.systemImage ?? ""
            )
        }
        model.replaceHits(
            CommandSearch.hits(
                entries: commands + CommandSearch.statusPageEntries(plugins: plugins, commands: commands),
                pluginOrder: settings.settings.pluginOrder,
                query: model.query
            )
        )
    }

    private func row(_ hit: CommandSearchHit, index: Int) -> some View {
        let selected = index == model.selection
        return Button {
            model.selection = index
            model.activateSelection()
        } label: {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Image(systemName: hit.systemImage)
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                    .frame(width: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    Text(hit.title)
                        .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    Text(hit.ownerName)
                        .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let shortcut = hit.shortcut, let hotKey = GlobalHotKey(shortcut: shortcut) {
                    CommandKeycaps(symbols: hotKey.keycapSymbols)
                }
            }
            .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
            .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                        .fill(FluidTheme.Surface.selected)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
    }
}
