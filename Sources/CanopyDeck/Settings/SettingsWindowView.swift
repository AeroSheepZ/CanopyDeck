import SwiftUI
import CanopyDeckKit

private struct PreferenceLink: Identifiable {
    let id: String
    let title: String
}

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

/// 设置窗口自己的侧栏项。岛内不再分导航。
private enum SettingsWindowPane: Hashable {
    case preferences
    case plugins
    case notch
    case system
    case plugin(String)
}

/// 恢复默认的两段式确认窗口时长（秒）。超时未确认自动解除。
private let RESET_CONFIRMATION_WINDOW_SECONDS: TimeInterval = 5.0

/// 菜单栏外壳的设置窗口。侧栏按外壳和工具分开，页面用与甲板同一套深色卡片。
@MainActor
struct SettingsWindowView: View {
    private var kernel = Kernel.shared
    @State private var selection: SettingsWindowPane = .preferences

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("偏好", systemImage: "slider.horizontal.3")
                    .tag(SettingsWindowPane.preferences)
                Label("插件", systemImage: "puzzlepiece.extension")
                    .tag(SettingsWindowPane.plugins)
                Section("刘海") {
                    Text(notchTitle)
                        .tag(SettingsWindowPane.notch)
                }
                Section("工具") {
                    ForEach(kernel.preferencePages) { page in
                        Text(page.title)
                            .tag(SettingsWindowPane.plugin(page.pluginID))
                    }
                    ForEach(commandOnlyPreferenceLinks) { link in
                        Text(link.title)
                            .tag(SettingsWindowPane.plugin(link.id))
                    }
                }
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

    private var notchTitle: String {
        kernel.plugins.first { $0.id == ShellID.notch }?.displayName ?? "刘海"
    }

    /// 没有偏好字段、但登记了命令的插件。快捷键设置需要能找到它们。
    private var commandOnlyPreferenceLinks: [PreferenceLink] {
        let known = Set(kernel.preferencePages.map(\.pluginID))
        let owners = Set(kernel.commands.map(\.ownerID))
        return kernel.plugins.compactMap { plugin in
            guard owners.contains(plugin.id), !known.contains(plugin.id),
                  plugin.id != ShellID.notch, plugin.id != ShellID.menuBar else { return nil }
            return PreferenceLink(id: plugin.id, title: plugin.displayName)
        }
    }

