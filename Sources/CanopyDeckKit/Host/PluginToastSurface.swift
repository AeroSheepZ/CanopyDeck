import SwiftUI
import CanopyPluginSPI

/// 一行轻提示的内容。只供当前被切到轻提示面板的那块屏读取。
struct PluginToastModel: Equatable {
    let iconSystemName: String
    let title: String
    let message: String
    let isFailure: Bool
}

extension IslandSurfaceID {
    /// 轻提示通道。标识由该面板自己声明，呈现层不认识它。
    public static let pluginToast = IslandSurfaceID("com.canopydeck.surface.plugin-toast")
}

/// 命令轻提示的插槽填充者。画幅固定，不跟着实况插件的展开尺寸走。
public final class PluginToastSurface: IslandSurface {
    private let pluginRegistry: PluginRegistry

    public init(pluginRegistry: PluginRegistry? = nil) {
        self.pluginRegistry = pluginRegistry ?? .shared
    }

    public var displayName: String { "提示" }

    public var preferredExpandedSize: CGSize {
        CGSize(
            width: FluidTheme.Dimension.TOAST_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.TOAST_EXPANDED_HEIGHT
        )
    }

    public func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        guard let toast = pluginRegistry.toastModel else { return nil }
        return AnyView(
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: toast.iconSystemName)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundColor(.white.opacity(FluidTheme.Chrome.PLUGIN_ICON_OPACITY))
                Text(toast.title)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE)
            }
        )
    }

    public func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        guard let toast = pluginRegistry.toastModel else {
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
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        )
    }
}
