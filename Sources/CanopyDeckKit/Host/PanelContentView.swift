import AppKit
import CanopyToolWire
import Observation
import SwiftUI
import WebKit

/// 菜单栏面板键盘闭环动作语义。
public enum PopoverKeyCommand: Equatable {
    case moveUp
    case moveDown
    case submit(suppressPaste: Bool)
    case open
    case togglePin
    case delete
    case deleteSelection
    case preview
    case escape
}

/// 菜单栏外壳与当前激活面板（列表 / 暂存架）之间的焦点与键盘协调桥。
@MainActor
@Observable
public final class PopoverKeyboardBridge {
    /// 外壳在非拖拽态打开面板或切换工具页时递增，通知可搜索页聚焦搜索框。
    public var searchFocusRequestGeneration: Int = 0
    /// 当前面板是否处于可交互焦点态（摇晃唤出拖拽态为假，禁止抢焦点与吞键）。
    public var isPanelInteractive: Bool = false

    @ObservationIgnored private var activeRegistrationID: UUID?
    @ObservationIgnored private var commandHandler: (@MainActor (PopoverKeyCommand) -> Bool)?
    @ObservationIgnored private var searchTextNonEmptyProvider: (@MainActor () -> Bool)?
    @ObservationIgnored private var searchFieldMarkedTextProvider: (@MainActor () -> Bool)?

    public init() {}

    public var hasRegisteredHandler: Bool {
        activeRegistrationID != nil
    }

    public var hasActiveMarkedText: Bool {
        searchFieldMarkedTextProvider?() ?? false
    }

    public var hasNonEmptySearchText: Bool {
        searchTextNonEmptyProvider?() ?? false
    }

    public func requestSearchFocus() {
        searchFocusRequestGeneration += 1
    }

    public func register(
        id: UUID,
        hasSearchText: @escaping @MainActor () -> Bool,
        hasMarkedText: @escaping @MainActor () -> Bool,
        handle: @escaping @MainActor (PopoverKeyCommand) -> Bool
    ) {
        activeRegistrationID = id
        searchTextNonEmptyProvider = hasSearchText
        searchFieldMarkedTextProvider = hasMarkedText
        commandHandler = handle
    }

    public func unregister(id: UUID) {
        guard activeRegistrationID == id else { return }
        activeRegistrationID = nil
        searchTextNonEmptyProvider = nil
        searchFieldMarkedTextProvider = nil
        commandHandler = nil
    }

    @discardableResult
    public func handle(_ command: PopoverKeyCommand) -> Bool {
        commandHandler?(command) ?? false
    }
}

private struct PopoverKeyboardEnvironmentKey: EnvironmentKey {
    static let defaultValue: PopoverKeyboardBridge? = nil
}

public extension EnvironmentValues {
    var popoverKeyboard: PopoverKeyboardBridge? {
        get { self[PopoverKeyboardEnvironmentKey.self] }
        set { self[PopoverKeyboardEnvironmentKey.self] = newValue }
    }
}

private struct PanelRowActionCommand: Equatable {
    enum Kind: Equatable {
        case primary(suppressPaste: Bool)
        case open
        case pin
        case delete
    }

    let token: Int
    let targetItemID: String
    let kind: Kind
}

@MainActor
private final class SearchFieldRef {
    weak var field: SearchTextField?

    var hasMarkedText: Bool {
        guard let editor = field?.currentEditor() as? NSTextView else { return false }
        return editor.hasMarkedText()
    }
}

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

/// 一块列表。本地面板过滤已交来的条目；声明 `remoteSearch` 的面板在搜索或选分类时走有界远程查询。
private struct PanelItemList: View {
    private static let REMOTE_QUERY_DEBOUNCE_NANOSECONDS: UInt64 = 80_000_000
    private static let REMOTE_QUERY_LIMIT = 200

