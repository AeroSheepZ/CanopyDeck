import AppKit
import SwiftUI

/// 由当前工具页上报给菜单栏外壳的真实内容高度（含 `DeckContentView` 上下内边距）。
public struct PopoverContentHeightKey: PreferenceKey {
    public static let defaultValue: CGFloat = 0
    public static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// 读取视图自身自然高度，供菜单栏面板动态贴合内容，避免魔法估算造成裁切或留白。
    public func onMeasureHeight(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        background {
            GeometryReader { proxy in
                let measured = ceil(proxy.size.height)
                Color.clear
                    .onAppear { onChange(measured) }
                    .onChange(of: measured) { _, next in onChange(next) }
            }
        }
    }
}

/// 一个工具的页。不画插件轨，也不画设置和退出。
public struct DeckContentView: View {
    var kernel: Kernel
    /// 指定后只画这一个工具，不跟着当前焦点走。
    var pinnedOwnerID: String?
    /// 外层标签栏已经标明当前工具时关闭标题，避免重复。
    var showsTitle: Bool

    @State private var selectedPanelID: String?
    @State private var finderPreview = FinderTargetPreview()
    @State private var statusHeight: CGFloat = 0
    @State private var commandHeight: CGFloat = 0
    @State private var titleHeight: CGFloat = 0

    public init(kernel: Kernel = .shared, pinnedOwnerID: String? = nil, showsTitle: Bool = true) {
        self.kernel = kernel
        self.pinnedOwnerID = pinnedOwnerID
        self.showsTitle = showsTitle
    }

    private var ownerID: String? {
        pinnedOwnerID ?? kernel.resolvedOwnerID()
    }

