import SwiftUI
import CanopyPluginSPI

/// 插件实况通道的插槽填充适配器
///
/// 把 PluginRegistry 的激活仲裁结果与 XPC 动态数据包适配为通用插槽契约。
/// 具体面板身份（设置面板等）在此同样不可见：空态引导仅依据宿主注入的可切换面板描述构建跳转。
@MainActor
final class PluginLiveSurface: IslandSurface {
    private let pluginRegistry: PluginRegistry
    
    /// 依赖注入构造器（nil 时取全局单例，测试可注入隔离替身）
    init(pluginRegistry: PluginRegistry? = nil) {
        self.pluginRegistry = pluginRegistry ?? .shared
    }
    
    var displayName: String { "实况" }
    
    var preferredExpandedSize: CGSize {
        if let plugin = pluginRegistry.activePlugin, let size = plugin.descriptor?.preferredExpandedSize {
            return CGSize(width: size.width, height: size.height)
        }
        return CGSize(
            width: FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH,
            height: FluidTheme.Dimension.DEFAULT_EXTENDED_HEIGHT
        )
    }
    
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        guard let plugin = pluginRegistry.activePlugin else { return nil }
        let icon = plugin.manifest?.iconSystemName ?? "cube.fill"
        let name = plugin.manifest?.name ?? plugin.id
        return AnyView(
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
        )
    }
    
    func expandedTrailingView(context: IslandSurfaceContext) -> AnyView? {
        if pluginRegistry.isPresentingPushedPage {
            return AnyView(mainPageBackButton)
        }
        // 聚合所有已启用插件的命令清单（B4 决策：全量命令注入 + 溢出折叠）
        let allCommands = pluginRegistry.enabledPlugins.flatMap { plugin in
            (plugin.descriptor?.commands ?? []).map { (plugin, $0) }
        }
        
        guard !allCommands.isEmpty else { return nil }
        return AnyView(
            PluginCommandsView(commands: allCommands, pluginRegistry: pluginRegistry)
        )
    }
    
    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        if let content = pluginRegistry.presentedMainContent {
            return AnyView(
                PluginContentView(content: content) { [pluginRegistry] actionID in
                    pluginRegistry.performAction(actionID: actionID)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
        }
        
        let hasInstalled = !pluginRegistry.xpcPlugins.isEmpty
        return AnyView(
            DisabledPluginsPlaceholder(
                switchableSurfaces: context.switchableSurfaces,
                showSurface: context.showSurface,
                hasInstalledPlugins: hasInstalled
            )
        )
    }
    
    /// 紧凑态左耳翼内容（最高优先级指示器，docs 5.1）
    func compactLeadingView() -> AnyView? {
        let indicators = pluginRegistry.indicatorsByPriority
        guard let first = indicators.first else { return nil }
        return AnyView(PluginIndicatorView(content: first))
    }
    
    /// 紧凑态右耳翼内容（其余指示器按优先级堆叠，放不下的截断）
    func compactTrailingView() -> AnyView? {
        let indicators = pluginRegistry.indicatorsByPriority
        guard indicators.count > 1 else { return nil }
        let maxVisible = FluidTheme.Chrome.INDICATOR_MAX_VISIBLE_COUNT
        let trailingIndicators = Array(indicators.dropFirst().prefix(maxVisible))
        return AnyView(
            HStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(Array(trailingIndicators.enumerated()), id: \.offset) { _, indicator in
                    PluginIndicatorView(content: indicator)
                }
            }
        )
    }
    
    /// 轻量内容存在性判定：悬停/Hit-Test 热路径直接读注册表，不构建 AnyView
    /// （与 `compactLeadingView()` 同源：首个指示器存在即左侧有内容）
    var hasCompactLeadingContent: Bool {
        pluginRegistry.hasActiveIndicators
    }
    
    /// 轻量内容存在性判定：右侧需至少两个指示器才构成堆叠内容（与 `compactTrailingView()` 同源）
    var hasCompactTrailingContent: Bool {
        pluginRegistry.indicatorsByPriority.count > 1
    }
    
    private var mainPageBackButton: some View {
        Button {
            self.pluginRegistry.popMainPage()
        } label: {
            Image(systemName: "chevron.backward.circle.fill")
                .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                .foregroundColor(.white.opacity(FluidTheme.Chrome.SWITCH_ICON_OPACITY))
                .padding(FluidTheme.Chrome.SWITCH_ICON_PADDING)
                .background(Color.white.opacity(FluidTheme.Chrome.SWITCH_ICON_BACKGROUND_OPACITY))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("返回")
    }
}

