import SwiftUI

extension IslandSurfaceID {
    /// 拖放暂存架。只在刘海开着、并且这块屏有物理刘海时由主槽展开。
    public static let shelf = IslandSurfaceID("com.canopydeck.surface.shelf")
}

/// 刘海主槽里的暂存架。不另开命令面板。
public final class ShelfNotchSurface: IslandSurface {
    public init() {}

    public var preferredExpandedSize: CGSize {
        CGSize(
            width: FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.DECK_PAGE_HEIGHT
        )
    }

    public func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        AnyView(
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary.opacity(FluidTheme.Chrome.PLUGIN_ICON_OPACITY))
                Text("暂存架", bundle: .module)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
            }
        )
    }

    public func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        AnyView(ShelfPage())
    }
}
