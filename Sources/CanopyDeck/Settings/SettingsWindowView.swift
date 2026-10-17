import SwiftUI
import CanopyDeckKit

/// 独立设置窗口的尺寸。跟岛内面板的画幅无关。
enum SettingsWindowMetrics {
    static let WIDTH: CGFloat = 760
    static let HEIGHT: CGFloat = 520
    static let MIN_WIDTH: CGFloat = 640
    static let MIN_HEIGHT: CGFloat = 420
    static let SIDEBAR_MIN: CGFloat = 148
    static let SIDEBAR_IDEAL: CGFloat = 180
    static let SIDEBAR_MAX: CGFloat = 220
}

/// 设置窗口自己的侧栏项。插件的字段和快捷键不另开页，画在插件页里该插件下面。
private enum SettingsWindowPane: Hashable {
    case preferences
    case plugins
    case system
}

/// 恢复默认的两段式确认窗口时长（秒）。超时未确认自动解除。
private let RESET_CONFIRMATION_WINDOW_SECONDS: TimeInterval = 5.0

/// 菜单栏外壳的设置窗口。侧栏是偏好、插件和系统。插件自己的设置画在插件页里。
@MainActor
struct SettingsWindowView: View {
    @State private var selection: SettingsWindowPane = .preferences

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("偏好", systemImage: "slider.horizontal.3")
                    .tag(SettingsWindowPane.preferences)
                Label("插件", systemImage: "puzzlepiece.extension")
                    .tag(SettingsWindowPane.plugins)
                Label("系统", systemImage: "gearshape")
                    .tag(SettingsWindowPane.system)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(
                min: SettingsWindowMetrics.SIDEBAR_MIN,
                ideal: SettingsWindowMetrics.SIDEBAR_IDEAL,
                max: SettingsWindowMetrics.SIDEBAR_MAX
            )
        } detail: {
            detail
                .navigationTitle(navigationTitle)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(FluidTheme.ColorPalette.BACKGROUND)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(
            minWidth: SettingsWindowMetrics.MIN_WIDTH,
            minHeight: SettingsWindowMetrics.MIN_HEIGHT
        )
    }

    private var navigationTitle: String {
        switch selection {
        case .preferences:
            return "偏好"
        case .plugins:
            return "插件"
        case .system:
            return "系统"
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .preferences:
            SettingsPreferencesForm()
        case .plugins:
            SettingsPluginsForm()
        case .system:
            SettingsSystemForm()
        }
    }
}

/// 跟外壳无关的平台偏好。刘海的悬停、唤出和耳翼在 SettingsNotchPreferencesForm。
@MainActor
private struct SettingsPreferencesForm: View {
    var settingsStore = SettingsStore.shared
    @State private var shortcutError: String?

    var body: some View {
        SettingsPage {
            SettingsCard("通用") {
                settingsToggle("登录时自动启动", isOn: launchAtLoginBinding)
                settingsToggle("隐藏 Dock 图标", isOn: hideDockIconBinding)
            }
            SettingsFootnote(text: "打开后，平时不在 Dock 显示。设置窗口打开时会暂时出现，方便使用顶部菜单。")
            SettingsCard("召唤") {
                SettingsRow("召唤快捷键") {
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        ShortcutCaptureControl(shortcut: settingsStore.settings.launcherShortcut) { raw in
                            commitLauncherShortcut(raw)
                        }
                        SettingsActionButton("默认") {
                            shortcutError = nil
                            settingsStore.set(\.launcherShortcut, to: UserSettings.DEFAULT_LAUNCHER_SHORTCUT)
                        }
                    }
                }
                if let shortcutError {
                    Text(shortcutError)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.red)
                }
            }
            SettingsFootnote(text: "刘海开着时，召唤只展开刘海。否则只打开甲板。一次只打开一面。")
        }
    }

    private func settingsToggle(_ label: String, isOn: Binding<Bool>) -> some View {
        SettingsRow(label) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func commitLauncherShortcut(_ raw: String) {
        if let conflict = Kernel.shared.shortcutConflict(raw: raw, ignoringCommandID: nil) {
            shortcutError = "已被\(conflict)占用"
            return
        }
        shortcutError = nil
        settingsStore.set(\.launcherShortcut, to: raw)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.settings.launchAtLogin },
            set: { newValue in
                settingsStore.set(\.launchAtLogin, to: newValue)
                LoginItemManager.applyCurrentSetting()
            }
        )
    }

    private var hideDockIconBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.settings.hideDockIcon },
            set: { newValue in
                settingsStore.set(\.hideDockIcon, to: newValue)
                AppActivation.apply()
            }
        )
    }
}

