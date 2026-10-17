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
private struct ClaimViewportKeyboardKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    /// 点搜索框时让当前视口成为键窗。甲板自己已经是键窗，不设这个回调。
    var claimViewportKeyboard: (@MainActor () -> Void)? {
        get { self[ClaimViewportKeyboardKey.self] }
        set { self[ClaimViewportKeyboardKey.self] = newValue }
    }
}

private struct PanelItemList: View {
    var kernel: Kernel
    let panel: PanelContribution
    @State private var query = ""
    @State private var category: String?
    @State private var searchFocusGeneration = 0
    @Environment(\.claimViewportKeyboard) private var claimViewportKeyboard

    var body: some View {
        let _ = kernel.resultGeneration
        let items = kernel.items(for: panel.id)
        let categories = visibleCategories(in: items)
        let shown = filtered(items)
        let showsSearch = panel.searchable && !items.isEmpty
        let toolbar = toolbarCommand
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            if showsSearch || toolbar != nil && !items.isEmpty {
                HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    if showsSearch {
                        searchField
                    }
                    if let toolbar, !items.isEmpty {
                        toolbarButton(toolbar)
                    }
                }
            }
            if categories.count > 1 {
                categoryChips(categories)
            }
            ScrollView(.vertical, showsIndicators: false) {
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: categories) { _, names in
            if let category, !names.contains(category) {
                self.category = nil
            }
        }
    }

    private var searchField: some View {
        PanelSearchField(
            text: $query,
            claimKeyboard: claimViewportKeyboard,
            focusGeneration: searchFocusGeneration
        )
        .frame(maxWidth: .infinity, minHeight: FluidTheme.Panel.ROW_LABEL_FONT_SIZE + FluidTheme.Panel.INPUT_VERTICAL_PADDING * 2)
        .background(Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            claimViewportKeyboard?()
            searchFocusGeneration += 1
        }
    }

    private var toolbarCommand: CommandContribution? {
        guard let id = panel.toolbarCommandID else { return nil }
        return kernel.commands.first { $0.id == id }
    }

    private func toolbarButton(_ command: CommandContribution) -> some View {
        Button {
            let id = command.id
            Task { await kernel.performCommand(id) }
        } label: {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                Image(systemName: command.systemImage)
                Text(command.title)
                    .lineLimit(1)
            }
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY))
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .help(command.title)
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
        .fixedSize(horizontal: false, vertical: true)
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
                .help(commandTitle(panel.itemCommandID) ?? "使用这条")
            } else {
                ResultItemRow(item: item)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let commandID = panel.openCommandID, item.opens {
                rowAction(
                    systemImage: commandTitleImage(commandID),
                    help: commandTitle(commandID) ?? "打开",
                    accent: false
                ) {
                    Task { await kernel.performCommand(commandID, paths: [item.id]) }
                }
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

    private func commandTitle(_ id: String?) -> String? {
        guard let id else { return nil }
        return kernel.commands.first { $0.id == id }?.title
    }

    private func commandTitleImage(_ id: String) -> String {
        kernel.commands.first { $0.id == id }?.systemImage ?? "arrow.up.right"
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

/// 搜索框。点下去先让视口持键，再进入编辑。留白也算在输入框上，避免只点到字。
private struct PanelSearchField: NSViewRepresentable {
    @Binding var text: String
    var claimKeyboard: (@MainActor () -> Void)?
    var focusGeneration: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> SearchFieldContainer {
        let container = SearchFieldContainer()
        container.field.delegate = context.coordinator
        container.field.claimKeyboard = claimKeyboard
        return container
    }

    func updateNSView(_ container: SearchFieldContainer, context: Context) {
        container.field.claimKeyboard = claimKeyboard
        if container.field.stringValue != text {
            container.field.stringValue = text
        }
        if context.coordinator.focusGeneration != focusGeneration {
            context.coordinator.focusGeneration = focusGeneration
            container.field.beginEditing()
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var focusGeneration = 0

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }
    }
}

private final class SearchFieldContainer: NSView {
    let field = SearchTextField()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let font = NSFont.systemFont(ofSize: FluidTheme.Panel.ROW_LABEL_FONT_SIZE)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.textColor = .white
        field.maximumNumberOfLines = 1
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(
            string: "搜索",
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(FluidTheme.Panel.TEXT_TERTIARY_OPACITY),
                .font: font
            ]
        )
        addSubview(field)
        let horizontal = FluidTheme.Panel.INPUT_HORIZONTAL_PADDING
        let vertical = FluidTheme.Panel.INPUT_VERTICAL_PADDING
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontal),
            field.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            field.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        field.beginEditing()
    }
}

private final class SearchTextField: NSTextField {
    var claimKeyboard: (@MainActor () -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        beginEditing()
        super.mouseDown(with: event)
    }

    func beginEditing() {
        MainActor.assumeIsolated {
            claimKeyboard?()
        }
        window?.makeFirstResponder(self)
    }
}

private struct PanelWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.underPageBackgroundColor = .black
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard view.url != url else { return }
        view.load(URLRequest(url: url))
    }
}
