import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// 暂存架。左侧是一条贴满高度的分享区，其余区域铺开留下的文件、链接和文本。岛和甲板画同一块。
struct ShelfPage: View {
    private var store: ShelfStore { ShelfStore.shared }
    private var share: ShelfShare { ShelfShare.shared }
    @State private var trayTargeted = false
    @State private var shareTargeted = false
    @State private var selectedID: String?
    @State private var anchor = ShelfAnchor()

    var body: some View {
        let _ = store.items
        let _ = share.providers
        let _ = share.selectedID
        HStack(alignment: .top, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            shareWell
                .frame(maxHeight: .infinity)
            tray
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { share.reloadProviders() }
    }

    /// 普通区域，不用按钮。按钮会把放下吃掉，分享不会开始。
    private var shareWell: some View {
        wellFace(
            title: share.selectedTitle,
            symbol: "square.and.arrow.up",
            targeted: shareTargeted,
            caption: "选中一项后从这里分享"
        )
        .frame(width: ShelfMetric.WELL_WIDTH, alignment: .center)
        .overlay {
            ShareWellInteraction(anchor: anchor, targeted: $shareTargeted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var tray: some View {
        wellChrome(targeted: trayTargeted) {
            if store.items.isEmpty {
                VStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: ShelfMetric.ICON_SIDE * 0.6, weight: .regular))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                    Text("把文件拖到这里")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(
                            columns: [GridItem(
                                .adaptive(minimum: ShelfMetric.ITEM_WIDTH),
                                spacing: FluidTheme.Panel.CARD_ROW_SPACING,
                                alignment: .top
                            )],
                            alignment: .leading,
                            spacing: FluidTheme.Panel.CARD_ROW_SPACING
                        ) {
                            ForEach(store.items) { item in
                                itemView(item)
                            }
                        }
                        .frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .topLeading)
                    }
                }
            }
        }
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .image], isTargeted: $trayTargeted) { providers in
            NotchShelfDrag.shared.noteDropped()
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
                .foregroundStyle(.white)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: FluidTheme.Panel.ROW_HINT_FONT_SIZE * 2, alignment: .top)
        }
        .padding(FluidTheme.Panel.CARD_ROW_SPACING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                .fill(Color.white.opacity(selected ? FluidTheme.Chrome.SWITCH_ICON_BACKGROUND_OPACITY : 0))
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
        Button("打开") { store.open(item) }
        if case .file = item.kind {
            Button("在访达中显示") { store.reveal(item) }
            Button("拷贝路径") { store.copyPath(item) }
        }
        Button("快速查看") { preview(item) }
        Button("分享") {
            let objects = store.shareObjects(for: item)
            _ = share.send(objects: objects, from: anchor.view)
        }
        Divider()
        Button("移除") { store.remove(item) }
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

    private func wellFace(title: String, symbol: String, targeted: Bool, caption: String) -> some View {
        wellChrome(targeted: targeted) {
            VStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Image(systemName: symbol)
                    .font(.system(size: ShelfMetric.ICON_SIDE * 0.55, weight: .semibold))
                    .foregroundStyle(targeted ? FluidTheme.ColorPalette.ACCENT : .white)
                Text(title)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                Text(caption)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                    .lineLimit(1)
            }
            .padding(FluidTheme.Panel.CARD_PADDING)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func wellChrome<Content: View>(targeted: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
            .overlay(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                    .stroke(
                        targeted ? FluidTheme.ColorPalette.ACCENT : Color.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY),
                        style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: ShelfMetric.DASH)
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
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
            NotchShelfDrag.shared.noteDropped()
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
