import SwiftUI

/// 一行轻提示的内容。只供当前被切到轻提示面板的那块屏读取。
struct PluginToastModel: Equatable {
    let iconSystemName: String
    let title: String
    let message: String
    let isFailure: Bool
}

extension IslandSurfaceID {
    /// 轻提示通道。标识由该面板自己声明。
    public static let pluginToast = IslandSurfaceID("com.canopydeck.surface.plugin-toast")
}

/// 命令轻提示的插槽填充者。画幅固定。
public final class PluginToastSurface: IslandSurface {
    static var current: PluginToastModel?

    public init() {}

    public var displayName: String { String(localized: "提示", bundle: .module) }

    public var preferredExpandedSize: CGSize {
        CGSize(
            width: FluidTheme.Dimension.TOAST_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.TOAST_EXPANDED_HEIGHT
        )
    }

    public func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        guard let toast = Self.current else { return nil }
        return AnyView(
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: toast.iconSystemName)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary.opacity(FluidTheme.Chrome.PLUGIN_ICON_OPACITY))
                Text(toast.title)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE)
            }
        )
    }

    public func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        guard let toast = Self.current else {
            return AnyView(EmptyView())
        }
        return AnyView(
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                if toast.isFailure {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                        .foregroundColor(FluidTheme.ColorPalette.ACCENT)
                }
                Text(toast.message)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        )
    }
}
