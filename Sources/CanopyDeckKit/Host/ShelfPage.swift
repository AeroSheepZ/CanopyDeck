import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// 暂存架。左侧是一条贴满高度的分享区，其余区域铺开留下的文件、链接和文本。命令面板画这一块。
struct ShelfPage: View {
    private var store: ShelfStore { ShelfStore.shared }
    private var share: ShelfShare { ShelfShare.shared }
    @State private var trayTargeted = false
    @State private var shareTargeted = false
    @State private var selectedID: String?
    @State private var anchor = ShelfAnchor()
    @State private var gridHeight: CGFloat = 0

    var body: some View {
        let _ = store.items
        let _ = share.providers
        let _ = share.selectedID
        let measuredTotal: CGFloat = store.items.isEmpty
            ? FluidTheme.Dimension.POPOVER_SHELF_EMPTY_BODY_HEIGHT + FluidTheme.Chrome.FACE_CARD_PADDING * 2
            : (gridHeight > 0
                ? max(FluidTheme.Dimension.POPOVER_SHELF_EMPTY_BODY_HEIGHT, gridHeight) + FluidTheme.Chrome.FACE_CARD_PADDING * 2
                : 0)
        HStack(alignment: .top, spacing: FluidTheme.Panel.SECTION_SPACING) {
            shareWell
                .frame(maxHeight: .infinity)
            tray
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preference(key: PopoverContentHeightKey.self, value: measuredTotal)
        .onAppear { share.reloadProviders() }
    }

    /// 普通区域，不用按钮。按钮会把放下吃掉，分享不会开始。
    private var shareWell: some View {
        wellFace(
            title: share.selectedTitle,
            symbol: "square.and.arrow.up",
            targeted: shareTargeted
        )
        .frame(width: ShelfMetric.WELL_WIDTH, alignment: .center)
        .overlay {
            ShareWellInteraction(anchor: anchor, targeted: $shareTargeted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .help(String(localized: "选中一项后从这里分享", bundle: .module))
    }

    private var tray: some View {
        wellChrome(targeted: trayTargeted, dashed: store.items.isEmpty) {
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
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .image], isTargeted: $trayTargeted) { providers in
            ShelfEvents.onDropLanded?()
            store.add(providers: providers)
            return true
        }
    }

    private func itemView(_ item: ShelfItem) -> some View {
        let selected = selectedID == item.id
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
                .fill(selected ? FluidTheme.Surface.switchWell : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.open(item) }
        .onTapGesture { selectedID = item.id }
        .contextMenu { itemMenu(item) }
        .onDrag {
            itemProvider(for: item)
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: ShelfItem) -> some View {
        Button(String(localized: "打开", bundle: .module)) { store.open(item) }
        if case .file = item.kind {
            Button(String(localized: "在访达中显示", bundle: .module)) { store.reveal(item) }
            Button(String(localized: "拷贝路径", bundle: .module)) { store.copyPath(item) }
        }
        Button(String(localized: "快速查看", bundle: .module)) { preview(item) }
        Button(String(localized: "分享", bundle: .module)) {
            let objects = store.shareObjects(for: item)
            _ = share.send(objects: objects, from: anchor.view)
        }
        Divider()
        Button(String(localized: "移除", bundle: .module)) { store.remove(item) }
    }

    private func preview(_ item: ShelfItem) {
        let urls = [store.url(for: item)].compactMap { $0 }
        guard !urls.isEmpty else { return }
        ShelfPreview.shared.show(urls)
    }

    private func itemProvider(for item: ShelfItem) -> NSItemProvider {
        switch item.kind {
        case .file:
            if let url = store.url(for: item) {
                return NSItemProvider(contentsOf: url) ?? NSItemProvider(object: item.name as NSString)
            }
            return NSItemProvider(object: item.name as NSString)
        case .link(let url):
            return NSItemProvider(object: url as NSURL)
        case .text(let string):
            return NSItemProvider(object: string as NSString)
        }
    }

    private func wellFace(title: String, symbol: String, targeted: Bool) -> some View {
        wellChrome(targeted: targeted, dashed: true) {
            VStack(spacing: FluidTheme.Panel.SECTION_SPACING) {
                Image(systemName: symbol)
                    .font(.system(size: ShelfMetric.ICON_SIDE * 0.5, weight: .medium))
                    .foregroundStyle(targeted ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.secondary)
                Text(title)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                    .foregroundStyle(targeted ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
            }
            .padding(FluidTheme.Panel.SECTION_SPACING)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func wellChrome<Content: View>(targeted: Bool, dashed: Bool, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
        return content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FluidTheme.Surface.faceCard)
            .overlay {
                if targeted {
                    shape.stroke(
                        FluidTheme.ColorPalette.ACCENT,
                        style: StrokeStyle(lineWidth: 1.5, dash: ShelfMetric.DASH)
                    )
                } else if dashed {
                    shape.stroke(
                        FluidTheme.Ink.disabled,
                        style: StrokeStyle(lineWidth: 1, dash: ShelfMetric.DASH)
                    )
                } else {
                    shape.stroke(FluidTheme.Surface.hairline, lineWidth: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
                }
            }
            .clipShape(shape)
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
    @Binding var targeted: Bool

    func makeNSView(context: Context) -> ShareWellNSView {
        let view = ShareWellNSView()
        view.targeted = $targeted
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: ShareWellNSView, context: Context) {
        nsView.targeted = $targeted
        anchor.view = nsView
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShareWellNSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? ShelfMetric.WELL_WIDTH, height: proposal.height ?? 0)
    }
}

private final class ShareWellNSView: NSView {
    var targeted: Binding<Bool>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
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
        MainActor.assumeIsolated {
            ShelfEvents.onDropLanded?()
        }
        let view = self
        // 拖放会话还没结束时弹出分享，系统会把面板丢掉。等这一轮事件结束再发。
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                _ = ShelfShare.shared.send(objects: urls, from: view)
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
            targeted?.wrappedValue = value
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

private final class ShelfPreview: NSObject, QLPreviewPanelDataSource, @unchecked Sendable {
    static let shared = ShelfPreview()
    private var urls: [URL] = []

    @MainActor
    func show(_ urls: [URL]) {
        self.urls = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem {
        urls[index] as NSURL
    }
}
