import AppKit
import CanopyToolWire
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
            ?? kernel.panels.first { $0.ownerID == ownerID }?.systemImage
            ?? kernel.commands.first { $0.ownerID == ownerID }?.systemImage
            ?? "circle"
        return AnyView(wingIdentity(icon: icon, name: name))
    }

    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        AnyView(DeckPageView(kernel: kernel))
    }

    func compactLeadingView() -> AnyView? {
        guard let status = kernel.leadingStatus() else { return nil }
        return AnyView(StatusLineView(status: status))
    }

    func expandedTrailingView(context _: IslandSurfaceContext) -> AnyView? {
        nil
    }

    func compactTrailingView() -> AnyView? {
        let statuses = alertStatuses()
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
        kernel.leadingStatus() != nil
    }

    var hasCompactTrailingContent: Bool {
        !alertStatuses().isEmpty
    }

    /// 右耳翼只留真正的提醒。只提醒的内容预览走提示卡片，不占耳翼。
    private func alertStatuses() -> [StatusContribution] {
        let leadingID = kernel.leadingStatus()?.id
        let ranked = kernel.statuses.enumerated().filter { _, status in
            status.id != leadingID && status.level.raisesAlert && !status.alertOnly
        }.sorted { lhs, rhs in
            let leftRank = lhs.element.level.alertRank
            let rightRank = rhs.element.level.alertRank
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs.offset < rhs.offset
        }
        return ranked.prefix(FluidTheme.Chrome.INDICATOR_MAX_VISIBLE_COUNT).map(\.element)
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