/// 插件页。外壳、服务、工具各一张卡片。插件先收成一行，点开才露出它自己的设置。
@MainActor
private struct SettingsPluginsForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var expandedPluginID: String?

    private var orderedPlugins: [any CanopyPlugin] {
        _ = settingsStore.settings.pluginOrder
        return kernel.orderedPlugins()
    }

    private var shells: [any CanopyPlugin] {
        kernel.plugins.filter { isShell($0.id) }
    }

    private var services: [any CanopyPlugin] {
        kernel.plugins.filter(\.isService)
    }

    private var tools: [any CanopyPlugin] {
        orderedPlugins.filter { !isShell($0.id) && !$0.isService }
    }

    private var metricStatuses: [StatusContribution] {
        kernel.statuses.filter(StatusRole.isIndicator)
    }

    var body: some View {
        SettingsPage {
            ExternalToolInstallSection()
            if !metricStatuses.isEmpty {
                SettingsCard("紧凑显示") {
                    SettingsRow("菜单栏图标和左耳翼", hint: "没选时用插件顺序里第一条可作指标的状态。右耳翼只留告警、严重，以及没有标成只提醒的提示") {
                        Picker("", selection: leadingStatusBinding) {
                            Text("按插件顺序").tag(String?.none)
                            ForEach(metricStatuses) { status in
                                Text(statusChoiceTitle(status)).tag(Optional(status.id))
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }
            if !shells.isEmpty {
                SettingsCard("外壳") {
                    pluginRows(shells)
                }
            }
            if !services.isEmpty {
                SettingsCard("服务") {
                    pluginRows(services)
                }
            }
            SettingsCard("工具") {
                SettingsFootnote(text: "用上下箭头调整顺序。有页面的工具里，排在最前的那个是打开后的第一屏。菜单栏图标和左耳翼仍看上面的紧凑显示。")
                if tools.isEmpty {
                    SettingsFootnote(text: "没有工具")
                } else {
                    pluginRows(tools)
                }
            }
        }
    }

    @ViewBuilder
    private func pluginRows(_ plugins: [any CanopyPlugin]) -> some View {
        ForEach(plugins, id: \.id) { plugin in
            if plugin.id != plugins.first?.id {
                SettingsDivider()
            }
            PluginSettingsCard(
                plugin: plugin,
                isExpanded: expandedPluginID == plugin.id,
                toggleExpanded: {
                    expandedPluginID = expandedPluginID == plugin.id ? nil : plugin.id
                }
            )
        }
    }

    private var leadingStatusBinding: Binding<String?> {
        Binding(
            get: {
                guard let id = SettingsStore.shared.settings.leadingStatusID,
                      let status = kernel.statuses.first(where: { $0.id == id }),
                      StatusRole.isIndicator(status) else {
                    return nil
                }
                return id
            },
            set: {
                SettingsStore.shared.set(\.leadingStatusID, to: $0)
                kernel.alignUnchosenFocus()
            }
        )
    }

    private func statusChoiceTitle(_ status: StatusContribution) -> String {
        let name = kernel.plugins.first { $0.id == status.ownerID }?.displayName ?? status.ownerID
        let detail = status.indicator.isEmpty ? status.text : status.indicator
        return detail.isEmpty ? name : "\(name) · \(detail)"
    }

    private func isShell(_ id: String) -> Bool {
        id == ShellID.notch || id == ShellID.menuBar
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(FluidTheme.Panel.DIVIDER_OPACITY))
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }
}

/// 同一张插件卡片里的小节名。不另开页面。
private struct SettingsInsetLabel: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
    }
}

@MainActor
private struct SettingsSystemForm: View {
    var settingsStore = SettingsStore.shared
    var permissionManager = PermissionManager.shared
    @State private var isResetArmed = false

    var body: some View {
        SettingsPage {
            SettingsCard("系统权限") {
                ForEach(PermissionType.presentedInSettings, id: \.id) { type in
                    SettingsRow(type.displayName, hint: type.explanation) {
                        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                            Text(permissionManager.isGranted(type) ? "已授权" : "未授权")
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                            if !permissionManager.isGranted(type) {
                                SettingsActionButton("申请授权") {
                                    permissionManager.request(type)
                                }
                            }
                            SettingsActionButton("系统设置") {
                                PermissionManager.openSystemSettings(for: type)
                            }
                        }
                    }
                }
            }
            SettingsCard("关于") {
                SettingsRow("版本") {
                    Text(AppVersion.fullDescription)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
                SettingsActionButton(isResetArmed ? "确认恢复" : "恢复默认设置", isProminent: isResetArmed) {
                    performResetToggle()
                }
            }
        }
        .task(id: isResetArmed) {
            guard isResetArmed else { return }
            try? await Task.sleep(for: .seconds(RESET_CONFIRMATION_WINDOW_SECONDS))
            isResetArmed = false
        }
    }

