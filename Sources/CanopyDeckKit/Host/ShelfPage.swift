import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// 暂存架。左侧是一条贴满高度的分享区，其余区域铺开留下的文件、链接和文本。命令面板画这一块。
struct ShelfPage: View {
    private var store: ShelfStore { ShelfStore.shared }
    private var share: ShelfShare { ShelfShare.shared }
    @Environment(\.popoverKeyboard) private var popoverKeyboard
    @State private var registrationID = UUID()
    @State private var trayTargeted = false
    @State private var shareTargeted = false
    @State private var shareHovering = false
    @State private var hoveredItemID: String?
    @State private var selectedID: String?
    @State private var anchor = ShelfAnchor()
    @State private var warningHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var gridHeight: CGFloat = 0
    @State private var clearArmed = false
    @State private var clearArmToken = 0
    @State private var clearHovering = false

    var body: some View {
        let _ = store.items
        let _ = store.loadWarning
        let _ = share.providers
        let _ = share.selectedID
        let activeWarningHeight = store.loadWarning == nil ? 0 : warningHeight
        let trayContentHeight = activeWarningHeight + headerHeight + gridHeight
        let measuredTotal: CGFloat = store.items.isEmpty
            ? FluidTheme.Dimension.POPOVER_SHELF_EMPTY_BODY_HEIGHT + activeWarningHeight + FluidTheme.Chrome.FACE_CARD_PADDING * 2
            : (gridHeight > 0 && headerHeight > 0
                ? max(FluidTheme.Dimension.POPOVER_SHELF_EMPTY_BODY_HEIGHT + activeWarningHeight, trayContentHeight) + FluidTheme.Chrome.FACE_CARD_PADDING * 2
                : 0)
        HStack(alignment: .top, spacing: FluidTheme.Panel.SECTION_SPACING) {
            shareWell
                .frame(maxHeight: .infinity)
            tray
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preference(key: PopoverContentHeightKey.self, value: measuredTotal)
        .onAppear {
            share.reloadProviders()
            registerKeyboardBridge()
        }
        .onDisappear {
            popoverKeyboard?.unregister(id: registrationID)
            hoveredItemID = nil
            trayTargeted = false
            shareHovering = false
            shareTargeted = false
            clearArmed = false
            clearArmToken += 1
            clearHovering = false
        }
        .onChange(of: store.items) { _, nextItems in
            if nextItems.isEmpty {
                selectedID = nil
                clearArmed = false
                clearArmToken += 1
                headerHeight = 0
                gridHeight = 0
            } else if let current = selectedID, !nextItems.contains(where: { $0.id == current }) {
                selectedID = nil
            }
        }
    }

    private func registerKeyboardBridge() {
        popoverKeyboard?.register(
            id: registrationID,
            hasSearchText: { false },
            hasMarkedText: { false },
            handle: { command in
                handleKeyCommand(command)
            }
        )
    }

    private func handleKeyCommand(_ command: PopoverKeyCommand) -> Bool {
        guard let popoverKeyboard, popoverKeyboard.isPanelInteractive else { return false }
        switch command {
        case .preview:
            guard let id = selectedID,
                  let item = store.items.first(where: { $0.id == id }),
                  store.url(for: item) != nil else {
                return false
            }
            preview(item)
            return true
        case .deleteSelection:
            guard let id = selectedID, let index = store.items.firstIndex(where: { $0.id == id }) else {
                return false
            }
            removeAndAdvanceSelection(store.items[index], previousIndex: index)
            return true
        default:
            return false
        }
    }

    private func removeAndAdvanceSelection(_ item: ShelfItem, previousIndex: Int) {
        store.remove(item)
        let remaining = store.items
        if remaining.isEmpty {
            selectedID = nil
        } else {
            selectedID = remaining[min(previousIndex, remaining.count - 1)].id
        }
    }

    private func handleClearButtonTap() {
        if clearArmed {
            clearArmed = false
            clearArmToken += 1
            _ = store.clearAll()
            selectedID = nil
            return
        }
        clearArmed = true
        clearArmToken += 1
        let token = clearArmToken
        Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: FluidTheme.Dimension.SERVICES_DELETE_CONFIRM_TIMEOUT_NS)
            } catch {
                return
            }
            if clearArmToken == token {
                clearArmed = false
            }
        }
    }

    /// 普通区域，不用按钮。按钮会把放下吃掉，分享不会开始。
    private var shareWell: some View {
        wellFace(
            title: share.selectedTitle,
            symbol: "square.and.arrow.up",
            targeted: shareTargeted,
            hovering: shareHovering
        )
        .accessibilityHidden(true)
        .frame(width: ShelfMetric.WELL_WIDTH, alignment: .center)
        .overlay {
            ShareWellInteraction(
                anchor: anchor,
                label: share.selectedTitle,
                hint: String(localized: "选中一项后从这里分享", bundle: .module),
                targeted: $shareTargeted,
                hovering: $shareHovering
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .help(String(localized: "选中一项后从这里分享", bundle: .module))
    }

    private var tray: some View {
        wellChrome(targeted: trayTargeted, dashed: store.items.isEmpty) {
            VStack(spacing: 0) {
                if let warning = store.loadWarning {
                    warningBanner(warning)
                }
                if store.items.isEmpty {
                    VStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING + 2) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: ShelfMetric.ICON_SIDE * 0.6, weight: .regular))
                            .foregroundStyle(FluidTheme.Ink.secondary)
                        Text("把文件拖到这里", bundle: .module)
                            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    trayHeader
                    GeometryReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVGrid(
                                columns: [GridItem(
                                    .adaptive(minimum: ShelfMetric.ITEM_WIDTH),
                                    spacing: FluidTheme.Panel.SECTION_SPACING,
                                    alignment: .top
                                )],
                                alignment: .leading,
                                spacing: FluidTheme.Panel.SECTION_SPACING
                            ) {
                                ForEach(store.items) { item in
                                    itemView(item)
                                }
                            }
                            .padding(FluidTheme.Panel.SECTION_SPACING)
                            .onMeasureHeight { gridHeight = $0 }
                            .frame(minWidth: proxy.size.width, alignment: .topLeading)
                        }
                    }
                }
            }
        }
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .image], isTargeted: $trayTargeted) { providers in
            ShelfEvents.onDropLanded?()
            store.add(providers: providers)
            return true
        }
    }

    private func warningBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.error)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                    .fill(FluidTheme.Surface.terracottaTint)
            )
            .padding(.horizontal, FluidTheme.Panel.SECTION_SPACING)
            .padding(.top, FluidTheme.Panel.SECTION_SPACING)
            .onMeasureHeight { warningHeight = $0 }
    }

    private var trayHeader: some View {
        let title = clearArmed
            ? String(localized: "再点一次确认清空", bundle: .module)
            : String(localized: "清空", bundle: .module)
        let accessibilityLabel = clearArmed
            ? String(localized: "再点一次确认清空", bundle: .module)
            : String(localized: "清空暂存架", bundle: .module)
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Spacer(minLength: 0)
            Button {
                handleClearButtonTap()
            } label: {
                HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                    Image(systemName: clearArmed ? "exclamationmark.circle.fill" : "trash")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    Text(title)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: clearArmed ? .semibold : .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(clearArmed ? FluidTheme.Ink.error : (clearHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary))
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .background {
                    Capsule().fill(
                        clearArmed
                            ? FluidTheme.Surface.terracottaTint
                            : (clearHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action)
                    )
                }
                .contentShape(Capsule())
            }
            .buttonStyle(PressButtonStyle())
            .onHover { clearHovering = $0 }
            .help(accessibilityLabel)
            .accessibilityLabel(accessibilityLabel)
        }
        .padding(.horizontal, FluidTheme.Panel.SECTION_SPACING)
        .padding(.top, FluidTheme.Panel.SECTION_SPACING)
        .onMeasureHeight { headerHeight = $0 }
    }

    private func itemView(_ item: ShelfItem) -> some View {
        let selected = selectedID == item.id
        let hovering = hoveredItemID == item.id
        return VStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            Image(nsImage: store.icon(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: ShelfMetric.ICON_SIDE, height: ShelfMetric.ICON_SIDE)
            Text(item.name)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: FluidTheme.Panel.ROW_HINT_FONT_SIZE * 2, alignment: .top)
        }
        .padding(FluidTheme.Panel.SECTION_SPACING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(selected ? FluidTheme.Surface.sageTint : (hovering ? FluidTheme.Surface.action : Color.clear))
        )
        .contentShape(Rectangle())
        .overlay {
            ShelfItemDragOverlay(
                item: item,
                onHover: { inside in
                    if inside {
                        hoveredItemID = item.id
                    } else if hoveredItemID == item.id {
                        hoveredItemID = nil
                    }
                },
                onSelect: { selectedID = item.id },
                onOpen: { store.open(item) }
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { store.open(item) }
        .contextMenu { itemMenu(item) }
    }

    @ViewBuilder
    private func itemMenu(_ item: ShelfItem) -> some View {
        Button(String(localized: "打开", bundle: .module)) { store.open(item) }
        if case .file = item.kind {
            Button(String(localized: "在访达中显示", bundle: .module)) { store.reveal(item) }
            Button(String(localized: "拷贝路径", bundle: .module)) { store.copyPath(item) }
        }
        if store.url(for: item) != nil {
            Button(String(localized: "快速查看", bundle: .module)) { preview(item) }
        }
        Button(String(localized: "分享", bundle: .module)) {
            let objects = store.shareObjects(for: item)
            _ = share.send(objects: objects, from: anchor.view)
        }
        Divider()
        Button(String(localized: "移除", bundle: .module)) {
            if let index = store.items.firstIndex(where: { $0.id == item.id }) {
                if selectedID == item.id {
                    removeAndAdvanceSelection(item, previousIndex: index)
                } else {
                    store.remove(item)
                }
            } else {
                store.remove(item)
            }
        }
    }

    private func preview(_ item: ShelfItem) {
        let urls = [store.url(for: item)].compactMap { $0 }
        guard !urls.isEmpty else { return }
        ShelfPreview.shared.show(urls)
    }

    private func wellFace(title: String, symbol: String, targeted: Bool, hovering: Bool = false) -> some View {
        wellChrome(targeted: targeted, dashed: true, hovering: hovering) {
            VStack(spacing: FluidTheme.Panel.SECTION_SPACING) {
                Image(systemName: symbol)
                    .font(.system(size: ShelfMetric.ICON_SIDE * 0.5, weight: .medium))
                    .foregroundStyle(targeted ? FluidTheme.Ink.error : (hovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary))
                Text(title)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                    .foregroundStyle(targeted || hovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
            }
            .padding(FluidTheme.Panel.SECTION_SPACING)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func wellChrome<Content: View>(targeted: Bool, dashed: Bool, hovering: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
        return content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .background {
                shape
                    .fill(hovering && !targeted ? FluidTheme.Surface.actionHover : FluidTheme.Surface.faceCard)
                    .shadow(color: FluidTheme.Surface.paperShadow, radius: 10, x: 0, y: 4)
            }
            .overlay {
                if targeted {
                    shape.strokeBorder(
                        FluidTheme.ColorPalette.ACCENT_STRONG,
                        style: StrokeStyle(lineWidth: 1.5, dash: ShelfMetric.DASH)
                    )
                } else if dashed {
                    shape.strokeBorder(
                        FluidTheme.Surface.inputBorder,
                        style: StrokeStyle(lineWidth: 1, dash: ShelfMetric.DASH)
                    )
                } else {
                    shape.strokeBorder(FluidTheme.Surface.hairline, lineWidth: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
                }
            }
    }
}

/// 透明覆盖在条目上的 AppKit 交互层，接管左键点击/双击/悬停并以固定 `.copy` 发起拖出，避免同盘 Move 移走文件。
private struct ShelfItemDragOverlay: NSViewRepresentable {
    var item: ShelfItem
    var onHover: (Bool) -> Void
    var onSelect: () -> Void
    var onOpen: () -> Void

    func makeNSView(context: Context) -> ShelfItemDragNSView {
        let view = ShelfItemDragNSView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: ShelfItemDragNSView, context: Context) {
        configure(nsView)
    }

    static func dismantleNSView(_ nsView: ShelfItemDragNSView, coordinator: ()) {
        let resetHover = nsView.onHover
        nsView.clearCallbacks()
        // 异步复位悬停态并先断开回调，既避免滚动回收残留 hoveredItemID，也避免视图拆卸期同步改写 @State。
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                resetHover?(false)
            }
        }
    }

    private func configure(_ view: ShelfItemDragNSView) {
        view.item = item
        view.onHover = onHover
        view.onSelect = onSelect
        view.onOpen = onOpen
    }
}

/// 跨隔离域安全保管拖拽会话持有的安全作用域 URL，供 `deinit` 兜底释放。
private final class ScopedURLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [ObjectIdentifier: URL] = [:]

    func insert(_ url: URL, for key: ObjectIdentifier) {
        lock.lock()
        entries[key] = url
        lock.unlock()
    }

    func remove(for key: ObjectIdentifier) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return entries.removeValue(forKey: key)
    }

    func drainAll() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        let urls = Array(entries.values)
        entries.removeAll()
        return urls
    }
}