    private var navigationTitle: String {
        switch selection {
        case .preferences:
            return "偏好"
        case .plugins:
            return "插件"
        case .notch:
            return notchTitle
        case .system:
            return "系统"
        case .plugin(let pluginID):
            return kernel.preferencePages.first { $0.pluginID == pluginID }?.title
                ?? kernel.plugins.first { $0.id == pluginID }?.displayName
                ?? "插件"
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .preferences:
            SettingsPreferencesForm()
        case .plugins:
            SettingsPluginsForm()
        case .notch:
            SettingsNotchPreferencesForm()
        case .system:
            SettingsSystemForm()
        case .plugin(let pluginID):
            SettingsPluginPreferenceForm(pluginID: pluginID)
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

/// 设置窗口里的刘海偏好。行来自 `NotchPreferenceCatalog`，这里用深色卡片画。
@MainActor
private struct SettingsNotchPreferencesForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    var screenManager = ScreenManager.shared

    /// 耳翼开关按菜单栏所在主屏判断。没有物理刘海时整行禁用。
    private var displayID: CGDirectDisplayID {
        NSScreen.main?.displayID ?? CGMainDisplayID()
    }

    private var isNotchedScreen: Bool {
        NotchPreferenceCatalog.isNotchedScreen(displayID: displayID, screenManager: screenManager)
    }

    var body: some View {
        SettingsPage {
            ForEach(NotchPreferenceCatalog.sections()) { section in
                SettingsCard(section.title) {
                    ForEach(section.rows) { row in
                        windowRow(row)
                    }
                }
            }
            if !kernel.isEnabled(ShellID.notch) {
                SettingsFootnote(text: NotchPreferenceCatalog.SHELL_DISABLED_NOTE)
            }
        }
    }

    @ViewBuilder
    private func windowRow(_ row: NotchPreferenceCatalog.Row) -> some View {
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
}

@MainActor
private struct SettingsPluginsForm: View {
    var kernel = Kernel.shared

    var body: some View {
        SettingsPage {
            SettingsCard("界面") {
                pluginToggles(kernel.plugins.filter { isShell($0.id) }, hint: shellHint)
                if !kernel.statuses.isEmpty {
                    SettingsRow("菜单栏图标和左耳翼", hint: "没选时用登记的第一条。右边出现提示、告警和严重") {
                        Picker("", selection: leadingStatusBinding) {
                            Text("按登记顺序").tag(String?.none)
                            ForEach(kernel.statuses) { status in
                                Text(statusChoiceTitle(status)).tag(Optional(status.id))
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }
            let services = kernel.plugins.filter { $0.isService }
            if !services.isEmpty {
                SettingsCard("服务") {
                    pluginToggles(services) { _ in
                        "给别的工具提供能力。关掉后，依赖它的工具会一起停"
                    }
                }
            }
            SettingsCard("工具") {
                let tools = kernel.plugins.filter { !isShell($0.id) && !$0.isService }
                if tools.isEmpty {
                    SettingsFootnote(text: "没有工具")
                } else {
                    pluginToggles(tools, hint: nil)
                }
            }
            SettingsCard("对本地助手开放") {
                if commandGroups.isEmpty {
                    SettingsFootnote(text: "没有命令")
                } else {
                    ForEach(commandGroups) { group in
                        Text(group.ownerName)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        ForEach(group.commands) { command in
                            settingsToggle(command.title, isOn: agentBinding(command.id))
                        }
                    }
                }
            }
            SettingsFootnote(text: "打开后本机助手可以调用。刘海和甲板里的命令不受这个开关影响。")
        }
    }

    @ViewBuilder
    private func pluginToggles(
        _ plugins: [any CanopyPlugin],
        hint: ((any CanopyPlugin) -> String?)?
    ) -> some View {
        ForEach(plugins, id: \.id) { plugin in
            settingsToggle(plugin.displayName, hint: hint?(plugin), isOn: enabledBinding(plugin.id))
        }
    }

    private func settingsToggle(_ label: String, hint: String? = nil, isOn: Binding<Bool>) -> some View {
        SettingsRow(label, hint: hint) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func enabledBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { kernel.isEnabled(id) },
            set: { kernel.setEnabled($0, id: id) }
        )
    }

    private func agentBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !SettingsStore.shared.settings.mcpHiddenCommandIDs.contains(id) },
            set: { visible in
                SettingsStore.shared.update { settings in
                    if visible {
                        settings.mcpHiddenCommandIDs.remove(id)
                    } else {
                        settings.mcpHiddenCommandIDs.insert(id)
                    }
                }
            }
        )
    }

    private var commandGroups: [CommandGroup] {
        let owners = Dictionary(grouping: kernel.commands, by: \.ownerID)
        let known = kernel.plugins.compactMap { plugin -> CommandGroup? in
            guard let commands = owners[plugin.id], !commands.isEmpty else { return nil }
            return CommandGroup(ownerID: plugin.id, ownerName: plugin.displayName, commands: commands)
        }
        let knownIDs = Set(known.map(\.ownerID))
        let rest = owners.keys.filter { !knownIDs.contains($0) }.sorted().map { ownerID in
            CommandGroup(ownerID: ownerID, ownerName: ownerID, commands: owners[ownerID] ?? [])
        }
        return known + rest
    }

    private var leadingStatusBinding: Binding<String?> {
        Binding(
            get: {
                guard let id = SettingsStore.shared.settings.leadingStatusID,
                      kernel.statuses.contains(where: { $0.id == id }) else {
                    return nil
                }
                return id
            },
            set: { SettingsStore.shared.set(\.leadingStatusID, to: $0) }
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

    private func shellHint(_ plugin: any CanopyPlugin) -> String? {
        switch plugin.id {
        case ShellID.notch:
            return "关掉后，屏幕上不再显示刘海。召唤快捷键改去打开甲板。"
        case ShellID.menuBar:
            return "不关掉菜单栏图标。关掉后，图标旁不再显示指标，左键不再打开甲板。没有刘海时，召唤也不再打开甲板。右键可以重新启用。"
        default:
            return nil
        }
    }
}

private struct CommandGroup: Identifiable {
    let ownerID: String
    let ownerName: String
    let commands: [CommandContribution]
    var id: String { ownerID }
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

/// 某一个插件自己的偏好。字段表来自该插件的登记，写入后立刻推回它的进程。
@MainActor
private struct SettingsPluginPreferenceForm: View {
    var pluginID: String
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var shortcutErrors: [String: String] = [:]

    private static let openShortcutErrorKey = "plugin-open"

    private var page: PluginPreferencePage? {
        kernel.preferencePages.first { $0.pluginID == pluginID }
    }

    private var commands: [CommandContribution] {
        kernel.commands.filter { $0.ownerID == pluginID }
    }

    private var isPluginEnabled: Bool {
        kernel.isEnabled(pluginID)
    }

    private var openShortcut: String {
        settingsStore.settings.pluginOpenShortcuts[pluginID] ?? ""
    }

    var body: some View {
        SettingsPage {
            if let page {
                SettingsCard("偏好") {
                    ForEach(page.fields) { field in
                        fieldRow(field)
                            .disabled(!isPluginEnabled)
                    }
                }
                if !isPluginEnabled {
                    SettingsFootnote(text: "这个插件已停用。重新启用后，这里的设置会交给它。")
                }
            }
            SettingsCard("快捷键") {
                SettingsRow("打开", hint: "只展开这个插件的主页面") {
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        ShortcutCaptureControl(shortcut: openShortcut, placeholder: "无") { raw in
                            commitOpenShortcut(raw)
                        }
                        SettingsActionButton("关闭") {
                            shortcutErrors[Self.openShortcutErrorKey] = nil
                            setOpenShortcut("")
                        }
                        SettingsActionButton("默认") {
                            shortcutErrors[Self.openShortcutErrorKey] = nil
                            setOpenShortcut(nil)
                        }
                    }
                }
                if let error = shortcutErrors[Self.openShortcutErrorKey] {
                    Text(error)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.red)
                }
                if commands.isEmpty {
                    SettingsFootnote(text: isPluginEnabled ? "这个插件没有命令" : "插件停用后命令会撤下。重新启用后可以改命令快捷键。")
                } else {
                    ForEach(commands) { command in
                        SettingsRow(command.title, hint: command.showsPage ? "打开页面" : "直接执行") {
                            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                                ShortcutCaptureControl(
                                    shortcut: kernel.effectiveShortcut(for: command) ?? "",
                                    placeholder: "无"
                                ) { raw in
                                    commitShortcut(raw, command: command)
                                }
                                SettingsActionButton("关闭") {
                                    shortcutErrors[command.id] = nil
                                    setOverride("", command: command)
                                }
                                SettingsActionButton("默认") {
                                    shortcutErrors[command.id] = nil
                                    setOverride(nil, command: command)
                                }
                            }
                        }
                        if let error = shortcutErrors[command.id] {
                            Text(error)
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            SettingsFootnote(text: "打开和「打开页面」只把插件展开到刘海或甲板，不执行指令。直接执行只跑这条指令，不打开刘海或甲板。关闭表示不响应。命令的「默认」回到插件自己的声明。")
            if page == nil && commands.isEmpty {
                SettingsFootnote(text: "这个插件没有自己的偏好")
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