    private var selectedStatus: StatusContribution? {
        guard let ownerID else { return nil }
        if let id = kernel.selectedStatusID,
           let status = kernel.status(id: id),
           status.ownerID == ownerID,
           StatusRole.isIndicator(status) {
            return status
        }
        return kernel.statuses.first { $0.ownerID == ownerID && StatusRole.isIndicator($0) }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
            if let ownerID {
                pageTitle(ownerID)
                pageBody(ownerID: ownerID)
            } else if let selectedStatus {
                pageTitle(selectedStatus.ownerID)
                statusCard(selectedStatus, fills: true)
            } else {
                Text("没有正在登记的状态", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: ownerID) { _, _ in
            statusHeight = 0
            commandHeight = 0
            titleHeight = 0
        }
    }

    private var verticalChromePadding: CGFloat {
        FluidTheme.Chrome.FACE_CARD_PADDING * 2
            + (titleHeight > 0 ? titleHeight + FluidTheme.Chrome.FACE_CARD_SPACING : 0)
    }

    private func pageTitle(_ ownerID: String) -> some View {
        let awaiting = isAwaitingSample(selectedStatus)
        return Group {
            if showsTitle || awaiting {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    if showsTitle {
                        Text(ownerName(ownerID))
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE, weight: .semibold))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                    }
                    if awaiting {
                        Text("正在采样", bundle: .module)
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                            .lineLimit(1)
                    }
                }
                .onMeasureHeight { titleHeight = $0 }
            }
        }
    }

    /// 状态已经挂上，但第一笔读数还没到。条和数字的位置等数据来了再画，这里只说明正在采样。
    private func isAwaitingSample(_ status: StatusContribution?) -> Bool {
        guard let status else { return false }
        return status.figures.isEmpty
            && status.readings.isEmpty
            && status.samples.isEmpty
            && status.indicator.isEmpty
            && status.text.isEmpty
    }

    /// 切换条以下的一块铺满剩余宽高。有面板时面板吃掉剩余高度，否则状态或命令卡片自己铺满。
    private func pageBody(ownerID: String) -> some View {
        let hasPanel = kernel.panels.contains { $0.ownerID == ownerID }
        // 开发服务页本身已呈现运行列表，避免顶部重复渲染 L1 状态卡占用高度。
        let suppressesStatusCard = kernel.panels.contains { $0.ownerID == ownerID && $0.services }
        let showsFinder = kernel.commands.contains { $0.ownerID == ownerID && $0.needsFinderTargets && $0.listed }
        let showsCommands = !showsFinder && hasLooseCommands(ownerID)
        let hasStatus = selectedStatus != nil && !suppressesStatusCard
        let hasCommands = showsFinder || showsCommands
        let extraRule = (hasStatus && (hasCommands || hasPanel)) ? (FluidTheme.Panel.ROW_DIVIDER_HEIGHT + FluidTheme.Panel.CARD_ROW_SPACING * 2) : 0
        let secondRule = (hasCommands && hasPanel) ? (FluidTheme.Panel.ROW_DIVIDER_HEIGHT + FluidTheme.Panel.CARD_ROW_SPACING * 2) : 0
        let allMeasured = (!hasStatus || statusHeight > 0) && (!hasCommands || commandHeight > 0)
        let reportedNonPanelHeight: CGFloat = (!hasPanel && allMeasured) ? (
            (hasStatus ? statusHeight : 0)
            + extraRule
            + (hasCommands ? commandHeight : 0)
            + secondRule
            + verticalChromePadding
        ) : 0
        return VStack(alignment: .leading, spacing: 0) {
            if let selectedStatus, !suppressesStatusCard {
                statusCard(selectedStatus, fills: !hasPanel && !hasCommands)
            }
            if hasStatus && (hasCommands || hasPanel) {
                sectionRule()
            }
            if showsFinder {
                FinderCommandCard(
                    kernel: kernel,
                    ownerID: ownerID,
                    preview: finderPreview,
                    fills: !hasPanel,
                    onMeasureHeight: { commandHeight = $0 }
                )
                    .task(id: ownerID) {
                        finderPreview = FinderTargetPreview()
                        while !Task.isCancelled {
                            await refreshFinderTarget()
                            do {
                                try await Task.sleep(for: .seconds(FluidTheme.Timing.FINDER_TARGET_REFRESH_INTERVAL))
                            } catch {
                                break
                            }
                        }
                    }
            } else {
                commandBlock(ownerID: ownerID, fills: !hasPanel)
            }
            if hasCommands && hasPanel {
                sectionRule()
            }
            if hasPanel {
                panelBlock(ownerID: ownerID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 仅在无子面板时由背景上报，避免父级 .preference 覆盖子面板（剪贴板/端口/暂存架/开发服务）的真实高度。
        .background {
            if !hasPanel && reportedNonPanelHeight > 0 {
                Color.clear.preference(key: PopoverContentHeightKey.self, value: reportedNonPanelHeight)
            }
        }
    }

    private func sectionRule() -> some View {
        Rectangle()
            .fill(FluidTheme.Surface.hairline)
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
            .padding(.vertical, FluidTheme.Panel.CARD_ROW_SPACING)
    }

    private func claimedPanelCommandIDs(_ ownerID: String) -> Set<String> {
        var claimed = Set<String>()
        for panel in kernel.panels where panel.ownerID == ownerID {
            for id in [panel.toolbarCommandID, panel.deleteCommandID, panel.openCommandID, panel.itemCommandID, panel.pinCommandID] {
                if let id { claimed.insert(id) }
            }
        }
        return claimed
    }

    private func hasLooseCommands(_ ownerID: String) -> Bool {
        let claimed = claimedPanelCommandIDs(ownerID)
        return kernel.commands.contains {
            $0.ownerID == ownerID && $0.listed && !$0.showsPage && !$0.requiresParameters && !claimed.contains($0.id)
        }
    }

    private func statusCard(_ status: StatusContribution, fills: Bool) -> some View {
        let owner = ownerName(status.ownerID)
        let content = VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
            if status.figures.isEmpty {
                if !status.text.isEmpty, status.text != status.indicator, status.text != owner {
                    Text(status.text)
                        .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                }
                if !status.indicator.isEmpty {
                    Text(singleLine(status.indicator))
                        .font(.system(size: FluidTheme.Panel.READOUT_VALUE_FONT_SIZE, weight: .semibold, design: .rounded))
                        .foregroundStyle(status.level.usesAccent ? FluidTheme.Ink.error : FluidTheme.Ink.primary)
                        .lineLimit(1)
                }
            }
            StatusDetailView(status: status)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onMeasureHeight { statusHeight = $0 }
        return Group {
            if fills {
                ScrollView(.vertical, showsIndicators: false) {
                    content
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
    }

    @ViewBuilder
    private func commandBlock(ownerID: String, fills: Bool) -> some View {
        let claimed = claimedPanelCommandIDs(ownerID)
        let commands = kernel.commands.filter {
            $0.ownerID == ownerID && $0.listed && !$0.showsPage && !$0.requiresParameters && !claimed.contains($0.id)
        }
        if !commands.isEmpty {
            let rows = VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                ForEach(commands) { command in
                    CommandRunButton(kernel: kernel, command: command, detail: nil, enabled: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onMeasureHeight { commandHeight = $0 }
            Group {
                if fills {
                    ScrollView(.vertical, showsIndicators: false) {
                        rows
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    rows
                }
            }
            .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func panelBlock(ownerID: String) -> some View {
        let panels = kernel.panels.filter { $0.ownerID == ownerID }
        let shownID = panels.contains(where: { $0.id == selectedPanelID })
            ? selectedPanelID
            : (panels.count == 1 ? panels.first?.id : nil)
        if !panels.isEmpty {
            if panels.count > 1 {
                ChipStrip {
                    HStack(spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                        ForEach(panels) { panel in
                            DeckChip(
                                title: panel.title,
                                systemImage: panel.systemImage,
                                metric: nil,
                                warning: false,
                                selected: shownID == panel.id
                            ) {
                                selectedPanelID = panel.id
                            }
                        }
                    }
                }
            }
            if let shownID, let panel = panels.first(where: { $0.id == shownID }) {
                Group {
                    if panel.shelf {
                        ShelfPage()
                    } else if panel.services {
                        ServicesPage(kernel: kernel)
                    } else {
                        PanelContentView(kernel: kernel, panelID: shownID, fillsContainer: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private func ownerName(_ id: String) -> String {
        kernel.plugins.first { $0.id == id }?.displayName ?? id
    }

    private func refreshFinderTarget() async {
        let context = await kernel.finderContext()
        let next: FinderTargetPreview
        if let failure = context.failure, !failure.isEmpty {
            next = FinderTargetPreview(hasLoaded: true, failure: failure, paths: [])
        } else {
            next = FinderTargetPreview(hasLoaded: true, failure: nil, paths: context.paths)
        }
        if next != finderPreview {
            finderPreview = next
        }
    }
}

/// 这一页读到的访达目标。失败和路径不会同时有内容。
private struct FinderTargetPreview: Equatable {
    var hasLoaded = false
    var failure: String?
    var paths: [String] = []
}

/// 一条可执行的命令。进行中符号转动，返回的那句留在这一行里，停留时长与提示相同。
private struct CommandRunButton: View {
    var kernel: Kernel
    var command: CommandContribution
    var detail: String?
    var enabled: Bool
    @State private var spinning = false
    @State private var note: String?
    @State private var noteIsFailure = false
    @State private var noteToken = 0
    @State private var hovering = false

    var body: some View {
        let _ = kernel.lastResultToken
        Button {
            guard enabled else { return }
            spinning = true
            let id = command.id
            Task {
                let result = await kernel.performCommand(id)
                spinning = false
                CommandNoteHold.show(result, note: $note, isFailure: $noteIsFailure, token: $noteToken)
            }
        } label: {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                ActiveSymbol(systemName: command.systemImage, active: spinning)
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(enabled ? FluidTheme.Ink.secondary : FluidTheme.Ink.disabled)
                    .frame(width: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    Text(command.title)
                        .lineLimit(1)
                    if let line = caption {
                        Text(line)
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                            .foregroundStyle(noteIsFailure && note != nil ? FluidTheme.Ink.error : FluidTheme.Ink.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if let shortcut = kernel.effectiveShortcut(for: command),
                   let hotKey = GlobalHotKey(shortcut: shortcut) {
                    CommandKeycaps(symbols: hotKey.keycapSymbols)
                }
            }
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
            .foregroundStyle(enabled ? FluidTheme.Ink.primary : FluidTheme.Ink.disabled)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if enabled && hovering {
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                        .fill(FluidTheme.Surface.card)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .onChange(of: kernel.lastResultToken) { _, _ in
            guard !spinning else { return }
            guard kernel.lastResultCommandID == command.id else { return }
            CommandNoteHold.show(
                CommandRunResult(message: kernel.lastResultMessage, isFailure: kernel.lastResultIsFailure),
                note: $note,
                isFailure: $noteIsFailure,
                token: $noteToken
            )
        }
    }

    private var caption: String? {
        if let note, !note.isEmpty { return note }
        guard let detail, !detail.isEmpty else { return nil }
        return detail
    }
}

/// 依赖访达路径的命令页：上面是当前目标，下面每条命令写明自己会用哪条路径。
private struct FinderCommandCard: View {
    var kernel: Kernel
    var ownerID: String
    var preview: FinderTargetPreview
    var fills: Bool
    var onMeasureHeight: (CGFloat) -> Void

    private var commands: [CommandContribution] {
        kernel.commands.filter { $0.ownerID == ownerID && $0.listed && !$0.showsPage }
    }

    var body: some View {
        let rows = VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            targetHeader
            if !commands.isEmpty {
                Rectangle()
                    .fill(FluidTheme.Surface.hairline)
                    .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
            }
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(commands) { command in
                    CommandRunButton(
                        kernel: kernel,
                        command: command,
                        detail: detail(for: command),
                        enabled: canRun(command)
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onMeasureHeight(onMeasureHeight)
        Group {
            if fills {
                ScrollView(.vertical, showsIndicators: false) {
                    rows
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                rows
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
    }

    @ViewBuilder
    private var targetHeader: some View {
        if !preview.hasLoaded {
            targetNote(String(localized: "正在读取访达里选中的项目", bundle: .module))
        } else if let failure = preview.failure, !failure.isEmpty {
            targetNote(failure)
        } else if preview.paths.isEmpty {
            targetNote(String(localized: "访达里没有选中的项目", bundle: .module))
        } else if preview.paths.count == 1, let path = preview.paths.first {
            HStack(alignment: .center, spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
                fileIcon(path, side: FluidTheme.Chrome.FINDER_TARGET_ICON_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    Text(fileName(path))
                        .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    Text(displayPath(path))
                        .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                targetNote(String(localized: "选中了 \(preview.paths.count) 项", bundle: .module))
                let visible = Array(preview.paths.prefix(FluidTheme.Chrome.FINDER_TARGET_MAX_VISIBLE))
                ForEach(Array(visible.enumerated()), id: \.offset) { _, path in
                    HStack(spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
                        fileIcon(path, side: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE)
                        Text(fileName(path))
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                    }
                }
                let hidden = preview.paths.count - visible.count
                if hidden > 0 {
                    targetNote(String(localized: "还有 \(hidden) 项", bundle: .module))
                }
            }
        }
    }

    private func canRun(_ command: CommandContribution) -> Bool {
        guard preview.hasLoaded, preview.failure == nil else { return false }
        switch command.finderPathUse {
        case .item, .parent:
            return preview.paths.count == 1
        case .all:
            return !preview.paths.isEmpty
        case nil:
            return true
        }
    }

    private func detail(for command: CommandContribution) -> String? {
        guard preview.hasLoaded, preview.failure == nil else { return nil }
        switch command.finderPathUse {
        case .item:
            guard preview.paths.count == 1, let path = preview.paths.first else { return String(localized: "需要只选中一项", bundle: .module) }
            return displayPath(path)
        case .parent:
            guard preview.paths.count == 1, let path = preview.paths.first else { return String(localized: "需要只选中一项", bundle: .module) }
            return displayPath(parentDirectory(of: path))
        case .all:
            if preview.paths.count == 1, let path = preview.paths.first {
                return displayPath(path)
            }
            if preview.paths.count > 1 {
                return String(localized: "复制 \(preview.paths.count) 条路径", bundle: .module)
            }
            return nil
        case nil:
            return nil
        }
    }

    private func targetNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.caption)
            .lineLimit(2)
    }

    private func fileIcon(_ path: String, side: CGFloat) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

private func fileName(_ path: String) -> String {
    let name = URL(fileURLWithPath: path).lastPathComponent
    return name.isEmpty ? displayPath(path) : name
}

private func parentDirectory(of path: String) -> String {
    var isDirectory: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
    if exists && !isDirectory.boolValue {
        return URL(fileURLWithPath: path).deletingLastPathComponent().path
    }
    return path
}

private func displayPath(_ path: String) -> String {
    PathDisplay.compact(path)
}

/// 命令行上的快捷键键帽。度量与设置窗口同一套。
public struct CommandKeycaps: View {
    public let symbols: [String]

    public init(symbols: [String]) {
        self.symbols = symbols
    }

    public var body: some View {
        HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
            ForEach(symbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.KEYCAP_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(FluidTheme.Canvas.page)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS - 2, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS - 2, style: .continuous)
                            .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                    )
            }
        }
    }
}

struct StatusLineView: View {
    let status: StatusContribution

    private var lines: [String] {
        status.indicator.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    var body: some View {
        HStack(alignment: .center, spacing: FluidTheme.Chrome.COMPACT_STATUS_ICON_SPACING) {
            Image(systemName: status.systemImage)
                .font(.system(size: FluidTheme.Chrome.COMPACT_STATUS_ICON_FONT_SIZE, weight: .medium))
                .foregroundStyle(status.level.usesAccent ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.Ink.primary)
            if lines.count > 1 {
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.COMPACT_STATUS_LINE_SPACING) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        compactLine(line)
                    }
                }
            } else if let line = lines.first, !line.isEmpty {
                compactLine(line)
            }
        }
        .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
    }

    private func compactLine(_ line: String) -> some View {
        Text(line)
            .font(.system(size: FluidTheme.Chrome.COMPACT_STATUS_TEXT_FONT_SIZE, weight: .medium, design: .monospaced))
            .foregroundStyle(FluidTheme.Ink.primary)
            .lineLimit(1)
            .frame(height: FluidTheme.Chrome.COMPACT_STATUS_LINE_HEIGHT)
    }
}

/// 命令面板的芯片和卡片只放一行。紧凑位置用换行叠放的指标，这里折回同一行。
private func singleLine(_ text: String) -> String {
    text.replacingOccurrences(of: "\n", with: " ")
}

/// 实况页上的胶囊芯片。标题按插件名收，指标占固定槽，采样变了也不改外沿。
struct DeckChip: View {
    let title: String
    let systemImage: String?
    let metric: String?
    let warning: Bool
    let selected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(warning ? FluidTheme.Ink.error : FluidTheme.Ink.primary)
                }
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: FluidTheme.Chrome.CHIP_TITLE_MAX_WIDTH, alignment: .leading)
                if let metric, !metric.isEmpty {
                    Text(metric)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                        .frame(width: FluidTheme.Chrome.CHIP_METRIC_SLOT_WIDTH, alignment: .trailing)
                }
            }
            .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
            .foregroundStyle(warning ? FluidTheme.Ink.error : (selected ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary))
            .padding(.horizontal, FluidTheme.Chrome.WING_STATUS_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Chrome.WING_STATUS_VERTICAL_PADDING)
            .background(selected ? FluidTheme.Surface.sageTint : (isHovering ? FluidTheme.Surface.action : Color.clear))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct StatusDetailView: View {
    let status: StatusContribution

    var body: some View {
        if !status.figures.isEmpty {
            StatusFigureList(figures: status.figures)
        } else {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                if !status.samples.isEmpty {
                    StatusSparkline(samples: status.samples, warning: status.level.usesAccent)
                }
                ForEach(Array(status.readings.enumerated()), id: \.offset) { _, reading in
                    HStack {
                        Text(reading.label)
                            .foregroundStyle(FluidTheme.Ink.secondary)
                        Spacer(minLength: 0)
                        Text(reading.value)
                            .foregroundStyle(FluidTheme.Ink.primary)
                    }
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                }
            }
        }
    }
}

private struct StatusFigureList: View {
    let figures: [StatusFigure]

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            ForEach(Array(figures.enumerated()), id: \.offset) { _, figure in
                StatusFigureRow(figure: figure)
            }
        }
    }
}

private struct StatusFigureRow: View {
    let figure: StatusFigure

    var body: some View {
        switch figure {
        case .cores(let label, let fractions, let detail, let history, let accent):
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                labeledRow(label: label, detail: detail) {
                    coreBars(fractions, accent: accent)
                }
                if history.count > 1 {
                    StatusSparkline(samples: history, warning: accent, height: FluidTheme.Panel.COMPACT_WAVE_HEIGHT)
                        .padding(.leading, FluidTheme.Panel.FIGURE_LABEL_WIDTH + FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                }
            }
        case .stacked(let label, let segments, let detail, let accent):
            labeledRow(label: label, detail: detail) {
                stackedBar(segments, accent: accent)
            }
        case .meter(let label, let fraction, let detail, let accent):
            labeledRow(label: label, detail: detail) {
                meterBar(fraction: fraction, accent: accent)
            }
        case .rates(let label, let detail, let history):
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                labeledRow(label: label, detail: detail) {
                    Color.clear.frame(height: FluidTheme.Panel.METER_BAR_HEIGHT)
                }
                if history.count > 1 {
                    StatusSparkline(samples: history, warning: false, height: FluidTheme.Panel.COMPACT_WAVE_HEIGHT)
                        .padding(.leading, FluidTheme.Panel.FIGURE_LABEL_WIDTH + FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                }
            }
        case .ranks(let label, let rows):
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        Text(index == 0 ? label : "")
                            .frame(width: FluidTheme.Panel.FIGURE_LABEL_WIDTH, alignment: .leading)
                            .foregroundStyle(FluidTheme.Ink.secondary)
                        Text(row.name)
                            .lineLimit(1)
                            .frame(width: FluidTheme.Panel.FIGURE_NAME_WIDTH, alignment: .leading)
                            .foregroundStyle(FluidTheme.Ink.primary)
                        meterBar(fraction: row.fraction, accent: false)
                        Text(row.value)
                            .monospacedDigit()
                            .lineLimit(1)
                            .frame(width: FluidTheme.Panel.FIGURE_PERCENT_WIDTH, alignment: .trailing)
                            .foregroundStyle(FluidTheme.Ink.primary)
                    }
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                }
            }
        }
    }

    private func labeledRow<Graphic: View>(
        label: String,
        detail: String,
        @ViewBuilder graphic: () -> Graphic
    ) -> some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Text(label)
                .lineLimit(1)
                .frame(width: FluidTheme.Panel.FIGURE_LABEL_WIDTH, alignment: .leading)
                .foregroundStyle(FluidTheme.Ink.secondary)
            graphic()
                .frame(maxWidth: .infinity)
            Text(detail)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                .foregroundStyle(FluidTheme.Ink.primary)
        }
        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
    }

    private func coreBars(_ fractions: [Double], accent: Bool) -> some View {
        let color = accent ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.Ink.primary
        return HStack(alignment: .bottom, spacing: FluidTheme.Panel.CORE_BAR_SPACING) {
            ForEach(Array(fractions.enumerated()), id: \.offset) { _, fraction in
                let clamped = min(max(fraction, 0), 1)
                RoundedRectangle(cornerRadius: FluidTheme.Panel.METER_BAR_HEIGHT / 2, style: .continuous)
                    .fill(FluidTheme.Surface.meterTrack)
                    .frame(maxWidth: .infinity)
                    .frame(height: FluidTheme.Panel.CORE_BAR_HEIGHT)
                    .overlay(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.METER_BAR_HEIGHT / 2, style: .continuous)
                            .fill(color)
                            .frame(height: max(FluidTheme.Panel.CORE_BAR_MIN_HEIGHT, FluidTheme.Panel.CORE_BAR_HEIGHT * clamped))
                    }
            }
        }
        .frame(height: FluidTheme.Panel.CORE_BAR_HEIGHT)
    }

    private func meterBar(fraction: Double, accent: Bool) -> some View {
        let clamped = min(max(fraction, 0), 1)
        let color = accent ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.Ink.primary
        return Capsule()
            .fill(FluidTheme.Surface.meterTrack)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * clamped)
                }
            }
            .frame(height: FluidTheme.Panel.METER_BAR_HEIGHT)
    }

    private func stackedBar(_ segments: [StatusMeter], accent: Bool) -> some View {
        Capsule()
            .fill(FluidTheme.Surface.meterTrack)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                            Rectangle()
                                .fill(segmentColor(index: index, accent: accent))
                                .frame(width: max(0, proxy.size.width * min(max(segment.fraction, 0), 1)))
                        }
                    }
                }
            }
            .frame(height: FluidTheme.Panel.METER_BAR_HEIGHT)
            .clipShape(Capsule())
    }

    private func segmentColor(index: Int, accent: Bool) -> Color {
        switch index {
        case 0:
            return accent ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.Ink.primary
        case 1:
            return FluidTheme.Ink.disabled
        default:
            return accent
                ? FluidTheme.Ink.primary
                : FluidTheme.ColorPalette.ACCENT_STRONG
        }
    }
}

private struct StatusSparkline: View {
    let samples: [Double]
    let warning: Bool
    var height: CGFloat = FluidTheme.Panel.WAVE_CHART_HEIGHT

    var body: some View {
        let color = warning ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.Ink.primary
        GeometryReader { proxy in
            let points = points(in: proxy.size)
            ZStack {
                fill(points: points, height: proxy.size.height)
                    .fill(
                        LinearGradient(
                            colors: [
                                color.opacity(FluidTheme.Panel.WAVE_FILL_PEAK_OPACITY),
                                color.opacity(FluidTheme.Panel.WAVE_FILL_FLOOR_OPACITY)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() {
                        path.addLine(to: point)
                    }
                }
                .stroke(
                    color,
                    style: StrokeStyle(
                        lineWidth: FluidTheme.Panel.WAVE_STROKE_WIDTH,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }
        }
        .frame(height: height)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard samples.count > 1 else { return [] }
        let step = size.width / CGFloat(samples.count - 1)
        return samples.enumerated().map { index, sample in
            CGPoint(
                x: CGFloat(index) * step,
                y: size.height - CGFloat(min(max(sample, 0), 1)) * size.height
            )
        }
    }

    private func fill(points: [CGPoint], height: CGFloat) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: CGPoint(x: first.x, y: height))
        path.addLine(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        path.addLine(to: CGPoint(x: last.x, y: height))
        path.closeSubpath()
        return path
    }
}