/// 紧凑态耳翼指示器复用组件（抽取复用，消除重复代码）
private struct PluginIndicatorView: View {
    let content: PluginIndicatorContent
    
    var body: some View {
        HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
            if let icon = content.iconSystemName {
                Image(systemName: icon)
                    .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundColor(.white)
            }
            if let text = content.text {
                Text(text)
                    .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
                    .foregroundColor(.white)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
    }
}

/// 展开态右耳翼里的一条命令。标识带上插件 ID，避免不同插件的同名命令叠在同一格。
private struct PluginCommandEntry: Identifiable {
    let instance: PluginProcessInstance
    let command: PluginCommand
    var id: String { "\(instance.id)/\(command.id)" }
}

/// 展开态右耳翼命令入口组。放得下的排成一排，放不下的收进溢出菜单。
private struct PluginCommandsView: View {
    let commands: [(PluginProcessInstance, PluginCommand)]
    let pluginRegistry: PluginRegistry

    private var entries: [PluginCommandEntry] {
        commands.map { PluginCommandEntry(instance: $0.0, command: $0.1) }
    }

    var body: some View {
        let limit = FluidTheme.Chrome.INDICATOR_MAX_VISIBLE_COUNT
        ViewThatFits(in: .horizontal) {
            commandRow(visibleCount: limit)
            commandRow(visibleCount: 1)
            commandRow(visibleCount: 0)
        }
    }

    private func commandRow(visibleCount: Int) -> some View {
        let visibleCommands = Array(entries.prefix(visibleCount))
        let overflowCommands = Array(entries.dropFirst(visibleCount))
        return HStack(spacing: FluidTheme.Chrome.SWITCH_ICON_PADDING) {
            ForEach(visibleCommands) { entry in
                commandButton(entry)
            }
            if !overflowCommands.isEmpty {
                overflowMenu(overflowCommands)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func commandButton(_ entry: PluginCommandEntry) -> some View {
        Button {
            pluginRegistry.triggerCommand(pluginID: entry.instance.id, command: entry.command)
        } label: {
            commandIcon(entry.command.iconSystemName)
        }
        .buttonStyle(.plain)
        .help(entry.command.name)
    }

    private func overflowMenu(_ overflowCommands: [PluginCommandEntry]) -> some View {
        Menu {
            ForEach(overflowCommands) { entry in
                Button {
                    pluginRegistry.triggerCommand(pluginID: entry.instance.id, command: entry.command)
                } label: {
                    Label(entry.command.name, systemImage: entry.command.iconSystemName)
                }
            }
        } label: {
            commandIcon("ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func commandIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
            .foregroundColor(.white.opacity(FluidTheme.Chrome.SWITCH_ICON_OPACITY))
            .frame(
                width: FluidTheme.Chrome.INDICATOR_ICON_SIZE,
                height: FluidTheme.Chrome.INDICATOR_ICON_SIZE
            )
            .background(Color.white.opacity(FluidTheme.Chrome.SWITCH_ICON_BACKGROUND_OPACITY))
            .clipShape(Circle())
    }
}

/// 展开态空态引导（区分无插件安装与全停用场景，8.2 决策）
private struct DisabledPluginsPlaceholder: View {
    let switchableSurfaces: [IslandSwitchDescriptor]
    let showSurface: (IslandSurfaceID) -> Void
    let hasInstalledPlugins: Bool
    
    var body: some View {
        VStack(spacing: FluidTheme.Panel.PLACEHOLDER_ICON_TEXT_SPACING) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: FluidTheme.Panel.PLACEHOLDER_ICON_FONT_SIZE))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
            Text(hasInstalledPlugins ? "所有插件均已停用" : "暂未安装任何插件")
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
            
            if hasInstalledPlugins, let target = switchableSurfaces.first {
                Button("前往\(target.name)启用") {
                    showSurface(target.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
                .clipShape(Capsule())
                .contentShape(Capsule())
            } else if !hasInstalledPlugins {
                Text("将插件放入用户插件目录")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
