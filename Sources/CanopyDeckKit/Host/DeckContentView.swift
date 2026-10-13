import AppKit
import CanopyToolWire
import SwiftUI

/// 实况甲板。刘海展开主槽和菜单栏窗口画的是同一块内容。
public struct DeckContentView: View {
    var kernel: Kernel
    @State private var selectedPanelID: String?
    @State private var finderTargetLine = ""

    public init(kernel: Kernel = .shared) {
        self.kernel = kernel
    }

    private var ownerID: String? {
        kernel.resolvedOwnerID()
    }

    private var selectedStatus: StatusContribution? {
        guard let ownerID else { return nil }
        if let id = kernel.selectedStatusID,
           let status = kernel.status(id: id),
           status.ownerID == ownerID {
            return status
        }
        return kernel.statuses.first { $0.ownerID == ownerID }
    }

    public var body: some View {
        let _ = kernel.resultGeneration
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                ownerSwitcher
                if let selectedStatus {
                    statusCard(selectedStatus)
                } else if ownerID == nil {
                    Text("没有正在登记的状态")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                }
                if let ownerID {
                    if kernel.commands.contains(where: { $0.ownerID == ownerID && $0.needsFinderTargets }) {
                        Text(finderTargetLine.isEmpty ? "正在读取访达里选中的项目" : finderTargetLine)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                            .lineLimit(2)
                            .task(id: ownerID) {
                                await refreshFinderTarget()
                            }
                    }
                    commandBlock(ownerID: ownerID)
                    panelBlock(ownerID: ownerID)
                    resultBlock(ownerID: ownerID)
                }
            }
            .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var ownerSwitcher: some View {
        let statuses = kernel.statuses
        let extras = commandOnlyOwners
        if statuses.count + extras.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                    ForEach(statuses) { status in
                        ownerChip(
                            title: status.indicator.isEmpty ? ownerName(status.ownerID) : status.indicator,
                            systemImage: status.systemImage,
                            warning: status.level.usesAccent,
                            selected: status.ownerID == ownerID && selectedStatus?.id == status.id
                        ) {
                            kernel.focus(statusID: status.id)
                        }
                    }
                    ForEach(extras, id: \.self) { owner in
                        let command = kernel.commands.first { $0.ownerID == owner }
                        ownerChip(
                            title: ownerName(owner),
                            systemImage: command?.systemImage ?? "square.grid.2x2",
                            warning: false,
                            selected: ownerID == owner
                        ) {
                            kernel.focus(ownerID: owner)
                        }
                    }
                }
            }
        }
    }

    private var commandOnlyOwners: [String] {
        let statusOwners = Set(kernel.statuses.map(\.ownerID))
        var seen: [String] = []
        for command in kernel.commands where !statusOwners.contains(command.ownerID) {
            if !seen.contains(command.ownerID) {
                seen.append(command.ownerID)
            }
        }
        return seen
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

    private func statusCard(_ status: StatusContribution) -> some View {
        let owner = ownerName(status.ownerID)
        return VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
            Text(owner)
                .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
            if !status.text.isEmpty && status.text != status.indicator {
                Text(status.text)
                    .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE, weight: .medium))
                    .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
                    .lineLimit(1)
            }
            if !status.indicator.isEmpty {
                Text(status.indicator)
                    .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(status.level.usesAccent ? FluidTheme.ColorPalette.ACCENT : .white.opacity(FluidTheme.Chrome.FACE_CARD_TITLE_OPACITY))
                    .lineLimit(1)
            }
            StatusDetailView(status: status)
        }
        .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
    }

    @ViewBuilder
    private func commandBlock(ownerID: String) -> some View {
        let commands = kernel.commands.filter { $0.ownerID == ownerID }
        if !commands.isEmpty {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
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
            .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
            .frame(maxWidth: .infinity, alignment: .leading)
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
            }
            if let shownID, panels.contains(where: { $0.id == shownID }) {
                PanelContentView(kernel: kernel, panelID: shownID)
                    .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private func resultBlock(ownerID: String) -> some View {
        if let commandID = kernel.activeResultCommandID,
           kernel.commands.first(where: { $0.id == commandID })?.ownerID == ownerID {
            let items = kernel.items(for: commandID)
            if !kernel.lastResultMessage.isEmpty || !items.isEmpty {
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    if !kernel.lastResultTitle.isEmpty {
                        Text(kernel.lastResultTitle)
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_CAPTION_FONT_SIZE))
                            .foregroundStyle(.white.opacity(FluidTheme.Chrome.FACE_CARD_CAPTION_OPACITY))
                    }
                    if !kernel.lastResultMessage.isEmpty {
                        Text(kernel.lastResultMessage)
                            .font(.system(size: FluidTheme.Chrome.FACE_CARD_TITLE_FONT_SIZE))
                            .foregroundStyle(kernel.lastResultIsFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                            .lineLimit(2)
                    }
                    ForEach(items) { item in
                        ResultItemRow(item: item)
                    }
                }
                .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
                .frame(maxWidth: .infinity, alignment: .leading)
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
        if let failure = context.failure, !failure.isEmpty {
            finderTargetLine = failure
            return
        }
        guard context.paths.count == 1, let path = context.paths.first else {
            finderTargetLine = context.paths.isEmpty
                ? "访达里没有选中的项目"
                : "访达里选中了 \(context.paths.count) 项。这三条都只要一项"
            return
        }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        let selected = Self.displayPath(path)
        let terminalTarget = exists && !isDirectory.boolValue
            ? Self.displayPath(URL(fileURLWithPath: path).deletingLastPathComponent().path)
            : selected
        finderTargetLine = "终端打开 \(terminalTarget)，编辑器打开 \(selected)"
    }

    private static func displayPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        let prefix = home + "/"
        if path.hasPrefix(prefix) {
            return "~/" + path.dropFirst(prefix.count)
        }
        return path
    }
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

    var body: some View {
        HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
            Image(systemName: status.systemImage)
                .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                .foregroundStyle(status.level.usesAccent ? FluidTheme.ColorPalette.ACCENT : .white)
            if !status.indicator.isEmpty {
                Text(status.indicator)
                    .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
    }
}

private struct StatusDetailView: View {
    let status: StatusContribution

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            if !status.samples.isEmpty {
                StatusSparkline(samples: status.samples, warning: status.level.usesAccent)
                    .frame(height: FluidTheme.Dimension.LAUNCHER_CARD_MAX_HEIGHT)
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

private struct StatusSparkline: View {
    let samples: [Double]
    let warning: Bool

    var body: some View {
        GeometryReader { proxy in
            Path { path in
                guard samples.count > 1 else { return }
                let width = proxy.size.width
                let height = proxy.size.height
                let step = width / CGFloat(samples.count - 1)
                for (index, sample) in samples.enumerated() {
                    let x = CGFloat(index) * step
                    let y = height - CGFloat(min(max(sample, 0), 1)) * height
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(warning ? FluidTheme.ColorPalette.ACCENT : .white, lineWidth: 1.5)
        }
    }
}
