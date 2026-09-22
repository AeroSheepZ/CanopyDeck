import SwiftUI
import CanopyDeckKit

public extension IslandSurfaceID {
    /// 灵动岛内嵌设置面板
    ///
    /// 面板标识由面板自身所在模块声明：支持层只认标识不认身份，因而无需知道「设置」这一概念。
    static let settings = IslandSurfaceID("com.canopydeck.surface.settings")
}

/// 灵动岛内嵌设置面板的插槽填充适配器
///
/// 设置面板与插件实况**同构**：同样经 `IslandSurface` 契约接入左右耳翼槽与主槽位，宿主呈现层
/// （`IslandHostView` / `IslandHostingView` / `IslandWindowCoordinator`）对它一无所知。
/// 新增任何面板都沿用同一路径，无需改动任何一行呈现代码。
@MainActor
final class SettingsIslandSurface: IslandSwitchableSurface {
    var displayName: String { "偏好设置" }
    
    /// 右侧耳翼切换按钮图标（宿主据此自动注入入口，本面板不参与按钮绘制）
    var switchIconSystemName: String { "gearshape" }
    
    var preferredExpandedSize: CGSize {
        return CGSize(
            width: FluidTheme.Dimension.SETTINGS_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.SETTINGS_EXPANDED_HEIGHT
        )
    }
    
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        // 返回按钮置于左耳翼：跳回插件实况通道。通道身份由支持层声明，本面板无需认识其他面板
        return AnyView(
            Button {
                context.showSurface(.pluginLive)
            } label: {
                HStack(spacing: FluidTheme.Chrome.NAV_ICON_TEXT_SPACING) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: FluidTheme.Chrome.NAV_FONT_SIZE, weight: .semibold))
                    Text("返回")
                        .font(.system(size: FluidTheme.Chrome.NAV_FONT_SIZE, weight: .medium))
                }
                .foregroundColor(.white.opacity(FluidTheme.Chrome.NAV_TEXT_OPACITY))
                .padding(.horizontal, FluidTheme.Chrome.NAV_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Chrome.NAV_VERTICAL_PADDING)
                .background(Color.white.opacity(FluidTheme.Chrome.NAV_BACKGROUND_OPACITY))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            // 撑满耳翼槽并贴住岛体可见左边缘：留白集中到靠刘海一侧，不在两侧各摊一块浪费空间。
            // 需要一致的是槽位到两侧的各 WING_CONTENT_PADDING 留白，而非内容到两侧的距离。
            .frame(maxWidth: .infinity, alignment: .leading)
        )
    }
    
    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        return AnyView(
            SettingsPanelView(displayID: context.displayID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
    }
}