private final class ShelfItemDragNSView: NSView, NSDraggingSource {
    private static let DRAG_SLOP: CGFloat = 4

    var item: ShelfItem?
    var onHover: ((Bool) -> Void)?
    var onSelect: (() -> Void)?
    var onOpen: (() -> Void)?

    private var hoverTrackingArea: NSTrackingArea?
    private var mouseDownPoint: NSPoint?
    private var mouseDownEvent: NSEvent?
    private var hasDragged = false
    private let scopedURLs = ScopedURLBox()

    deinit {
        for url in scopedURLs.drainAll() {
            url.stopAccessingSecurityScopedResource()
        }
    }

    func clearCallbacks() {
        onHover = nil
        onSelect = nil
        onOpen = nil
    }

    override func isAccessibilityElement() -> Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else { return nil }
        let localPoint = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(localPoint) else { return nil }
        if let event = window?.currentEvent {
            switch event.type {
            case .rightMouseDown, .rightMouseDragged, .rightMouseUp:
                return nil
            case .leftMouseDown where event.modifierFlags.contains(.control):
                return nil
            default:
                break
            }
        }
        return self
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            mouseDownPoint = nil
            mouseDownEvent = nil
            hasDragged = false
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.onHover?(false)
                }
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        mouseDownEvent = event
        hasDragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, !hasDragged else { return }
        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= Self.DRAG_SLOP else { return }
        hasDragged = true
        onSelect?()
        if let item {
            startDragSession(for: item, event: mouseDownEvent ?? event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPoint = nil
            mouseDownEvent = nil
            hasDragged = false
        }
        guard !hasDragged else { return }
        let upPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(upPoint) else { return }
        onSelect?()
        if event.clickCount == 2 {
            onOpen?()
        }
    }

    private func startDragSession(for item: ShelfItem, event: NSEvent) {
        guard window != nil else { return }
        let writer: any NSPasteboardWriting
        var scopedURL: URL?

        switch item.kind {
        case .file:
            guard let url = ShelfStore.shared.resolveCopyURL(for: item) else { return }
            if url.startAccessingSecurityScopedResource() {
                scopedURL = url
            }
            writer = url as NSURL
        case .link(let url):
            writer = url as NSURL
        case .text(let string):
            writer = string as NSString
        }

        let draggingItem = NSDraggingItem(pasteboardWriter: writer)
        let image = ShelfStore.shared.icon(for: item)
        let side = ShelfMetric.ICON_SIDE
        let iconFrame = NSRect(
            x: bounds.midX - side / 2,
            y: bounds.midY - side / 2,
            width: side,
            height: side
        )
        draggingItem.setDraggingFrame(iconFrame, contents: image)

        let session = beginDraggingSession(with: [draggingItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        if let scopedURL {
            scopedURLs.insert(scopedURL, for: ObjectIdentifier(session))
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // 文件拖出固定返回 .copy，禁止同盘 Move 移走 Temporary/ 自管文件或用户原文件。
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let key = ObjectIdentifier(session)
        if let url = scopedURLs.remove(for: key) {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

/// 分享菜单需要一个锚点视图，才能贴着暂存架弹出。
@MainActor
final class ShelfAnchor {
    weak var view: NSView?
}

/// 盖在分享区上，自己接收拖放和点按。SwiftUI 的投放和手势叠在一起时，放下到不了分享。
private struct ShareWellInteraction: NSViewRepresentable {
    var anchor: ShelfAnchor
    var label: String
    var hint: String
    @Binding var targeted: Bool
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> ShareWellNSView {
        let view = ShareWellNSView()
        view.targeted = $targeted
        view.hovering = $hovering
        view.accessibilityLabelText = label
        view.accessibilityHintText = hint
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: ShareWellNSView, context: Context) {
        nsView.targeted = $targeted
        nsView.hovering = $hovering
        nsView.accessibilityLabelText = label
        nsView.accessibilityHintText = hint
        anchor.view = nsView
    }

    static func dismantleNSView(_ nsView: ShareWellNSView, coordinator: ()) {
        nsView.hovering = nil
        nsView.targeted = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShareWellNSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? ShelfMetric.WELL_WIDTH, height: proposal.height ?? 0)
    }
}

private final class ShareWellNSView: NSView {
    var targeted: Binding<Bool>?
    var hovering: Binding<Bool>?
    var accessibilityLabelText: String = ""
    var accessibilityHintText: String = ""
    private var hoverTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            // 移出窗口时异步重置悬停/拖放态；若已 dismantleNSView 则绑定引用已置空，避免在视图更新期改写 @State。
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.resetTransientStates()
                }
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        // Popover 展开时未必激活应用，使用 .activeAlways 确保悬停可用并在移窗时清理。
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setTargeted(false)
    }

    func resetTransientStates() {
        setHovering(false)
        setTargeted(false)
    }

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }

    override func accessibilityLabel() -> String? {
        accessibilityLabelText
    }

    override func accessibilityHelp() -> String? {
        accessibilityHintText
    }

    override func accessibilityPerformPress() -> Bool {
        MainActor.assumeIsolated {
            ShelfShare.shared.chooseFiles(from: self)
        }
        return true
    }

    private func setHovering(_ value: Bool) {
        MainActor.assumeIsolated {
            guard let hovering, hovering.wrappedValue != value else { return }
            hovering.wrappedValue = value
        }
    }

    override func mouseDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            ShelfShare.shared.chooseFiles(from: self)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            let menu = NSMenu()
            for provider in ShelfShare.shared.providers {
                let item = NSMenuItem(title: provider.title, action: #selector(pickProvider(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = provider.id
                menu.addItem(item)
            }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard Self.containsFile(sender) else { return [] }
        setTargeted(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.containsFile(sender) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setTargeted(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        setTargeted(false)
        let urls = Self.fileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        let view = self
        // 拖放会话还没结束时弹出分享，系统会把面板丢掉；等分享启动后再结束拖拽会话，避免提前打开失焦窗口。
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                _ = ShelfShare.shared.send(objects: urls, from: view)
                ShelfEvents.onDropLanded?()
            }
        }
        return true
    }

    @objc private func pickProvider(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        MainActor.assumeIsolated {
            ShelfShare.shared.select(id)
        }
    }

    private func setTargeted(_ value: Bool) {
        MainActor.assumeIsolated {
            guard let targeted, targeted.wrappedValue != value else { return }
            targeted.wrappedValue = value
        }
    }

    private static func containsFile(_ sender: NSDraggingInfo) -> Bool {
        !fileURLs(from: sender).isEmpty
    }

    private static func fileURLs(from sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
    }
}

final class ShelfPreview: NSObject, QLPreviewPanelDataSource, @unchecked Sendable {
    static let shared = ShelfPreview()
    private var urls: [URL] = []
    private var closeObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?

    @MainActor
    var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isVisible == true
    }

    @MainActor
    func show(_ urls: [URL]) {
        self.urls = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        // 幂等登记 quickLook 源，即便宿主此前关闭清空也不失衡。
        ShelfEvents.onModalSourceChanged?(.quickLook, true)
        removeObservers()
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.finishPresentation()
            }
        }
        // QuickLook 按 Esc/空格常走 orderOut 而非 close；isVisible 可能晚于失焦通知置假，延后一拍复核确保及时回收。
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self, weak panel] _ in
            MainActor.assumeIsolated {
                if panel?.isVisible != true {
                    self?.finishPresentation()
                    return
                }
                DispatchQueue.main.async { [weak self, weak panel] in
                    guard panel?.isVisible != true else { return }
                    self?.finishPresentation()
                }
            }
        }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self, weak panel] in
            guard panel?.isVisible != true else { return }
            self?.finishPresentation()
        }
    }

    @MainActor
    private func removeObservers() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
    }

    @MainActor
    private func finishPresentation() {
        removeObservers()
        ShelfEvents.onModalSourceChanged?(.quickLook, false)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem {
        urls[index] as NSURL
    }
}
