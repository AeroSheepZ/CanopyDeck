import SwiftUI

/// 插件实况通道的插槽填充适配器
///
/// 把 PluginRegistry 的激活仲裁结果适配为通用插槽契约，是支持层内唯一认识「插件」这一概念的地方。
/// 具体面板身份（设置面板等）在此同样不可见：空态引导仅依据宿主注入的可切换面板描述构建跳转。
@MainActor
final class PluginLiveSurface: IslandSurface {
    private let pluginRegistry: PluginRegistry
    
    /// 依赖注入构造器（nil 时取全局单例，测试可注入隔离替身）
    ///
    /// 本适配器不持有偏好仓储：紧凑态耳翼是否延伸由 `IslandLayoutEngine.layout` 唯一定夺
    /// （收拢时耳翼槽位根本不构建），在此再读一次偏好即制造同一事实的第二处判定。
    init(pluginRegistry: PluginRegistry? = nil) {
        self.pluginRegistry = pluginRegistry ?? .shared
    }
    
    var displayName: String { "实况" }
    
    var preferredExpandedSize: CGSize {
        pluginRegistry.activePlugin?.preferredExpandedSize ?? CGSize(
            width: FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH,
            height: FluidTheme.Dimension.DEFAULT_EXTENDED_HEIGHT
        )
    }
    
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        guard let plugin = pluginRegistry.activePlugin else {
            // 全部插件被停用时左耳翼保持空白：指引职责由主槽位空态卡片承担，绝不伪造兜底面孔
            return nil
        }
        
        if let customLeading = plugin.expandedLeadingView() {
            // 展开态耳翼宽度由展开画幅推导，插件名称长度不可预知：
            // 统一由支持层施加单行等比缩放兜住溢出，杜绝尾部硬截断。
            //
            // 槽内排布（撑满 + 贴可见外沿）由支持层唯一定夺：插件只提供固有尺寸内容，
            // 不得自行声明对齐或撑满宽度，否则内层会先吃掉整个槽位、外层设置形同虚设。
            // 撑满而非居中：耳翼空间宝贵，内容须占满槽位，把留白集中到靠刘海一侧，
            // 而不是在两侧各摊一大块 —— 后者才是真正的浪费空间。
            return AnyView(
                customLeading
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE)
                    .frame(maxWidth: .infinity, alignment: .leading)
            )
        }
        
        return AnyView(
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: plugin.manifest.iconSystemName)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundColor(.white.opacity(FluidTheme.Chrome.PLUGIN_ICON_OPACITY))
                Text(plugin.manifest.name)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        )
    }
    
    func expandedTrailingView(context: IslandSurfaceContext) -> AnyView? {
        guard let plugin = pluginRegistry.activePlugin,
              let customTrailing = plugin.expandedTrailingView() else {
            return nil
        }
        // 同左耳翼：插件自定义内容长度不可预知，统一施加单行等比缩放兜住溢出。
        // 撑满宽度是**刻意**的：右耳翼槽由「插件内容 + 宿主注入的切换按钮」共同占满，
        // 插件内容吸收剩余空间、把切换按钮顶到最外端，耳翼空间才没有被浪费。
        return AnyView(
            customTrailing
                .lineLimit(1)
                .minimumScaleFactor(FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE)
                .frame(maxWidth: .infinity, alignment: .trailing)
        )
    }
    
    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        guard let plugin = pluginRegistry.activePlugin else {
            return AnyView(DisabledPluginsPlaceholder(switchableSurfaces: context.switchableSurfaces,
                                                      showSurface: context.showSurface))
        }
        return AnyView(
            plugin.expandedView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
    }
    
    /// 紧凑态左耳翼内容
    ///
    /// 是否呈现由布局唯一裁决：耳翼收拢时槽位宽度归零、根本不构建（`IslandHostView` 仅构建
    /// `width > 0` 的槽位），因此本处**不得**再对同一事实作第二处判定。
    func compactLeadingView() -> AnyView? {
        guard let plugin = pluginRegistry.activePlugin,
              let compactLeading = plugin.compactLeadingView() else {
            return nil
        }
        return AnyView(
            compactLeading
                .lineLimit(1)
                .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                // 同展开态：撑满槽位并贴可见外沿（左侧即 .leading），严禁居中浪费耳翼空间。
                // 纵向仍居中（maxHeight: .infinity）。
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        )
    }
    
    /// 紧凑态右耳翼内容（判定与左耳翼同源，见 `compactLeadingView`）
    func compactTrailingView() -> AnyView? {
        guard let plugin = pluginRegistry.activePlugin,
              let compactTrailing = plugin.compactTrailingView() else {
            return nil
        }
        return AnyView(
            compactTrailing
                .lineLimit(1)
                .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                // 同展开态：撑满槽位并贴可见外沿（右侧即 .trailing），严禁居中浪费耳翼空间。
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        )
    }
}

/// 全部插件被停用时的展开态空态引导
///
/// 跳转目标一律取自宿主注入的可切换面板描述，本视图不知道任何具体面板的身份；
/// 宿主未注册任何可切换面板时退化为纯文案引导，绝不伪造兜底面孔。
private struct DisabledPluginsPlaceholder: View {
    let switchableSurfaces: [IslandSwitchDescriptor]
    let showSurface: (IslandSurfaceID) -> Void
    
    var body: some View {
        VStack(spacing: FluidTheme.Panel.PLACEHOLDER_ICON_TEXT_SPACING) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: FluidTheme.Panel.PLACEHOLDER_ICON_FONT_SIZE))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
            Text("所有插件均已停用")
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
            
            if let target = switchableSurfaces.first {
                Button("前往\(target.name)") {
                    showSurface(target.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
                .clipShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
