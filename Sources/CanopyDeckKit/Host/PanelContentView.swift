import AppKit
import SwiftUI
import WebKit

/// 插件面板的内容。列表、图片或网页。哪个外壳打开，就画在哪个外壳自己的窗口里。
public struct PanelContentView: View {
    var kernel: Kernel
    let panelID: String
    /// 为真时网页撑满容器。非全高内嵌时用固定高度，避免把父容器无限撑开。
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
            Text("没有这块面板", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
        }
    }

    @ViewBuilder
    private func panelBody(_ panel: PanelContribution) -> some View {
        if let pageURL = panel.pageURL, let url = URL(string: pageURL) {
            PanelWebView(url: url)
                .frame(maxWidth: .infinity, maxHeight: fillsContainer ? .infinity : nil)
                .frame(height: fillsContainer ? nil : FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT / 2)
                .contentShape(Rectangle())
                // 占住这次点击，避免穿透至父容器的收起手势。光标与持键由外壳在送出点击时交给网页。
                .onTapGesture { }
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
    @State private var searchFocusGeneration = 0
    @State private var headerHeight: CGFloat = 0
    @State private var categoryHeight: CGFloat = 0
    @State private var rowsHeight: CGFloat = 0

    var body: some View {
        let _ = kernel.resultGeneration
        let items = kernel.items(for: panel.id)
        let categories = visibleCategories(in: items)
        let shown = filtered(items)
        let showsSearch = panel.searchable && !items.isEmpty
        let toolbar = toolbarCommand
        let showsToolbar = toolbar != nil && (panel.showToolbarWhenEmpty || !items.isEmpty)
        let showsHeader = showsSearch || showsToolbar
        let showsCategories = categories.count > 1
        let showsEmpty = items.isEmpty || shown.isEmpty
        let bodyHeight: CGFloat = showsEmpty
            ? FluidTheme.Dimension.POPOVER_EMPTY_HINT_HEIGHT
            : rowsHeight
        let allMeasured = (!showsHeader || headerHeight > 0)
            && (!showsCategories || categoryHeight > 0)
            && (showsEmpty || rowsHeight > 0)
        let spacingCount = (showsHeader ? 1 : 0) + (showsCategories ? 1 : 0)
        let measuredTotal: CGFloat = allMeasured ? (
            (showsHeader ? headerHeight : 0)
            + (showsCategories ? categoryHeight : 0)
            + CGFloat(spacingCount) * FluidTheme.Panel.SECTION_SPACING
            + bodyHeight
            + FluidTheme.Chrome.FACE_CARD_PADDING * 2
        ) : 0
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            if showsHeader {
                HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    if showsSearch {
                        searchField
                    } else if showsToolbar {
                        Spacer(minLength: 0)
                    }
                    if let toolbar, showsToolbar {
                        toolbarButton(toolbar)
                    }
                }
                .onMeasureHeight { headerHeight = $0 }
            }
            if showsCategories {
                categoryChips(categories)
                    .onMeasureHeight { categoryHeight = $0 }
            }
            if items.isEmpty {
                hint(panel.emptyHint ?? String(localized: "没有条目", bundle: .module))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if shown.isEmpty {
                hint(String(localized: "没有匹配的条目", bundle: .module))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                        ForEach(shown) { item in
                            itemRow(item)
                        }
                    }
                    .onMeasureHeight { rowsHeight = $0 }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preference(key: PopoverContentHeightKey.self, value: measuredTotal)
        .onChange(of: categories) { _, names in
            if let category, !names.contains(category) {
                self.category = nil
            }
        }
    }

    private var searchField: some View {
        PanelSearchField(
            text: $query,
            focusGeneration: searchFocusGeneration
        )
        .frame(maxWidth: .infinity, minHeight: FluidTheme.Panel.ROW_LABEL_FONT_SIZE + FluidTheme.Panel.INPUT_VERTICAL_PADDING * 2)
        .background(FluidTheme.Canvas.page)
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            searchFocusGeneration += 1
        }
    }

    private var toolbarCommand: CommandContribution? {
        guard let id = panel.toolbarCommandID else { return nil }
        return kernel.commands.first { $0.id == id }
    }

    private func toolbarButton(_ command: CommandContribution) -> some View {
        PanelToolbarButton(kernel: kernel, command: command)
    }

    private func categoryChips(_ names: [String]) -> some View {
        HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
            categoryWord(String(localized: "全部", bundle: .module), selected: category == nil) {
                category = nil
            }
            ForEach(names, id: \.self) { name in
                categoryWord(name, selected: category == name) {
                    category = name
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func categoryWord(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        PanelCategoryChip(title: title, selected: selected, action: action)
    }

    private func itemRow(_ item: ResultItem) -> some View {
        PanelItemRow(kernel: kernel, panel: panel, item: item)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.secondary)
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

/// 一行条目。主按钮和打开、固定、删除共用这一行的句子，句子来自这一次调用的返回值。
private struct PanelItemRow: View {
    var kernel: Kernel
    let panel: PanelContribution
    let item: ResultItem
    @State private var note: String?
    @State private var noteIsFailure = false
    @State private var noteToken = 0
    @State private var spinningID: String?
    @State private var hovering = false
    @State private var deleteArmed = false
    @State private var deleteArmToken = 0

    private var needsDeleteConfirmation: Bool {
        panel.confirmsDelete
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                if let commandID = panel.itemCommandID {
                    Button {
                        run(commandID)
                    } label: {
                        ResultItemRow(item: item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressButtonStyle())
                    .help(commandTitle(commandID) ?? String(localized: "使用这条", bundle: .module))
                } else {
                    ResultItemRow(item: item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let commandID = panel.openCommandID, item.opens {
                    actionButton(
                        commandID: commandID,
                        systemImage: commandImage(commandID),
                        help: commandTitle(commandID) ?? String(localized: "打开", bundle: .module),
                        accent: false
                    )
                }
                if let commandID = panel.pinCommandID {
                    actionButton(
                        commandID: commandID,
                        systemImage: item.pinned ? "pin.fill" : "pin",
                        help: item.pinned ? String(localized: "取消固定", bundle: .module) : String(localized: "固定", bundle: .module),
                        accent: item.pinned
                    )
                }
                if let commandID = panel.deleteCommandID, item.deletable {
                    if needsDeleteConfirmation {
                        Button {
                            handleConfirmedDelete(commandID)
                        } label: {
                            ActiveSymbol(
                                systemName: deleteArmed ? "exclamationmark.circle.fill" : (panel.deleteIcon ?? "trash"),
                                active: spinningID == commandID
                            )
                            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                            .foregroundStyle(deleteArmed ? FluidTheme.Ink.error : (hovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary))
                            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING - 2)
                            .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressButtonStyle())
                        .disabled(spinningID != nil)
                        .help(deleteArmed ? String(localized: "再点一次确认停止", bundle: .module) : (panel.deleteHelp ?? String(localized: "删除", bundle: .module)))
                        .accessibilityLabel(deleteArmed ? String(localized: "再点一次确认停止", bundle: .module) : (panel.deleteHelp ?? String(localized: "删除", bundle: .module)))
                    } else {
                        actionButton(
                            commandID: commandID,
                            systemImage: panel.deleteIcon ?? "trash",
                            help: panel.deleteHelp ?? String(localized: "删除", bundle: .module),
                            accent: false
                        )
                    }
                }
            }
            if let note, !note.isEmpty {
                Text(note)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(noteIsFailure ? FluidTheme.Ink.error : FluidTheme.Ink.caption)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background {
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(item.pinned ? (hovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action) : (hovering ? FluidTheme.Surface.card : Color.clear))
        }
        .onHover { hovering = $0 }
    }

    private func actionButton(commandID: String, systemImage: String, help: String, accent: Bool) -> some View {
        Button {
            run(commandID)
        } label: {
            ActiveSymbol(systemName: systemImage, active: spinningID == commandID)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                .foregroundStyle(accent ? FluidTheme.Ink.success : (hovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary))
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING - 2)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .disabled(spinningID != nil)
        .help(help)
        .accessibilityLabel(help)
    }

    private func handleConfirmedDelete(_ commandID: String) {
        if deleteArmed {
            deleteArmed = false
            deleteArmToken += 1
            run(commandID)
            return
        }
        deleteArmed = true
        deleteArmToken += 1
        let token = deleteArmToken
        note = String(localized: "再点一次确认停止", bundle: .module)
        noteIsFailure = false
        noteToken += 1
        let currentNoteToken = noteToken
        Task {
            try? await Task.sleep(nanoseconds: FluidTheme.Dimension.SERVICES_DELETE_CONFIRM_TIMEOUT_NS)
            if deleteArmToken == token {
                deleteArmed = false
            }
            if noteToken == currentNoteToken && note == String(localized: "再点一次确认停止", bundle: .module) {
                note = nil
            }
        }
    }

    private func run(_ commandID: String) {
        deleteArmed = false
        deleteArmToken += 1
        spinningID = commandID
        let itemID = item.id
        Task {
            let result = await kernel.performCommand(commandID, paths: [itemID])
            if spinningID == commandID {
                spinningID = nil
            }
            CommandNoteHold.show(result, note: $note, isFailure: $noteIsFailure, token: $noteToken)
        }
    }

    private func commandTitle(_ id: String) -> String? {
        kernel.commands.first { $0.id == id }?.title
    }

    private func commandImage(_ id: String) -> String {
        kernel.commands.first { $0.id == id }?.systemImage ?? "arrow.up.right"
    }
}

/// 点工具栏之后，把这次结果留在按钮上。
private struct ItemRunButton<Label: View>: View {
    var kernel: Kernel
    var commandID: String
    var itemID: String?
    @ViewBuilder var label: (Bool) -> Label
    @State private var spinning = false
    @State private var note: String?
    @State private var noteIsFailure = false
    @State private var noteToken = 0

    var body: some View {
        Button {
            spinning = true
            let id = commandID
            let itemID = itemID
            Task {
                let result = await kernel.performCommand(id, paths: itemID.map { [$0] })
                spinning = false
                CommandNoteHold.show(result, note: $note, isFailure: $noteIsFailure, token: $noteToken)
            }
        } label: {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                label(spinning)
                if let note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(noteIsFailure ? FluidTheme.Ink.error : FluidTheme.Ink.caption)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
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
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS - 4, style: .continuous))
            }
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING - 1) {
                Text(item.title)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .regular))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
                if !item.subtitle.isEmpty, item.subtitle != item.title {
                    Text(item.subtitle)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// 搜索框。留白也算在输入框上，避免只点到字。持键由外壳在送出点击前登记。
private struct PanelSearchField: NSViewRepresentable {
    @Binding var text: String
    var focusGeneration: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> SearchFieldContainer {
        let container = SearchFieldContainer()
        container.field.delegate = context.coordinator
        return container
    }

    func updateNSView(_ container: SearchFieldContainer, context: Context) {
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
        field.maximumNumberOfLines = 1
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        applyAppearanceColors()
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

    private func applyAppearanceColors() {
        let font = field.font ?? NSFont.systemFont(ofSize: FluidTheme.Panel.ROW_LABEL_FONT_SIZE)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            field.textColor = FluidTheme.Ink.primaryNSColor
            field.placeholderAttributedString = NSAttributedString(
                string: String(localized: "搜索", bundle: .module),
                attributes: [
                    .foregroundColor: FluidTheme.Ink.captionNSColor,
                    .font: font
                ]
            )
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        field.beginEditing()
    }
}

private final class SearchTextField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        beginEditing()
        super.mouseDown(with: event)
    }

    func beginEditing() {
        window?.makeFirstResponder(self)
    }
}

private final class PanelWKWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            underPageBackgroundColor = FluidTheme.ColorPalette.backgroundNSColor
        }
    }
}

private struct PanelWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PanelWKWebView {
        let view = PanelWKWebView()
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.underPageBackgroundColor = FluidTheme.ColorPalette.backgroundNSColor
        }
        return view
    }

    func updateNSView(_ view: PanelWKWebView, context: Context) {
        guard view.url != url else { return }
        view.load(URLRequest(url: url))
    }
}

private struct PanelToolbarButton: View {
    var kernel: Kernel
    let command: CommandContribution
    @State private var isHovering = false

    var body: some View {
        ItemRunButton(kernel: kernel, commandID: command.id, itemID: nil) { spinning in
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                ActiveSymbol(systemName: command.systemImage, active: spinning)
                Text(command.title)
                    .lineLimit(1)
            }
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
            .foregroundStyle(FluidTheme.Ink.primary)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING + 2)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(Capsule().fill(isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action))
            .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .onHover { isHovering = $0 }
        .help(command.title)
    }
}

private struct PanelCategoryChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected || isHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                .lineLimit(1)
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .background {
                    if selected {
                        Capsule().fill(FluidTheme.Surface.sageTint)
                    } else if isHovering {
                        Capsule().fill(FluidTheme.Surface.action)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
