import AppKit
import SwiftUI

/// 刘海外壳看到的实况。状态来自内核登记表，展开主槽与菜单栏甲板是同一块内容。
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
            height: FluidTheme.Dimension.DECK_PAGE_HEIGHT
        )
    }

    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        guard let ownerID = kernel.resolvedOwnerID() else { return nil }
        let name = kernel.plugins.first { $0.id == ownerID }?.displayName ?? ownerID
        let icon = kernel.statuses.first { $0.ownerID == ownerID }?.systemImage
            ?? kernel.commands.first { $0.ownerID == ownerID }?.systemImage
            ?? "circle"
        return AnyView(wingIdentity(icon: icon, name: name))
    }

    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        AnyView(DeckPageView(kernel: kernel))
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
