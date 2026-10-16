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
            caption: "点按选择文件"
        )
        .frame(width: ShelfMetric.WELL_WIDTH, alignment: .center)
        .contentShape(Rectangle())
        .background(ShelfAnchorView(anchor: anchor))
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .image], isTargeted: $shareTargeted) { providers in
            NotchShelfDrag.shared.noteDropped()
            let view = anchor.view
            ShelfDropReader.collect(providers) { objects in
                _ = ShelfShare.shared.send(objects: objects, from: view)
            }
            return true
        }
        .highPriorityGesture(TapGesture().onEnded {
            share.chooseFiles(from: anchor.view)
        })
        .contextMenu {
            ForEach(share.providers) { provider in
                Button(provider.title) {
                    share.select(provider.id)
                }
            }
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

private struct ShelfAnchorView: NSViewRepresentable {
    var anchor: ShelfAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}

/// 分享区读取拖进来的内容，不写进暂存架。读取回调不保证在主线程。
private enum ShelfDropReader {
    static func collect(_ providers: [NSItemProvider], deliver: @escaping @MainActor ([Any]) -> Void) {
        let group = DispatchGroup()
        let box = DropBox()
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                take(provider, type: .fileURL, group: group, box: box)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                take(provider, type: .url, group: group, box: box)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { item, _ in
                    if let text = item as? String, !text.isEmpty {
                        box.append(text)
                    } else if let data = item as? Data, let text = String(data: data, encoding: .utf8), !text.isEmpty {
                        box.append(text)
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated { deliver(box.objects) }
        }
    }

    private static func take(_ provider: NSItemProvider, type: UTType, group: DispatchGroup, box: DropBox) {
        group.enter()
        provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
            if let url = item as? URL {
                box.append(url)
            } else if let url = item as? NSURL {
                box.append(url as URL)
            } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                box.append(url)
            }
            group.leave()
        }
    }
}

private final class DropBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Any] = []

    var objects: [Any] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ value: Any) {
        lock.lock()
        stored.append(value)
        lock.unlock()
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
