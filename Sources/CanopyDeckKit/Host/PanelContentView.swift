import AppKit
import SwiftUI
import WebKit

/// 插件面板的内容。列表、图片或网页。哪个外壳打开，就画在哪个外壳自己的窗口里。
public struct PanelContentView: View {
    var kernel: Kernel
    let panelID: String
    /// 为真时网页撑满容器。岛内嵌时用固定高度，避免把主槽无限撑开。
    var fillsContainer: Bool

    public init(kernel: Kernel = .shared, panelID: String, fillsContainer: Bool = false) {
        self.kernel = kernel
        self.panelID = panelID
        self.fillsContainer = fillsContainer
    }

    public var body: some View {
        let _ = kernel.resultGeneration
        if let panel = kernel.panels.first(where: { $0.id == panelID }) {
            panelBody(panel)
        } else {
            Text("没有这块面板")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
        }
    }

    @ViewBuilder
    private func panelBody(_ panel: PanelContribution) -> some View {
        if let pageURL = panel.pageURL, let url = URL(string: pageURL) {
            PanelWebView(url: url)
                .frame(maxWidth: .infinity, maxHeight: fillsContainer ? .infinity : nil)
                .frame(height: fillsContainer ? nil : FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT / 2)
        } else {
            PanelItemList(kernel: kernel, panel: panel)
                .id(panel.id)
        }
    }
}

/// 一块列表。搜索和分类只过滤已经交来的条目，不另向工具要一份。
private struct PanelItemList: View {
    var kernel: Kernel
    let panel: PanelContribution
    @State private var query = ""
    @State private var category: String?

    var body: some View {
        let _ = kernel.resultGeneration
        let items = kernel.items(for: panel.id)
        let categories = visibleCategories(in: items)
        let shown = filtered(items)
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            if panel.searchable, !items.isEmpty {
                searchField
            }
            if categories.count > 1 {
                categoryChips(categories)
            }
            if items.isEmpty {
                hint("没有条目")
            } else if shown.isEmpty {
                hint("没有匹配的条目")
            } else {
                if panel.itemCommandID != nil, !panel.searchable, panel.pinCommandID == nil {
                    hint("点按一条即可用")
                }
                VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                    ForEach(shown) { item in
                        itemRow(item)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onChange(of: categories) { _, names in
            if let category, !names.contains(category) {
                self.category = nil
            }
        }
    }

    private var searchField: some View {
        TextField(
            "搜索",
            text: $query,
            prompt: Text("搜索").foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
        )
        .textFieldStyle(.plain)
        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
        .foregroundStyle(.white)
        .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
    }

    private func categoryChips(_ names: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                chip("全部", selected: category == nil) {
                    category = nil
                }
                ForEach(names, id: \.self) { name in
                    chip(name, selected: category == name) {
                        category = name
                    }
                }
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, FluidTheme.Chrome.WING_STATUS_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Chrome.WING_STATUS_VERTICAL_PADDING)
                .background(Color.white.opacity(
                    selected
                        ? FluidTheme.Chrome.SWITCH_ICON_BACKGROUND_OPACITY
                        : FluidTheme.Chrome.WING_STATUS_BACKGROUND_OPACITY
                ))
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func itemRow(_ item: ResultItem) -> some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if let commandID = panel.itemCommandID {
                Button {
                    Task { await kernel.performCommand(commandID, paths: [item.id]) }
                } label: {
                    ResultItemRow(item: item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("使用这条")
            } else {
                ResultItemRow(item: item)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let commandID = panel.pinCommandID {
                rowAction(systemImage: item.pinned ? "pin.fill" : "pin", help: item.pinned ? "取消固定" : "固定", accent: item.pinned) {
                    Task { await kernel.performCommand(commandID, paths: [item.id]) }
                }
            }
            if let commandID = panel.deleteCommandID {
                rowAction(systemImage: "trash", help: "删除", accent: false) {
                    Task { await kernel.performCommand(commandID, paths: [item.id]) }
                }
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
        .background {
            if item.pinned {
                RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                    .fill(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
            }
        }
    }

    private func rowAction(systemImage: String, help: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                .foregroundStyle(accent ? FluidTheme.Panel.ACCENT_COLOR : .white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
    }

    private func filtered(_ items: [ResultItem]) -> [ResultItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if let category, item.category != category { return false }
            if needle.isEmpty { return true }
            let haystack = (item.title + "\n" + item.subtitle).lowercased()
            return haystack.contains(needle.lowercased())
        }
    }

    /// 芯片顺序先按面板声明，声明里没有的按条目里第一次出现的顺序接上。
    private func visibleCategories(in items: [ResultItem]) -> [String] {
        var seen: [String] = []
        var present = Set<String>()
        for item in items {
            let name = item.category.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                present.insert(name)
            }
        }
        for name in panel.categories where present.contains(name) && !seen.contains(name) {
            seen.append(name)
        }
        for item in items {
            let name = item.category.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !seen.contains(name) {
                seen.append(name)
            }
        }
        return seen
    }
}

public struct ResultItemRow: View {
    let item: ResultItem

    public init(item: ResultItem) {
        self.item = item
    }

    public var body: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            if let path = item.imagePath, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: FluidTheme.Panel.LIST_THUMB_SIZE, height: FluidTheme.Panel.LIST_THUMB_SIZE)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
            }
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(item.title)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !item.subtitle.isEmpty, item.subtitle != item.title {
                    Text(item.subtitle)
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        .lineLimit(2)
                }
            }
        }
    }
}

private struct PanelWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        WKWebView()
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard view.url != url else { return }
        view.load(URLRequest(url: url))
    }
}