    private func performResetToggle() {
        guard isResetArmed else {
            isResetArmed = true
            return
        }
        isResetArmed = false
        settingsStore.resetToDefaults()
        LoginItemManager.applyCurrentSetting()
        AppActivation.apply()
    }
}

/// 分类卡片里的一行。没有自己的字段或快捷键时只留启用开关。
@MainActor
private struct PluginSettingsCard: View {
    var plugin: any CanopyPlugin
    var isExpanded: Bool
    var toggleExpanded: () -> Void
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    var screenManager = ScreenManager.shared
    @State private var shortcutErrors: [String: String] = [:]
    @State private var updating = false
    @State private var updateNotice: String?

    private static let openShortcutErrorKey = "plugin-open"

    private var pluginID: String { plugin.id }

    private var page: PluginPreferencePage? {
        kernel.preferencePages.first { $0.pluginID == pluginID }
    }

    private var commands: [CommandContribution] {
        kernel.commands.filter { $0.ownerID == pluginID && $0.listed }
    }

    private var isPluginEnabled: Bool {
        kernel.isEnabled(pluginID)
    }

    private var isNotch: Bool { pluginID == ShellID.notch }

    private var hasDetails: Bool {
        isNotch || page != nil || !commands.isEmpty
    }

    private var showsOpenShortcut: Bool {
        page != nil || !commands.isEmpty
    }

    private var openShortcut: String {
        settingsStore.settings.pluginOpenShortcuts[pluginID] ?? ""
    }