    var kernel: Kernel
    let panel: PanelContribution
    @Environment(\.popoverKeyboard) private var popoverKeyboard
    @State private var query = ""
    @State private var category: String?
    @State private var searchFocusGeneration = 0
    @State private var handledFocusGeneration = 0
    @State private var selectedItemID: String?
    @State private var scrollTriggerToken = 0
    @State private var pendingRowAction: PanelRowActionCommand?
    @State private var rowActionToken = 0
    @State private var searchFieldRef = SearchFieldRef()
    @State private var registrationID = UUID()
    @State private var headerHeight: CGFloat = 0
    @State private var categoryHeight: CGFloat = 0
    @State private var rowsHeight: CGFloat = 0
    @State private var remoteResults: [ResultItem] = []
    @State private var remoteQueryError: String?
    @State private var isRemoteQueryLoading = false
    @State private var queryGeneration = 0
    @State private var queryTask: Task<Void, Never>?

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isRemoteQueryActive: Bool {
        panel.remoteSearch && (!trimmedQuery.isEmpty || category != nil)
    }

    private var hasActiveFilter: Bool {
        !trimmedQuery.isEmpty || category != nil
    }

    var body: some View {
        let panelRevision = kernel.panelRevisions[panel.id] ?? 0
        let windowItems = kernel.items(for: panel.id)
        let isRemoteActive = isRemoteQueryActive
        let shown = isRemoteActive ? remoteResults : (panel.remoteSearch ? windowItems : filtered(windowItems))
        let categories = panel.remoteSearch ? remoteVisibleCategories(in: windowItems) : visibleCategories(in: windowItems)
        let showsSearch = panel.remoteSearch ? panel.searchable : (panel.searchable && !windowItems.isEmpty)
        let toolbar = toolbarCommand
        let showsToolbar = toolbar != nil && (panel.showToolbarWhenEmpty || !windowItems.isEmpty)
        let showsHeader = showsSearch || showsToolbar
        let showsCategories = categories.count > 1 || (panel.remoteSearch && category != nil)
        let showsEmpty = isRemoteActive ? shown.isEmpty : (windowItems.isEmpty || shown.isEmpty)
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
            if isRemoteActive {
                if let remoteQueryError {
                    Text(String(localized: "查询失败：\(remoteQueryError)", bundle: .module))
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.error)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else if shown.isEmpty {
                    if isRemoteQueryLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    } else {
                        hint(String(localized: "没有匹配的条目", bundle: .module))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    }
                } else {
                    itemScrollView(shown)
                }
            } else if windowItems.isEmpty {
                hint(panel.emptyHint ?? String(localized: "没有条目", bundle: .module))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if shown.isEmpty {
                hint(String(localized: "没有匹配的条目", bundle: .module))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                itemScrollView(shown)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preference(key: PopoverContentHeightKey.self, value: measuredTotal)
        .onChange(of: categories) { _, names in
            if !panel.remoteSearch, let category, !names.contains(category) {
                self.category = nil
            }
        }
        .onChange(of: query) { _, nextQuery in
            handleFilterChange(nextQuery: nextQuery, nextCategory: category)
            scheduleRemoteQuery(resetSelectionOnResult: true)
        }
        .onChange(of: category) { _, nextCategory in
            handleFilterChange(nextQuery: query, nextCategory: nextCategory)
            scheduleRemoteQuery(resetSelectionOnResult: true)
        }
        .onChange(of: panelRevision) { _, _ in
            if isRemoteQueryActive {
                scheduleRemoteQuery(resetSelectionOnResult: false)
            } else {
                reconcileSelection(in: currentShownItems(), hasFilter: hasActiveFilter)
            }
        }
        .onChange(of: popoverKeyboard?.searchFocusRequestGeneration ?? 0) { _, _ in
            syncFocusRequestIfNeeded()
        }
        .onAppear {
            registerKeyboardBridge()
            reconcileSelection(in: currentShownItems(), hasFilter: hasActiveFilter)
            syncFocusRequestIfNeeded(forceOnAppear: true)
            if isRemoteQueryActive {
                scheduleRemoteQuery(resetSelectionOnResult: true)
            }
        }
        .onDisappear {
            popoverKeyboard?.unregister(id: registrationID)
            queryTask?.cancel()
            queryTask = nil
            queryGeneration += 1
            isRemoteQueryLoading = false
            remoteQueryError = nil
        }
    }

    private func itemScrollView(_ shown: [ResultItem]) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    ForEach(shown) { item in
                        itemRow(item)
                            .id(item.id)
                    }
                }
                .onMeasureHeight { rowsHeight = $0 }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear {
                if let targetID = selectedItemID,
                   shown.first?.id != targetID,
                   shown.contains(where: { $0.id == targetID }) {
                    scrollProxy.scrollTo(targetID, anchor: nil)
                }
            }
            .onChange(of: selectedItemID) { _, targetID in
                guard let targetID, shown.contains(where: { $0.id == targetID }) else { return }
                scrollProxy.scrollTo(targetID, anchor: nil)
            }
            .onChange(of: scrollTriggerToken) { _, _ in
                guard let targetID = selectedItemID, shown.contains(where: { $0.id == targetID }) else { return }
                scrollProxy.scrollTo(targetID, anchor: nil)
            }
        }
    }

    private func registerKeyboardBridge() {
        popoverKeyboard?.register(
            id: registrationID,
            hasSearchText: { !query.isEmpty },
            hasMarkedText: { searchFieldRef.hasMarkedText },
            handle: { command in
                handleKeyCommand(command)
            }
        )
    }

    private func syncFocusRequestIfNeeded(forceOnAppear: Bool = false) {
        guard let popoverKeyboard, popoverKeyboard.isPanelInteractive, panel.searchable else { return }
        let requestGeneration = popoverKeyboard.searchFocusRequestGeneration
        if forceOnAppear || requestGeneration != handledFocusGeneration {
            handledFocusGeneration = requestGeneration
            searchFocusGeneration += 1
        }
    }

    private func currentShownItems() -> [ResultItem] {
        let windowItems = kernel.items(for: panel.id)
        if isRemoteQueryActive {
            return remoteResults
        }
        return panel.remoteSearch ? windowItems : filtered(windowItems)
    }

    private func defaultSelectedItemID(in items: [ResultItem], hasFilter: Bool) -> String? {
        guard !items.isEmpty else { return nil }
        if hasFilter {
            return items.first?.id
        }
        // 空查询且无分类时优先落到第一条未置顶项，全为置顶则回落第一条。
        return items.first(where: { !$0.pinned })?.id ?? items.first?.id
    }

    private func reconcileSelection(in shown: [ResultItem], hasFilter: Bool) {
        if let current = selectedItemID, shown.contains(where: { $0.id == current }) {
            return
        }
        selectedItemID = defaultSelectedItemID(in: shown, hasFilter: hasFilter)
    }

    private func handleFilterChange(nextQuery: String, nextCategory: String?) {
        let nextTrimmed = nextQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextHasFilter = !nextTrimmed.isEmpty || nextCategory != nil
        if panel.remoteSearch {
            if nextHasFilter {
                // 查询条件变化时立即清空旧结果与选中态，防止防抖或 IPC 在途时误提交过期条目。
                remoteResults = []
                remoteQueryError = nil
                selectedItemID = nil
                isRemoteQueryLoading = true
            } else {
                remoteResults = []
                remoteQueryError = nil
                isRemoteQueryLoading = false
                selectedItemID = defaultSelectedItemID(in: kernel.items(for: panel.id), hasFilter: false)
            }
        } else {
            let nextShown = filtered(kernel.items(for: panel.id), query: nextQuery, category: nextCategory)
            selectedItemID = defaultSelectedItemID(in: nextShown, hasFilter: nextHasFilter)
        }
    }

    private func handleKeyCommand(_ command: PopoverKeyCommand) -> Bool {
        guard let popoverKeyboard, popoverKeyboard.isPanelInteractive else { return false }
        let shown = currentShownItems()
        switch command {
        case .escape:
            if !query.isEmpty {
                query = ""
                return true
            }
            return false
        case .moveUp:
            guard !shown.isEmpty else { return false }
            if let current = selectedItemID, let idx = shown.firstIndex(where: { $0.id == current }) {
                selectedItemID = shown[max(0, idx - 1)].id
            } else {
                selectedItemID = shown.first?.id
            }
            scrollTriggerToken += 1
            return true
        case .moveDown:
            guard !shown.isEmpty else { return false }
            if let current = selectedItemID, let idx = shown.firstIndex(where: { $0.id == current }) {
                selectedItemID = shown[min(shown.count - 1, idx + 1)].id
            } else {
                selectedItemID = shown.first?.id
            }
            scrollTriggerToken += 1
            return true
        case .submit(let suppressPaste):
            guard panel.itemCommandID != nil, let target = resolvedSelectedItem(in: shown) else { return false }
            dispatchRowAction(.primary(suppressPaste: suppressPaste), targetID: target.id)
            return true
        case .open:
            guard panel.openCommandID != nil, let target = resolvedSelectedItem(in: shown), target.opens else { return false }
            dispatchRowAction(.open, targetID: target.id)
            return true
        case .togglePin:
            guard panel.pinCommandID != nil, let target = resolvedSelectedItem(in: shown) else { return false }
            dispatchRowAction(.pin, targetID: target.id)
            return true
        case .delete:
            guard panel.deleteCommandID != nil, let target = resolvedSelectedItem(in: shown), target.deletable else { return false }
            dispatchRowAction(.delete, targetID: target.id)
            return true
        case .deleteSelection, .preview:
            return false
        }
    }

    private func resolvedSelectedItem(in shown: [ResultItem]) -> ResultItem? {
        if let current = selectedItemID, let found = shown.first(where: { $0.id == current }) {
            return found
        }
        guard let fallbackID = defaultSelectedItemID(in: shown, hasFilter: hasActiveFilter),
              let fallback = shown.first(where: { $0.id == fallbackID }) else {
            return nil
        }
        selectedItemID = fallbackID
        return fallback
    }

    private func dispatchRowAction(_ kind: PanelRowActionCommand.Kind, targetID: String) {
        rowActionToken += 1
        pendingRowAction = PanelRowActionCommand(token: rowActionToken, targetItemID: targetID, kind: kind)
    }

    private func scheduleRemoteQuery(resetSelectionOnResult: Bool) {
        guard panel.remoteSearch else { return }
        let trimmed = trimmedQuery
        let activeCategory = category
        queryTask?.cancel()
        queryGeneration += 1
        let currentGeneration = queryGeneration

        guard !trimmed.isEmpty || activeCategory != nil else {
            queryTask = nil
            remoteResults = []
            remoteQueryError = nil
            isRemoteQueryLoading = false
            return
        }

        if resetSelectionOnResult {
            remoteResults = []
            remoteQueryError = nil
            selectedItemID = nil
        }
        isRemoteQueryLoading = true
        let panelID = panel.id
        queryTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: Self.REMOTE_QUERY_DEBOUNCE_NANOSECONDS)
            } catch {
                return
            }
            guard !Task.isCancelled, queryGeneration == currentGeneration else { return }
            let result = await kernel.queryPanel(
                panelID,
                query: trimmed,
                category: activeCategory,
                limit: Self.REMOTE_QUERY_LIMIT
            )
            // 仅接受最新一代查询结果，防止乱序返回的旧响应覆盖新结果。
            guard !Task.isCancelled, queryGeneration == currentGeneration else { return }
            if let errorMessage = result.errorMessage {
                remoteResults = []
                remoteQueryError = errorMessage
                selectedItemID = nil
            } else {
                remoteQueryError = nil
                remoteResults = result.items
                if resetSelectionOnResult {
                    selectedItemID = defaultSelectedItemID(in: result.items, hasFilter: true)
                } else {
                    reconcileSelection(in: result.items, hasFilter: true)
                }
            }
            isRemoteQueryLoading = false
        }
    }

    private var searchField: some View {
        PanelSearchField(
            text: $query,
            focusGeneration: searchFocusGeneration,
            fieldRef: searchFieldRef,
            onEscape: {
                guard !query.isEmpty else { return false }
                query = ""
                return true
            }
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
        PanelItemRow(
            kernel: kernel,
            panel: panel,
            item: item,
            isSelected: selectedItemID == item.id,
            pendingAction: pendingRowAction,
            onSelect: { selectedItemID = item.id },
            onEnsureVisible: { scrollTriggerToken += 1 }
        )
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.secondary)
    }

    private func filtered(_ items: [ResultItem]) -> [ResultItem] {
        filtered(items, query: query, category: category)
    }

    private func filtered(_ items: [ResultItem], query: String, category: String?) -> [ResultItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if let category, item.category != category { return false }
            if needle.isEmpty { return true }
            let haystack = (item.title + "\n" + item.subtitle).lowercased()
            return haystack.contains(needle.lowercased())
        }
    }

    /// 远程搜索面板保留声明的全部分类与当前选中分类，避免窗口为空或无命中时芯片消失。
    private func remoteVisibleCategories(in windowItems: [ResultItem]) -> [String] {
        var seen: [String] = []
        for name in panel.categories {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !seen.contains(trimmed) {
                seen.append(trimmed)
            }
        }
        for item in windowItems {
            let trimmed = item.category.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !seen.contains(trimmed) {
                seen.append(trimmed)
            }
        }
        if let selected = category?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selected.isEmpty, !seen.contains(selected) {
            seen.append(selected)
        }
        return seen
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
    let isSelected: Bool
    let pendingAction: PanelRowActionCommand?
    let onSelect: () -> Void
    let onEnsureVisible: () -> Void
    @State private var note: String?
    @State private var noteIsFailure = false
    @State private var noteToken = 0
    @State private var spinningID: String?
    @State private var hovering = false
    @State private var deleteArmed = false
    @State private var deleteArmToken = 0

    private var rowBackgroundColor: Color {
        if isSelected {
            return FluidTheme.Surface.sageTint
        }
        if item.pinned {
            return hovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action
        }
        return hovering ? FluidTheme.Surface.card : Color.clear
    }

    private var needsDeleteConfirmation: Bool {
        panel.confirmsDelete
    }

    private var deleteHelpLabel: String {
        let raw = panel.deleteHelp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? String(localized: "删除", bundle: .module) : raw
    }

    private var deleteConfirmMessage: String {
        let raw = panel.deleteHelp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty {
            return String(localized: "再确认一次删除", bundle: .module)
        }
        return String(localized: "再确认一次：\(raw)", bundle: .module)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                if let commandID = panel.itemCommandID {
                    Button {
                        onSelect()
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
                            onSelect()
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
                        .help(deleteArmed ? deleteConfirmMessage : deleteHelpLabel)
                        .accessibilityLabel(deleteArmed ? deleteConfirmMessage : deleteHelpLabel)
                    } else {
                        actionButton(
                            commandID: commandID,
                            systemImage: panel.deleteIcon ?? "trash",
                            help: deleteHelpLabel,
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
                .fill(rowBackgroundColor)
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                    .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering = $0 }
        .onChange(of: pendingAction) { _, action in
            handlePendingAction(action)
        }
    }

    private func handlePendingAction(_ action: PanelRowActionCommand?) {
        guard let action, action.targetItemID == item.id else { return }
        guard spinningID == nil else { return }
        switch action.kind {
        case .primary(let suppressPaste):
            if let commandID = panel.itemCommandID {
                run(commandID, suppressPaste: suppressPaste)
            }
        case .open:
            if let commandID = panel.openCommandID, item.opens {
                run(commandID)
            }
        case .pin:
            if let commandID = panel.pinCommandID {
                run(commandID)
            }
        case .delete:
            if let commandID = panel.deleteCommandID, item.deletable {
                if needsDeleteConfirmation {
                    handleConfirmedDelete(commandID)
                } else {
                    run(commandID)
                }
            }
        }
    }

    private func actionButton(commandID: String, systemImage: String, help: String, accent: Bool) -> some View {
        Button {
            onSelect()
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
        let confirmMessage = deleteConfirmMessage
        note = confirmMessage
        noteIsFailure = false
        noteToken += 1
        let currentNoteToken = noteToken
        onEnsureVisible()
        Task {
            do {
                try await Task.sleep(nanoseconds: FluidTheme.Dimension.SERVICES_DELETE_CONFIRM_TIMEOUT_NS)
            } catch {
                return
            }
            if deleteArmToken == token {
                deleteArmed = false
            }
            if noteToken == currentNoteToken && note == confirmMessage {
                note = nil
            }
        }
    }

    private func run(_ commandID: String, suppressPaste: Bool = false) {
        deleteArmed = false
        deleteArmToken += 1
        spinningID = commandID
        let itemID = item.id
        Task {
            let result = await kernel.performCommand(
                commandID,
                paths: [itemID],
                suppressPaste: suppressPaste
            )
            if spinningID == commandID {
                spinningID = nil
            }
            CommandNoteHold.show(result, note: $note, isFailure: $noteIsFailure, token: $noteToken)
            onEnsureVisible()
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

@MainActor
final class ResultImageCache {
    static let shared = ResultImageCache()
    private static let MAX_COUNT = 128
    private static let MAX_COST_BYTES = 32 * 1024 * 1024

    private let cache: NSCache<NSString, NSImage>
    private let failedCache: NSCache<NSString, NSNumber>
    private let loader: (String) -> NSImage?

    init(
        maxCount: Int = ResultImageCache.MAX_COUNT,
        maxCostBytes: Int = ResultImageCache.MAX_COST_BYTES,
        loader: @escaping (String) -> NSImage? = { NSImage(contentsOfFile: $0) }
    ) {
        let imageCache = NSCache<NSString, NSImage>()
        imageCache.countLimit = maxCount
        imageCache.totalCostLimit = maxCostBytes
        self.cache = imageCache

        let failureCache = NSCache<NSString, NSNumber>()
        failureCache.countLimit = maxCount
        self.failedCache = failureCache
        self.loader = loader
    }

    func image(at path: String) -> NSImage? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }
        let key = "\(path)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)|\(info.st_size)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        if failedCache.object(forKey: key) != nil {
            return nil
        }
        // 缓存未命中时再校验完整祖先目录链无软链，避免悬停重绘频繁遍历路径。
        guard SafeFileStore.isRegularFileNoFollow(at: path) else {
            return nil
        }
        guard let image = loader(path) else {
            failedCache.setObject(1, forKey: key)
            return nil
        }
        let bitmapBytes: Int
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            let (pixels, pOverflow) = rep.pixelsWide.multipliedReportingOverflow(by: rep.pixelsHigh)
            let (bytes, bOverflow) = pixels.multipliedReportingOverflow(by: 4)
            bitmapBytes = (!pOverflow && !bOverflow && bytes > 0) ? bytes : Int(clamping: max(0, info.st_size))
        } else {
            bitmapBytes = Int(clamping: max(0, info.st_size))
        }
        cache.setObject(image, forKey: key, cost: max(1, bitmapBytes))
        return image
    }
}

public struct ResultItemRow: View {
    let item: ResultItem

    public init(item: ResultItem) {
        self.item = item
    }

    public var body: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            if let path = item.imagePath, let image = ResultImageCache.shared.image(at: path) {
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
    var fieldRef: SearchFieldRef
    var onEscape: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, fieldRef: fieldRef, onEscape: onEscape)
    }

    func makeNSView(context: Context) -> SearchFieldContainer {
        let container = SearchFieldContainer()
        container.field.delegate = context.coordinator
        fieldRef.field = container.field
        return container
    }

    func updateNSView(_ container: SearchFieldContainer, context: Context) {
        context.coordinator.text = $text
        context.coordinator.fieldRef = fieldRef
        context.coordinator.onEscape = onEscape
        fieldRef.field = container.field
        if container.field.stringValue != text {
            container.field.stringValue = text
        }
        if context.coordinator.focusGeneration != focusGeneration {
            context.coordinator.focusGeneration = focusGeneration
            container.field.beginEditing()
        }
    }

    static func dismantleNSView(_ nsView: SearchFieldContainer, coordinator: Coordinator) {
        if coordinator.fieldRef.field === nsView.field {
            coordinator.fieldRef.field = nil
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var focusGeneration = 0
        var fieldRef: SearchFieldRef
        var onEscape: () -> Bool

        init(text: Binding<String>, fieldRef: SearchFieldRef, onEscape: @escaping () -> Bool) {
            self.text = text
            self.fieldRef = fieldRef
            self.onEscape = onEscape
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // 中文输入法组字期间把方向键、回车、Esc 等全部交回输入法。
            if textView.hasMarkedText() {
                return false
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                return onEscape()
            }
            return false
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
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    func beginEditing() {
        if let window, window.isKeyWindow {
            window.makeFirstResponder(self)
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, window.isKeyWindow else { return }
            window.makeFirstResponder(self)
        }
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
