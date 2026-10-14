import AppKit
import CanopyToolWire
import SwiftUI

/// 实况甲板。刘海展开主槽和菜单栏窗口画的是同一块内容。
public struct DeckContentView: View {
    var kernel: Kernel
    /// 为真时，唯一插件的名字写在卡片上；有多个插件时写在切换芯片上。
    var showsOwnerName: Bool
    @State private var selectedPanelID: String?
    @State private var finderTargetLine = ""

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
                            title: chipTitle(for: status),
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

    private func statusCard(_ status: StatusContribution) -> some View {
        let owner = ownerName(status.ownerID)
        let switcherVisible = kernel.statuses.count + commandOnlyOwners.count > 1
        let showName = showsOwnerName && !switcherVisible
        return VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_ITEM_SPACING) {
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