    /// 耳翼开关按菜单栏所在主屏判断。没有物理刘海时整行禁用。
    private var isNotchedScreen: Bool {
        let displayID = NSScreen.main?.displayID ?? CGMainDisplayID()
        return NotchPreferenceCatalog.isNotchedScreen(displayID: displayID, screenManager: screenManager)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            header
            if let note = externalNote {
                SettingsFootnote(text: note)
            }
            if let updateNotice {
                SettingsFootnote(text: updateNotice)
            }
            if isExpanded, hasDetails {
                details
            }
        }
    }

    private var installedExternalTool: InstalledExternalTool? {
        settingsStore.settings.installedExternalTools.first { $0.id == pluginID }
    }

    private var externalNote: String? {
        guard let tool = installedExternalTool else {
            return nil
        }
        let prefix = String(tool.commit.prefix(InstalledExternalTool.COMMIT_PREFIX_LENGTH))
        let permissions = tool.permissions.isEmpty
            ? "未声明权限"
            : tool.permissions.map { PermissionType(rawValue: $0)?.displayName ?? $0 }.joined(separator: "、")
        return "来自 \(tool.repository) \(prefix)。外部插件。权限：\(permissions)"
    }

    private var header: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if hasDetails {
                Button(action: toggleExpanded) {
                    headerLabel
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                headerLabel
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            }
            if showsOrderControls {
                orderControls
            }
            if installedExternalTool != nil {
                SettingsActionButton("更新") {
                    updateInstalledTool()
                }
                .disabled(updating)
                SettingsActionButton("卸载") {
                    kernel.uninstallExternal(id: pluginID)
                }
                .disabled(updating)
            }
            Toggle("", isOn: enabledBinding)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func updateInstalledTool() {
        guard let tool = installedExternalTool, !updating else { return }
        updating = true
        updateNotice = "正在更新…"
        let repository = tool.repository
        Task {
            do {
                if let updated = try await RemoteToolInstaller.shared.update(repository: repository) {
                    updateNotice = "已更新 \(updated.name)。外部插件。"
                } else {
                    updateNotice = "已是最新。"
                }
            } catch {
                updateNotice = error.localizedDescription
            }
            updating = false
        }
    }

    private var showsOrderControls: Bool {
        kernel.canMovePlugin(pluginID, earlier: true) || kernel.canMovePlugin(pluginID, earlier: false)
    }

    private var orderControls: some View {
        HStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            orderButton(systemName: "chevron.up", label: "上移", earlier: true)
            orderButton(systemName: "chevron.down", label: "下移", earlier: false)
        }
    }

    private func orderButton(systemName: String, label: String, earlier: Bool) -> some View {
        let enabled = kernel.canMovePlugin(pluginID, earlier: earlier)
        return Button {
            kernel.movePlugin(pluginID, earlier: earlier)
        } label: {
            Image(systemName: systemName)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                .foregroundStyle(.white.opacity(
                    enabled ? FluidTheme.Panel.TEXT_PRIMARY_OPACITY : FluidTheme.Panel.TEXT_DISABLED_OPACITY
                ))
                .frame(width: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE + FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private var headerLabel: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if hasDetails {
                Image(systemName: "chevron.right")
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE)
            }
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(plugin.displayName)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                if !hasDetails, let enableHint {
                    Text(enableHint)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                }
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        if let enableHint {
            SettingsFootnote(text: enableHint)
        }
        if isNotch {
            ForEach(NotchPreferenceCatalog.sections()) { section in
                SettingsInsetLabel(section.title)
                ForEach(section.rows) { row in
                    notchRow(row)
                }
            }
            if !isPluginEnabled {
                SettingsFootnote(text: NotchPreferenceCatalog.SHELL_DISABLED_NOTE)
            }
        }
        if let page {
            SettingsInsetLabel("偏好")
            ForEach(page.fields) { field in
                fieldRow(field)
                    .disabled(!isPluginEnabled)
            }
            if !isPluginEnabled {
                SettingsFootnote(text: "这个插件已停用。重新启用后，这里的设置会交给它。")
            }
        }
        if showsOpenShortcut {
            SettingsInsetLabel("快捷键")
            SettingsFootnote(text: "打开和「打开页面」只展开这个插件。直接执行只跑指令。关闭表示不响应，默认回到插件自己的声明。")
            SettingsRow("打开", hint: "只展开这个插件的主页面") {
                shortcutControls(
                    shortcut: openShortcut,
                    errorKey: Self.openShortcutErrorKey,
                    onCommit: commitOpenShortcut,
                    onClear: { setOpenShortcut("") },
                    onReset: { setOpenShortcut(nil) }
                )
            }
        }
        if !commands.isEmpty {
            ForEach(commands) { command in
                SettingsRow(command.title, hint: command.showsPage ? "打开页面" : "直接执行") {
                    shortcutControls(
                        shortcut: kernel.effectiveShortcut(for: command) ?? "",
                        errorKey: command.id,
                        onCommit: { commitShortcut($0, command: command) },
                        onClear: { setOverride("", command: command) },
                        onReset: { setOverride(nil, command: command) }
                    )
                }
            }
            SettingsInsetLabel("MCP")
            SettingsFootnote(text: "本机助手通过 MCP 连接后，只能列出并执行这里打开的命令。关掉不影响刘海、甲板和快捷键。")
            ForEach(commands) { command in
                settingsToggle(command.title, isOn: agentBinding(command.id))
            }
        }
    }

    private func shortcutControls(
        shortcut: String,
        errorKey: String,
        onCommit: @escaping (String) -> Void,
        onClear: @escaping () -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .trailing, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                ShortcutCaptureControl(shortcut: shortcut, placeholder: "无") { raw in
                    onCommit(raw)
                }
                SettingsActionButton("关闭") {
                    shortcutErrors[errorKey] = nil
                    onClear()
                }
                SettingsActionButton("默认") {
                    shortcutErrors[errorKey] = nil
                    onReset()
                }
            }
            if let error = shortcutErrors[errorKey] {
                Text(error)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.red)
            }
        }
    }

    private var enableHint: String? {
        switch pluginID {
        case ShellID.notch:
            return "关掉后，屏幕上不再显示刘海。召唤快捷键改去打开甲板。"
        case ShellID.menuBar:
            return "不关掉菜单栏图标。关掉后，图标旁不再显示指标，左键不再打开甲板。没有刘海时，召唤也不再打开甲板。右键可以重新启用。"
        default:
            return plugin.isService ? "给别的工具提供能力。关掉后，依赖它的工具会一起停" : nil
        }
    }

    private func settingsToggle(_ label: String, hint: String? = nil, isOn: Binding<Bool>) -> some View {
        SettingsRow(label, hint: hint) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { kernel.isEnabled(pluginID) },
            set: { kernel.setEnabled($0, id: pluginID) }
        )
    }

    private func agentBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !settingsStore.settings.mcpHiddenCommandIDs.contains(id) },
            set: { visible in
                settingsStore.update { settings in
                    if visible {
                        settings.mcpHiddenCommandIDs.remove(id)
                    } else {
                        settings.mcpHiddenCommandIDs.insert(id)
                    }
                }
            }
        )
    }

    @ViewBuilder
    private func notchRow(_ row: NotchPreferenceCatalog.Row) -> some View {
        switch row {
        case .milliseconds(_, let title, let keyPath, let range, let step):
            SettingsRow(title) {
                Stepper(value: settingsStore.binding(keyPath), in: range, step: step) {
                    Text("\(settingsStore.settings[keyPath: keyPath]) \(NotchPreferenceCatalog.MILLISECONDS_UNIT)")
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
            }
        case .toggle(_, let title, let hint, let keyPath, let enablement):
            let enabled = NotchPreferenceCatalog.isEnabled(
                enablement,
                isNotchedScreen: isNotchedScreen,
                showWingContent: settingsStore.settings.showWingContent
            )
            SettingsRow(title, hint: hint, isEnabled: enabled) {
                Toggle("", isOn: settingsStore.binding(keyPath))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!enabled)
            }
        }
    }

    private func commitOpenShortcut(_ raw: String) {
        if let conflict = kernel.shortcutConflict(raw: raw, ignoringPluginOpenID: pluginID) {
            shortcutErrors[Self.openShortcutErrorKey] = "已被\(conflict)占用"
            return
        }
        shortcutErrors[Self.openShortcutErrorKey] = nil
        setOpenShortcut(raw)
    }

    private func setOpenShortcut(_ raw: String?) {
        settingsStore.update { settings in
            if let raw {
                settings.pluginOpenShortcuts[pluginID] = raw
            } else {
                settings.pluginOpenShortcuts.removeValue(forKey: pluginID)
            }
        }
    }

    private func commitShortcut(_ raw: String, command: CommandContribution) {
        if let conflict = kernel.shortcutConflict(raw: raw, ignoringCommandID: command.id) {
            shortcutErrors[command.id] = "已被\(conflict)占用"
            return
        }
        shortcutErrors[command.id] = nil
        setOverride(raw, command: command)
    }

    private func setOverride(_ raw: String?, command: CommandContribution) {
        let key = UserSettings.commandShortcutKey(pluginID: command.ownerID, commandID: command.id)
        settingsStore.update { settings in
            if let raw {
                settings.commandShortcutOverrides[key] = raw
            } else {
                settings.commandShortcutOverrides.removeValue(forKey: key)
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: PluginPreferenceField) -> some View {
        switch field {
        case .toggle(let id, let label, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Toggle("", isOn: boolBinding(fieldID: id, defaultValue: defaultValue))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!isPluginEnabled)
            }
        case .stepper(let id, let label, let min, let max, let step, let defaultValue):
            let binding = numberBinding(fieldID: id, defaultValue: defaultValue)
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Stepper(value: binding, in: min...max, step: step) {
                    Text(numberText(binding.wrappedValue))
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
                .disabled(!isPluginEnabled)
            }
        case .text(let id, let label, let placeholder, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                TextField("", text: textBinding(fieldID: id, defaultValue: defaultValue), prompt: Text(placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white)
                    .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
                    .disabled(!isPluginEnabled)
            }
        case .secure(let id, let label, let placeholder):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                SecureField("", text: secureBinding(fieldID: id), prompt: Text(placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white)
                    .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
                    .disabled(!isPluginEnabled)
            }
        case .picker(let id, let label, let options, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Picker("", selection: selectionBinding(fieldID: id, options: options, defaultValue: defaultValue)) {
                    ForEach(options) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .labelsHidden()
                .disabled(!isPluginEnabled)
            }
        }
    }

    private func storedValue(_ fieldID: String) -> PluginPreferenceValue? {
        settingsStore.pluginPreferences(for: pluginID)[fieldID]
    }

    private func boolBinding(fieldID: String, defaultValue: Bool) -> Binding<Bool> {
        Binding(
            get: {
                if case .bool(let value) = storedValue(fieldID) { return value }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .bool($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func numberBinding(fieldID: String, defaultValue: Double) -> Binding<Double> {
        Binding(
            get: {
                if case .number(let value) = storedValue(fieldID) { return value }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .number($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func textBinding(fieldID: String, defaultValue: String) -> Binding<String> {
        Binding(
            get: {
                if case .text(let value) = storedValue(fieldID) { return value }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .text($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func secureBinding(fieldID: String) -> Binding<String> {
        Binding(
            get: {
                if case .secure(let value) = storedValue(fieldID) { return value }
                return ""
            },
            set: { settingsStore.setPluginPreference(value: .secure($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func selectionBinding(
        fieldID: String,
        options: [PluginPreferenceOption],
        defaultValue: String
    ) -> Binding<String> {
        Binding(
            get: {
                if case .selection(let value) = storedValue(fieldID),
                   options.contains(where: { $0.value == value }) {
                    return value
                }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .selection($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func numberText(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(value)
    }
}
