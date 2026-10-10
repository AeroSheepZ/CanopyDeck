import AppKit
import SwiftUI

/// 刘海外壳看到的实况。状态来自内核登记表，不再读子进程快照。
@MainActor
final class PluginLiveSurface: IslandSurface {
    private let kernel: Kernel

    init(kernel: Kernel? = nil) {
        self.kernel = kernel ?? .shared
    }

    var displayName: String { "实况" }

    var preferredExpandedSize: CGSize {
        CGSize(
            width: FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT
        )
    }

    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        guard let status = selectedStatus else { return nil }
        return AnyView(wingIdentity(icon: status.systemImage, name: ownerName(of: status)))
    }

    func expandedTrailingView(context: IslandSurfaceContext) -> AnyView? {
        guard let status = selectedStatus else { return nil }
        let commands = kernel.commands.filter { $0.ownerID == status.ownerID }
        guard !commands.isEmpty else { return nil }
        return AnyView(CommandWing(commands: commands, kernel: kernel))
    }

    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        AnyView(StatusShelfView(kernel: kernel))
    }

    func compactLeadingView() -> AnyView? {
        guard let status = kernel.assignedStatuses().leading else { return nil }
        return AnyView(StatusLineView(status: status))
    }

    func compactTrailingView() -> AnyView? {
        let statuses = compactTrailingStatuses()
        guard !statuses.isEmpty else { return nil }
        return AnyView(
            HStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(statuses) { status in
                    StatusLineView(status: status)
                }
            }
        )
    }

    var hasCompactLeadingContent: Bool {
        kernel.assignedStatuses().leading != nil
    }

    var hasCompactTrailingContent: Bool {
        !compactTrailingStatuses().isEmpty
    }

    private var selectedStatus: StatusContribution? {
        if let id = kernel.selectedStatusID, let status = kernel.status(id: id) {
            return status
        }
        return kernel.statuses.first
    }

    private func ownerName(of status: StatusContribution) -> String {
        kernel.plugins.first { $0.id == status.ownerID }?.displayName ?? status.text
    }

    /// 左耳翼那一条之外的状态。指定了右耳翼时把它排在前面，数量上限见 `INDICATOR_MAX_VISIBLE_COUNT`。
    private func compactTrailingStatuses() -> [StatusContribution] {
        let assigned = kernel.assignedStatuses()
        let leadingID = assigned.leading?.id
        var rest = kernel.statuses.filter { $0.id != leadingID }
        if let preferred = assigned.trailing?.id,
           let index = rest.firstIndex(where: { $0.id == preferred }) {
            let item = rest.remove(at: index)
            rest.insert(item, at: 0)
        }
        return Array(rest.prefix(FluidTheme.Chrome.INDICATOR_MAX_VISIBLE_COUNT))
    }

    private func wingIdentity(icon: String, name: String) -> some View {
        HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
            Image(systemName: icon)
                .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                .foregroundColor(.white.opacity(FluidTheme.Chrome.PLUGIN_ICON_OPACITY))
            Text(name)
                .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE)
        }
    }
}

private struct CommandWing: View {
    let commands: [CommandContribution]
    var kernel: Kernel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: FluidTheme.Chrome.TRAILING_WING_SPACING) {
                ForEach(commands) { command in
                    Button {
                        let id = command.id
                        Task { await kernel.performCommand(id) }
                    } label: {
                        Image(systemName: command.systemImage)
                            .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                            .foregroundColor(.white.opacity(FluidTheme.Chrome.SWITCH_ICON_OPACITY))
                            .padding(FluidTheme.Chrome.SWITCH_ICON_PADDING)
                            .background(Color.white.opacity(FluidTheme.Chrome.SWITCH_ICON_BACKGROUND_OPACITY))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(command.title)
                }
            }
        }
    }
}

private struct StatusLineView: View {
    let status: StatusContribution

    var body: some View {
        HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
            Image(systemName: status.systemImage)
                .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                .foregroundStyle(status.isWarning ? FluidTheme.ColorPalette.ACCENT : .white)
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

private struct StatusShelfView: View {
    var kernel: Kernel
    @State private var selectedPanelID: String?

    private var selected: StatusContribution? {
        if let id = kernel.selectedStatusID, let status = kernel.status(id: id) {
            return status
        }
        return kernel.statuses.first
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                if let selected {
                    statusCard(selected)
                    if kernel.statuses.count > 1 {
                        statusSwitcher(excluding: selected.id)
                    }
                    panelBlock(ownerID: selected.ownerID)
                } else {
                    Text("没有正在登记的状态")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                }
                resultBlock
            }
            .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func statusCard(_ status: StatusContribution) -> some View {
        let owner = kernel.plugins.first { $0.id == status.ownerID }?.displayName ?? status.text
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
                    .foregroundStyle(status.isWarning ? FluidTheme.ColorPalette.ACCENT : .white.opacity(FluidTheme.Chrome.FACE_CARD_TITLE_OPACITY))
                    .lineLimit(1)
            }
            StatusDetailView(status: status)
        }
        .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
    }

    private func statusSwitcher(excluding selectedID: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: FluidTheme.Chrome.FACE_CARD_SPACING) {
                ForEach(kernel.statuses.filter { $0.id != selectedID }) { status in
                    Button {
                        kernel.selectedStatusID = status.id
                    } label: {
                        StatusLineView(status: status)
                            .padding(.horizontal, FluidTheme.Chrome.WING_STATUS_HORIZONTAL_PADDING)
                            .padding(.vertical, FluidTheme.Chrome.WING_STATUS_VERTICAL_PADDING)
                            .background(Color.white.opacity(FluidTheme.Chrome.WING_STATUS_BACKGROUND_OPACITY))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func panelBlock(ownerID: String) -> some View {
        let panels = kernel.panels.filter { $0.ownerID == ownerID }
        if !panels.isEmpty {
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
                                selectedPanelID == panel.id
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
            if let selectedPanelID, panels.contains(where: { $0.id == selectedPanelID }) {
                PanelContentView(kernel: kernel, panelID: selectedPanelID)
                    .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var resultBlock: some View {
        if let commandID = kernel.activeResultCommandID {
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
                        ResultPreview(item: item)
                    }
                }
                .padding(FluidTheme.Chrome.FACE_CARD_PADDING)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
                .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
            }
        }
    }
}

private struct StatusDetailView: View {
    let status: StatusContribution

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            if !status.samples.isEmpty {
                StatusSparkline(samples: status.samples, warning: status.isWarning)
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

private struct ResultPreview: View {
    let item: ResultItem

    var body: some View {
        HStack(alignment: .top, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            if let path = item.imagePath, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: FluidTheme.Dimension.LAUNCHER_CARD_MAX_HEIGHT)
            }
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(item.title)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !item.subtitle.isEmpty, item.subtitle != item.title {
                    Text(item.subtitle)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        .lineLimit(1)
                }
            }
        }
    }
}
