import AppKit
import CanopyToolWire
import SwiftUI

/// 实况甲板。刘海展开主槽和菜单栏窗口画的是同一块内容。
public struct DeckContentView: View {
    var kernel: Kernel
    /// 为真时，唯一插件的名字写在卡片上；有多个插件时写在切换芯片上。
    var showsOwnerName: Bool
    @State private var selectedPanelID: String?
    @State private var finderPreview = FinderTargetPreview()

    public init(kernel: Kernel = .shared, showsOwnerName: Bool = false) {
        self.kernel = kernel
        self.showsOwnerName = showsOwnerName
    }

    private var ownerID: String? {
        kernel.resolvedOwnerID()
    }

    private var selectedStatus: StatusContribution? {
        guard let ownerID else { return nil }
        if let id = kernel.selectedStatusID,
           let status = kernel.status(id: id),
           status.ownerID == ownerID,
           !status.alertOnly {
            return status
        }
        return kernel.statuses.first { $0.ownerID == ownerID && !$0.alertOnly }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
            ownerSwitcher
            if let ownerID {
                pageBody(ownerID: ownerID)
            } else if let selectedStatus {
                statusCard(selectedStatus, fills: true)
            } else {
                Text("没有正在登记的状态")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 切换条以下的一块铺满剩余宽高。有面板时面板吃掉剩余高度，否则状态或命令卡片自己铺满。
    @ViewBuilder
    private func pageBody(ownerID: String) -> some View {
        let hasPanel = kernel.panels.contains { $0.ownerID == ownerID }
        let showsFinder = kernel.commands.contains { $0.ownerID == ownerID && $0.needsFinderTargets && $0.listed }
        let showsCommands = !showsFinder && hasLooseCommands(ownerID)
        if let selectedStatus {
            statusCard(selectedStatus, fills: !hasPanel && !showsFinder && !showsCommands)
        }
        if showsFinder {
            FinderCommandCard(kernel: kernel, ownerID: ownerID, preview: finderPreview, fills: !hasPanel)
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
        if hasPanel {
            panelBlock(ownerID: ownerID)
        }
    }

    private func hasLooseCommands(_ ownerID: String) -> Bool {
        let claimed = Set(kernel.panels.filter { $0.ownerID == ownerID }.compactMap(\.toolbarCommandID))
        return kernel.commands.contains {
            $0.ownerID == ownerID && $0.listed && !$0.showsPage && !claimed.contains($0.id)
        }
    }

    private var pageSlots: [PluginPageSlot] {
        kernel.pageSlots()
    }

    @ViewBuilder
    private var ownerSwitcher: some View {
        let slots = pageSlots
        if slots.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                    ForEach(slots) { slot in
                        if let statusID = slot.statusID, let status = kernel.status(id: statusID) {
                            ownerChip(
                                title: chipTitle(for: status),
                                systemImage: status.systemImage,
                                warning: status.level.usesAccent,
                                selected: status.ownerID == ownerID && selectedStatus?.id == status.id
                            ) {
                                kernel.focus(statusID: status.id)
                            }
                        } else {
                            let command = kernel.commands.first { $0.ownerID == slot.ownerID }
                            let panel = kernel.panels.first { $0.ownerID == slot.ownerID }
                            ownerChip(
                                title: ownerName(slot.ownerID),
                                systemImage: panel?.systemImage ?? command?.systemImage ?? "square.grid.2x2",
                                warning: false,
                                selected: ownerID == slot.ownerID
                            ) {
                                kernel.focus(ownerID: slot.ownerID)
                            }
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ownerChip(
        title: String,
        systemImage: String,
        warning: Bool,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                Image(systemName: systemImage)
                    .foregroundStyle(warning ? FluidTheme.ColorPalette.ACCENT : .white)
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
            .foregroundStyle(.white)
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

    /// 同一插件只有一条状态时，甲板芯片用插件名。多条状态共用一个名字时，芯片仍用短指标，才能分开。
    private func chipTitle(for status: StatusContribution) -> String {
        let name = ownerName(status.ownerID)
        let siblings = kernel.statuses.filter { $0.ownerID == status.ownerID }
        if siblings.count > 1, !status.indicator.isEmpty {
            return singleLine(status.indicator)
        }
        if showsOwnerName {
            return name
        }
        return status.indicator.isEmpty ? name : singleLine(status.indicator)
    }

    private func statusCard(_ status: StatusContribution, fills: Bool) -> some View {
        let owner = ownerName(status.ownerID)
        let switcherVisible = pageSlots.count > 1
        let showName = showsOwnerName && !switcherVisible
        let content = VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
            if showName {
                Text(owner)
                    .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
                    .lineLimit(1)
            }
            if status.figures.isEmpty {
                if !status.text.isEmpty, status.text != status.indicator, status.text != owner {
                    Text(status.text)
                        .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE, weight: .medium))
                        .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
                        .lineLimit(1)
                }
                if !status.indicator.isEmpty {
                    Text(singleLine(status.indicator))
                        .font(.system(size: FluidTheme.Panel.READOUT_VALUE_FONT_SIZE, weight: .semibold, design: .rounded))
                        .foregroundStyle(status.level.usesAccent ? FluidTheme.ColorPalette.ACCENT : .white.opacity(FluidTheme.Chrome.FACE_CARD_TITLE_OPACITY))
                        .lineLimit(1)
                }
            }
            StatusDetailView(status: status)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
    }

    @ViewBuilder
    private func commandBlock(ownerID: String, fills: Bool) -> some View {
        let claimed = Set(kernel.panels.filter { $0.ownerID == ownerID }.compactMap(\.toolbarCommandID))
        let commands = kernel.commands.filter {
            $0.ownerID == ownerID && $0.listed && !$0.showsPage && !claimed.contains($0.id)
        }
        if !commands.isEmpty {
            let rows = VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                ForEach(commands) { command in
                    Button {
                        let id = command.id
                        Task { await kernel.performCommand(id) }
                    } label: {
                        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                            Image(systemName: command.systemImage)
                                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                                .foregroundStyle(FluidTheme.Panel.ACCENT_COLOR)
                            Text(command.title)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if let shortcut = kernel.effectiveShortcut(for: command),
                               let hotKey = GlobalHotKey(shortcut: shortcut) {
                                CommandKeycaps(symbols: hotKey.keycapSymbols)
                            }
                        }
                        .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
            .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
            .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
            .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                        ForEach(panels) { panel in
                            Button {
                                selectedPanelID = panel.id
                            } label: {
                                HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                                    Image(systemName: panel.systemImage)
                                    Text(panel.title)
                                        .lineLimit(1)
                                }
                                .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, FluidTheme.Chrome.WING_STATUS_HORIZONTAL_PADDING)
                                .padding(.vertical, FluidTheme.Chrome.WING_STATUS_VERTICAL_PADDING)
                                .background(Color.white.opacity(
                                    shownID == panel.id
                                        ? FluidTheme.Chrome.SWITCH_ICON_BACKGROUND_OPACITY
                                        : FluidTheme.Chrome.WING_STATUS_BACKGROUND_OPACITY
                                ))
                                .clipShape(Capsule())
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let shownID, let panel = panels.first(where: { $0.id == shownID }) {
                Group {
                    if panel.shelf {
                        ShelfPage()
                    } else {
                        PanelContentView(kernel: kernel, panelID: shownID, fillsContainer: true)
                    }
                }
                .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
                .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
            }
        }
    }

    private func ownerName(_ id: String) -> String {
        kernel.plugins.first { $0.id == id }?.displayName ?? id
    }

    private func refreshFinderTarget() async {
        let context = await kernel.resolveFinderTargets?() ?? FinderContext(paths: [], failure: "访达服务未安装")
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

/// 依赖访达路径的命令页：上面是当前目标，下面每条命令写明自己会用哪条路径。
private struct FinderCommandCard: View {
    var kernel: Kernel
    var ownerID: String
    var preview: FinderTargetPreview
    var fills: Bool

    private var commands: [CommandContribution] {
        kernel.commands.filter { $0.ownerID == ownerID && $0.listed && !$0.showsPage }
    }

    var body: some View {
        let rows = VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            targetHeader
            if !commands.isEmpty {
                Rectangle()
                    .fill(Color.white.opacity(FluidTheme.Panel.DIVIDER_OPACITY))
                    .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
            }
            ForEach(commands) { command in
                commandRow(command)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
    }

    @ViewBuilder
    private var targetHeader: some View {
        if !preview.hasLoaded {
            targetNote("正在读取访达里选中的项目")
        } else if let failure = preview.failure, !failure.isEmpty {
            targetNote(failure)
        } else if preview.paths.isEmpty {
            targetNote("访达里没有选中的项目")
        } else if preview.paths.count == 1, let path = preview.paths.first {
            HStack(alignment: .center, spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
                fileIcon(path, side: FluidTheme.Chrome.FINDER_TARGET_ICON_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    Text(fileName(path))
                        .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE, weight: .medium))
                        .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_TITLE_OPACITY))
                        .lineLimit(1)
                    Text(displayPath(path))
                        .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                targetNote("选中了 \(preview.paths.count) 项")
                let visible = Array(preview.paths.prefix(FluidTheme.Chrome.FINDER_TARGET_MAX_VISIBLE))
                ForEach(Array(visible.enumerated()), id: \.offset) { _, path in
                    HStack(spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
                        fileIcon(path, side: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE)
                        Text(fileName(path))
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE))
                            .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_TITLE_OPACITY))
                            .lineLimit(1)
                    }
                }
                let hidden = preview.paths.count - visible.count
                if hidden > 0 {
                    targetNote("还有 \(hidden) 项")
                }
            }
        }
    }

    private func commandRow(_ command: CommandContribution) -> some View {
        let enabled = canRun(command)
        return Button {
            let id = command.id
            Task { await kernel.performCommand(id) }
        } label: {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Image(systemName: command.systemImage)
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Panel.ACCENT_COLOR)
                    .frame(width: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    Text(command.title)
                        .lineLimit(1)
                    if let detail = detail(for: command), !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                            .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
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
            .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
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
            guard preview.paths.count == 1, let path = preview.paths.first else { return "需要只选中一项" }
            return displayPath(path)
        case .parent:
            guard preview.paths.count == 1, let path = preview.paths.first else { return "需要只选中一项" }
            return displayPath(parentDirectory(of: path))
        case .all:
            if preview.paths.count == 1, let path = preview.paths.first {
                return displayPath(path)
            }
            if preview.paths.count > 1 {
                return "复制 \(preview.paths.count) 条路径"
            }
            return nil
        case nil:
            return nil
        }
    }

    private func targetNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
            .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
            .lineLimit(2)
    }

    private func fileIcon(_ path: String, side: CGFloat) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .frame(width: side, height: side)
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
    let home = NSHomeDirectory()
    if path == home { return "~" }
    let prefix = home + "/"
    if path.hasPrefix(prefix) {
        return "~/" + path.dropFirst(prefix.count)
    }
    return path
}

/// 命令行上的快捷键键帽。度量与设置窗口同一套。
private struct CommandKeycaps: View {
    let symbols: [String]

