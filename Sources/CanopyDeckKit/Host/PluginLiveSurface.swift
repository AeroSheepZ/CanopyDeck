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
        if let plugin = pluginRegistry.openedPlugin,
           plugin.currentSnapshot?.mainContent != nil,
           let size = plugin.descriptor?.preferredExpandedSize {
            return CGSize(width: size.width, height: size.height)
        }
        return CGSize(
            width: FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT
        )
    }
    
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        if let plugin = pluginRegistry.openedPlugin {
            let icon = plugin.manifest?.iconSystemName ?? "cube.fill"
            let name = plugin.manifest?.name ?? plugin.id
            return AnyView(wingIdentity(icon: icon, name: name))
        }
        return AnyView(wingIdentity(icon: "magnifyingglass", name: "Canopy"))
    }
    
    func expandedTrailingView(context: IslandSurfaceContext) -> AnyView? {
        if pluginRegistry.isPresentingPushedPage {
            return AnyView(mainPageBackButton)
        }
        guard let plugin = pluginRegistry.openedPlugin else { return nil }
        let commands = (plugin.descriptor?.commands ?? []).map { (plugin, $0) }
        return AnyView(
            HStack(spacing: FluidTheme.Chrome.SWITCH_ICON_PADDING) {
                launcherBackButton
                if !commands.isEmpty {
                    PluginCommandsView(commands: commands, pluginRegistry: pluginRegistry)
                }
            }
        )
    }
    
    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        if let plugin = pluginRegistry.openedPlugin {
            if let content = openedPluginContent(plugin) {
                return AnyView(
                    PluginContentView(content: content) { [pluginRegistry] actionID in
                        pluginRegistry.performAction(actionID: actionID)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                )
            }
            return AnyView(PluginHomeView(plugin: plugin, pluginRegistry: pluginRegistry))
        }
        return AnyView(
            LauncherView(
                pluginRegistry: pluginRegistry,
                switchableSurfaces: context.switchableSurfaces,
                showSurface: context.showSurface
            )
        )
    }

    /// 紧凑态左耳翼：优先级最高的一条指示器
    func compactLeadingView() -> AnyView? {
        guard let first = pluginRegistry.indicatorsByPriority.first else { return nil }
        return AnyView(PluginIndicatorView(content: first))
    }

    /// 紧凑态右耳翼：其余指示器，放不下的截断
    func compactTrailingView() -> AnyView? {
        let indicators = pluginRegistry.indicatorsByPriority
        guard indicators.count > 1 else { return nil }
        let trailingIndicators = Array(
            indicators.dropFirst().prefix(FluidTheme.Chrome.INDICATOR_MAX_VISIBLE_COUNT)
        )
        return AnyView(
            HStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(Array(trailingIndicators.enumerated()), id: \.offset) { _, indicator in
                    PluginIndicatorView(content: indicator)
                }
            }
        )
    }

    /// 与 `compactLeadingView()` 同源：有任意一条指示器，左侧就有内容
    var hasCompactLeadingContent: Bool {
        pluginRegistry.hasActiveIndicators
    }

    /// 与 `compactTrailingView()` 同源：至少两条才占用右侧
    var hasCompactTrailingContent: Bool {
        pluginRegistry.indicatorsByPriority.count > 1
    }

    /// 打开中的插件要画的主槽。返回栈优先；否则用它自己发布的主槽。不用别的插件的实况
    private func openedPluginContent(_ plugin: PluginProcessInstance) -> PluginContent? {
        if pluginRegistry.isPresentingPushedPage {
            return pluginRegistry.presentedMainContent
        }
        return plugin.currentSnapshot?.mainContent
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
    
    private var mainPageBackButton: some View {
        wingIconButton(systemName: "chevron.backward.circle.fill", label: "返回上一页") {
            self.pluginRegistry.popMainPage()
        }
    }

    private var launcherBackButton: some View {
        wingIconButton(systemName: "magnifyingglass", label: "返回启动器") {
            self.pluginRegistry.closePlugin()
        }
    }

    private func wingIconButton(
        systemName: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                .foregroundColor(.white.opacity(FluidTheme.Chrome.SWITCH_ICON_OPACITY))
                .padding(FluidTheme.Chrome.SWITCH_ICON_PADDING)
                .background(Color.white.opacity(FluidTheme.Chrome.SWITCH_ICON_BACKGROUND_OPACITY))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 紧凑态耳翼上的一条指示器。只返回固有尺寸，槽内贴边由宿主统一施加。
private struct PluginIndicatorView: View {
    let content: PluginIndicatorContent

    var body: some View {
        HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
            if let icon = content.iconSystemName {
                Image(systemName: icon)
                    .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(.white)
            }
            if let text = content.text {
                Text(text)
                    .font(.system(size: FluidTheme.Chrome.FACE_STATUS_TEXT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
    }
}

/// 启动器里的一组键帽。样式与设置页键帽同一套度量。
private struct LauncherKeycaps: View {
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

private struct LauncherCommandRow: Identifiable {
    let plugin: PluginProcessInstance
    let command: PluginCommand
    var id: String { "\(plugin.id)/\(command.id)" }
}

/// 启动器。一行是一条命令，副标题是插件名
private struct LauncherView: View {
    let pluginRegistry: PluginRegistry
    let switchableSurfaces: [IslandSwitchDescriptor]
    let showSurface: (IslandSurfaceID) -> Void
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            searchField
            commandList
        }
        .padding(.horizontal, FluidTheme.Dimension.EXPANDED_HORIZONTAL_PADDING)
        .padding(.bottom, FluidTheme.Dimension.EXPANDED_BOTTOM_PADDING)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: pluginRegistry.launcherFocusGeneration) { _, _ in
            fieldFocused = pluginRegistry.launcherFieldArmed
        }
    }

    private var searchField: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            searchInput
            if !pluginRegistry.launcherShortcutSymbols.isEmpty {
                LauncherKeycaps(symbols: pluginRegistry.launcherShortcutSymbols)
            }
        }
        .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
    }

    @ViewBuilder
    private var searchInput: some View {
        if pluginRegistry.launcherFieldArmed {
            TextField(
                "搜索命令",
                text: Binding(
                    get: { pluginRegistry.launcherQuery },
                    set: { pluginRegistry.launcherQuery = $0 }
                )
            )
            .textFieldStyle(.plain)
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
            .foregroundStyle(.white)
            .focused($fieldFocused)
            .onAppear { fieldFocused = true }
            .onSubmit { pluginRegistry.runLauncherSelection() }
        } else {
            Button {
                pluginRegistry.armLauncherField()
            } label: {
                Text(pluginRegistry.launcherQuery.isEmpty ? "搜索命令" : pluginRegistry.launcherQuery)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var commandList: some View {
        if pluginRegistry.enabledPlugins.isEmpty {
            DisabledPluginsPlaceholder(
                switchableSurfaces: switchableSurfaces,
                showSurface: showSurface,
                hasInstalledPlugins: !pluginRegistry.xpcPlugins.isEmpty
            )
        } else if pluginRegistry.launcherQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    && pluginRegistry.matchingLauncherCommands().isEmpty {
            Text("没有匹配的命令")
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
                    if pluginRegistry.launcherQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack(alignment: .top, spacing: FluidTheme.Panel.SECTION_GAP) {
                            ForEach(pluginRegistry.residentPlugins()) { plugin in
                                launcherCard(plugin)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                        ForEach(launcherRows) { row in
                            launcherRow(plugin: row.plugin, command: row.command)
                        }
                    }
                }
            }
        }
    }

    private func launcherCard(_ plugin: PluginProcessInstance) -> some View {
        Button {
            pluginRegistry.openPlugin(plugin.id)
        } label: {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                    Image(systemName: plugin.manifest?.iconSystemName ?? "square.dashed")
                        .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(.white.opacity(FluidTheme.Chrome.PLUGIN_ICON_OPACITY))
                    Text(plugin.manifest?.name ?? plugin.id)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if let content = plugin.currentSnapshot?.launcherContent {
                    PluginContentView(content: content)
                } else {
                    Text("正在读取")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
            }
            .padding(FluidTheme.Panel.CARD_PADDING)
            .frame(maxWidth: .infinity, maxHeight: FluidTheme.Dimension.LAUNCHER_CARD_MAX_HEIGHT, alignment: .topLeading)
            .background(
                Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY),
                in: RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
            )
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var launcherRows: [LauncherCommandRow] {
        pluginRegistry.matchingLauncherCommands().map {
            LauncherCommandRow(plugin: $0.0, command: $0.1)
        }
    }

    private func launcherRow(plugin: PluginProcessInstance, command: PluginCommand) -> some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Button {
                pluginRegistry.triggerCommand(pluginID: plugin.id, command: command)
            } label: {
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    Image(systemName: command.iconSystemName)
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Panel.ACCENT_COLOR)
                    VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                        Text(command.name)
                            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                            .lineLimit(1)
                        Text(commandSubtitle(plugin: plugin, command: command))
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let shortcut = pluginRegistry.effectiveShortcut(pluginID: plugin.id, command: command),
               let symbols = GlobalHotKey(shortcut: shortcut)?.keycapSymbols, !symbols.isEmpty {
                LauncherKeycaps(symbols: symbols)
            }
            Button {
                pluginRegistry.openPlugin(plugin.id)
            } label: {
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(.white.opacity(FluidTheme.Chrome.SWITCH_ICON_OPACITY))
                    .padding(FluidTheme.Chrome.SWITCH_ICON_PADDING)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开 \(plugin.manifest?.name ?? plugin.id)")
        }
        .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
    }

    private func commandSubtitle(plugin: PluginProcessInstance, command: PluginCommand) -> String {
        let pluginName = plugin.manifest?.name ?? plugin.id
        if command.description.isEmpty {
            return pluginName
        }
        return "\(pluginName) · \(command.description)"
    }
}

/// 没有发布主槽的插件，由宿主按命令清单画一页
private struct PluginHomeView: View {
    let plugin: PluginProcessInstance
    let pluginRegistry: PluginRegistry

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            if let message = pluginRegistry.lastCommandMessages[plugin.id], !message.isEmpty {
                Text(message)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                    .lineLimit(2)
            }
            let commands = plugin.descriptor?.commands ?? []
            if commands.isEmpty {
                Text("未声明命令")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                        ForEach(commands) { command in
                            Button {
                                pluginRegistry.triggerCommand(pluginID: plugin.id, command: command)
                            } label: {
                                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                                    Text(command.name)
                                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    if !command.description.isEmpty {
                                        Text(command.description)
                                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, FluidTheme.Dimension.EXPANDED_HORIZONTAL_PADDING)
        .padding(.bottom, FluidTheme.Dimension.EXPANDED_BOTTOM_PADDING)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