    var body: some View {
        HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
            ForEach(symbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                    .padding(.horizontal, FluidTheme.Panel.KEYCAP_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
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
                .foregroundStyle(status.level.usesAccent ? FluidTheme.ColorPalette.ACCENT : .white)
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
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(height: FluidTheme.Chrome.COMPACT_STATUS_LINE_HEIGHT)
    }
}

/// 甲板芯片和卡片只放一行。紧凑位置用换行叠放的指标，这里折回同一行。
private func singleLine(_ text: String) -> String {
    text.replacingOccurrences(of: "\n", with: " ")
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
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        Spacer(minLength: 0)
                        Text(reading.value)
                            .foregroundStyle(.white)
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
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        Text(row.name)
                            .lineLimit(1)
                            .frame(width: FluidTheme.Panel.FIGURE_NAME_WIDTH, alignment: .leading)
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                        meterBar(fraction: row.fraction, accent: false)
                        Text(row.value)
                            .monospacedDigit()
                            .lineLimit(1)
                            .frame(width: FluidTheme.Panel.FIGURE_PERCENT_WIDTH, alignment: .trailing)
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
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
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
            graphic()
                .frame(maxWidth: .infinity)
            Text(detail)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
        }
        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
    }

    private func coreBars(_ fractions: [Double], accent: Bool) -> some View {
        let color = accent ? FluidTheme.ColorPalette.ACCENT : Color.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY)
        return HStack(alignment: .bottom, spacing: FluidTheme.Panel.CORE_BAR_SPACING) {
            ForEach(Array(fractions.enumerated()), id: \.offset) { _, fraction in
                let clamped = min(max(fraction, 0), 1)
                RoundedRectangle(cornerRadius: FluidTheme.Panel.METER_BAR_HEIGHT / 2, style: .continuous)
                    .fill(Color.white.opacity(FluidTheme.Panel.METER_TRACK_OPACITY))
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
        let color = accent ? FluidTheme.ColorPalette.ACCENT : Color.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY)
        return Capsule()
            .fill(Color.white.opacity(FluidTheme.Panel.METER_TRACK_OPACITY))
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
            .fill(Color.white.opacity(FluidTheme.Panel.METER_TRACK_OPACITY))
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
            return accent ? FluidTheme.ColorPalette.ACCENT : Color.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY)
        case 1:
            return Color.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY)
        default:
            return accent
                ? Color.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY)
                : FluidTheme.ColorPalette.ACCENT
        }
    }
}

private struct StatusSparkline: View {
    let samples: [Double]
    let warning: Bool
    var height: CGFloat = FluidTheme.Panel.WAVE_CHART_HEIGHT

    var body: some View {
        let color = warning ? FluidTheme.ColorPalette.ACCENT : Color.white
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
