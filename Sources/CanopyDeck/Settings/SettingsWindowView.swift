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

/// 菜单栏外壳的设置窗口。左侧栏加系统分组表单，不使用岛内的黑底卡片。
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
                Section("插件偏好") {
                    Text(notchTitle)
                        .tag(SettingsWindowPane.notch)
                    ForEach(kernel.preferencePages) { page in
                        Text(page.title)
                            .tag(SettingsWindowPane.plugin(page.pluginID))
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
            return kernel.preferencePages.first { $0.pluginID == pluginID }?.title ?? "插件"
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

    var body: some View {
        Form {
            Section {
                Toggle("登录时自动启动", isOn: launchAtLoginBinding)
                Toggle("隐藏 Dock 图标", isOn: hideDockIconBinding)
            } header: {
                Text("通用")
            } footer: {
                Text("关闭隐藏后，图标常驻 Dock。打开后只在设置窗口显示期间出现，以便顶部菜单属于本应用。")
            }
        }
        .formStyle(.grouped)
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

/// 刘海外壳自己的偏好。值仍写在用户设置里，岛内那一页改的是同一份。
@MainActor
private struct SettingsNotchPreferencesForm: View {
    private static let EXTERNAL_ONLY_HINT = "仅对外接平直屏生效"
    private static let NOTCH_ONLY_HINT = "仅对内建刘海屏生效"

    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    var screenManager = ScreenManager.shared

    /// 窗口不跟某一块岛绑定。外接屏专属项按菜单栏所在主屏的几何判断。
    private var displayID: CGDirectDisplayID {
        NSScreen.main?.displayID ?? CGMainDisplayID()
    }

    private var isFlatExternalScreen: Bool {
        screenManager.geometry(for: displayID)?.hasPhysicalNotch == false
    }

    private var isNotchedScreen: Bool {
        screenManager.geometry(for: displayID)?.hasPhysicalNotch == true
    }

    private var isWingContentEditable: Bool {
        isNotchedScreen && settingsStore.settings.showWingContent
    }

    private var isExternalHotZoneEditable: Bool {
        isFlatExternalScreen && settingsStore.settings.enableExternalHotZone
    }

    var body: some View {
        Form {
            Section("交互时序") {
                integerStepper(
                    "悬停响应延迟",
                    displayed: settingsStore.settings.hoverExpandDelayMs,
                    value: settingsStore.binding(\.hoverExpandDelayMs),
                    range: SettingsLimits.HOVER_EXPAND_DELAY_MS,
                    step: SettingsLimits.HOVER_EXPAND_DELAY_STEP_MS,
                    unit: "ms"
                )
                integerStepper(
                    "收起宽限缓冲",
                    displayed: settingsStore.settings.collapseDelayMs,
                    value: settingsStore.binding(\.collapseDelayMs),
                    range: SettingsLimits.COLLAPSE_DELAY_MS,
                    step: SettingsLimits.COLLAPSE_DELAY_STEP_MS,
                    unit: "ms"
                )
            }

            Section("唤出与收起") {
                Toggle("点击岛外收起", isOn: settingsStore.binding(\.enableClickOutsideToCollapse))
                caption("仅展开态生效，只收起不打断底层点击")
                Toggle("按 Esc 收起", isOn: settingsStore.binding(\.enableEscapeToCollapse))
                Toggle("外接屏顶部唤出区", isOn: settingsStore.binding(\.enableExternalHotZone))
                    .disabled(!isFlatExternalScreen)
                caption(Self.EXTERNAL_ONLY_HINT + "，鼠标移到屏幕顶部中央即可唤出")
                integerStepper(
                    "外接屏唤出区跨度",
                    displayed: settingsStore.integerBinding(
                        \.externalHotZoneSpan,
                        range: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN
                    ).wrappedValue,
                    value: settingsStore.integerBinding(
                        \.externalHotZoneSpan,
                        range: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN
                    ),
                    range: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN,
                    step: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN_STEP,
                    unit: "pt",
                    isEnabled: isExternalHotZoneEditable
                )
                integerStepper(
                    "外接屏唤出区高度",
                    displayed: settingsStore.integerBinding(
                        \.externalHotZoneDepth,
                        range: SettingsLimits.EXTERNAL_HOT_ZONE_DEPTH
                    ).wrappedValue,
                    value: settingsStore.integerBinding(
                        \.externalHotZoneDepth,
                        range: SettingsLimits.EXTERNAL_HOT_ZONE_DEPTH
                    ),
                    range: SettingsLimits.EXTERNAL_HOT_ZONE_DEPTH,
                    step: SettingsLimits.EXTERNAL_HOT_ZONE_DEPTH_STEP,
                    unit: "pt",
                    isEnabled: isExternalHotZoneEditable
                )
            }

            Section("外观") {
                Toggle("紧凑态耳翼槽位", isOn: settingsStore.binding(\.showWingContent))
                    .disabled(!isNotchedScreen)
                caption("开启后按内容自动伸缩，无内容一侧收拢至刘海宽。" + Self.NOTCH_ONLY_HINT)
                Toggle("左耳翼", isOn: settingsStore.binding(\.showLeadingWingContent))
                    .disabled(!isWingContentEditable)
                Toggle("右耳翼", isOn: settingsStore.binding(\.showTrailingWingContent))
                    .disabled(!isWingContentEditable)
                caption(Self.NOTCH_ONLY_HINT)
            }

            if !kernel.isEnabled(ShellID.notch) {
                Section {
                    Text("刘海外壳已关闭。这些设置会保留，重新打开后生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func integerStepper(
        _ title: String,
        displayed: Int,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int,
        unit: String,
        isEnabled: Bool = true
    ) -> some View {
        Stepper(value: value, in: range, step: step) {
            Text("\(title)：\(displayed) \(unit)")
        }
        .disabled(!isEnabled)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

@MainActor
private struct SettingsPluginsForm: View {
    var kernel = Kernel.shared

    var body: some View {
        Form {
            Section("外壳") {
                pluginToggles(kernel.plugins.filter { isShell($0.id) }, hint: shellHint)
            }
            let services = kernel.plugins.filter { $0.isService }
            if !services.isEmpty {
                Section("服务") {
                    pluginToggles(services) { _ in
                        "给别的工具提供能力。关掉后，依赖它的工具会一起停"
                    }
                }
            }
            Section("工具") {
                let tools = kernel.plugins.filter { !isShell($0.id) && !$0.isService }
                if tools.isEmpty {
                    Text("没有工具")
                        .foregroundStyle(.secondary)
                } else {
                    pluginToggles(tools, hint: nil)
                }
            }
            Section {
                if commandGroups.isEmpty {
                    Text("没有命令")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(commandGroups, id: \.ownerID) { group in
                        Text(group.ownerName)
                            .font(.headline)
                        ForEach(group.commands) { command in
                            Toggle(command.title, isOn: agentBinding(command.id))
                        }
                    }
                }
            } header: {
                Text("对本地助手开放")
            } footer: {
                Text("打开后本机助手可以调用。菜单栏和命令面板里的命令不受这个开关影响。")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func pluginToggles(
        _ plugins: [any CanopyPlugin],
        hint: ((any CanopyPlugin) -> String?)?
    ) -> some View {
        ForEach(plugins, id: \.id) { plugin in
            Toggle(plugin.displayName, isOn: enabledBinding(plugin.id))
            if let hint, let text = hint(plugin) {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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

    private func isShell(_ id: String) -> Bool {
        id == ShellID.notch || id == ShellID.menuBar || id == ShellID.commands
    }

    private func shellHint(_ plugin: any CanopyPlugin) -> String? {
        switch plugin.id {
        case ShellID.notch:
            return "关掉后岛从屏幕消失，状态和命令留在菜单栏"
        case ShellID.menuBar:
            return "关掉后只留重新启用和退出"
        case ShellID.commands:
            return "关掉后不再响应召唤快捷键"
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
        Form {
            Section("系统权限") {
                ForEach(PermissionType.presentedInSettings, id: \.id) { type in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(type.displayName)
                            Spacer()
                            Text(permissionManager.isGranted(type) ? "已授权" : "未授权")
                                .foregroundStyle(.secondary)
                            if !permissionManager.isGranted(type) {
                                Button("申请授权") {
                                    permissionManager.request(type)
                                }
                            }
                            Button("系统设置") {
                                PermissionManager.openSystemSettings(for: type)
                            }
                        }
                        Text(type.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("关于") {
                LabeledContent("版本", value: AppVersion.fullDescription)
                Button(isResetArmed ? "确认恢复" : "恢复默认设置") {
                    performResetToggle()
                }
            }
        }
        .formStyle(.grouped)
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

    private var page: PluginPreferencePage? {
        kernel.preferencePages.first { $0.pluginID == pluginID }
    }

    private var isPluginEnabled: Bool {
        kernel.isEnabled(pluginID)
    }

    var body: some View {
        Form {
            if let page {
                Section {
                    ForEach(page.fields) { field in
                        fieldRow(field)
                            .disabled(!isPluginEnabled)
                    }
                } footer: {
                    if !isPluginEnabled {
                        Text("这个插件已停用。重新启用后，这里的设置会交给它。")
                    }
                }
            } else {
                Text("这个插件没有自己的偏好")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func fieldRow(_ field: PluginPreferenceField) -> some View {
        switch field {
        case .toggle(let id, let label, let defaultValue):
            Toggle(label, isOn: boolBinding(fieldID: id, defaultValue: defaultValue))
        case .stepper(let id, let label, let min, let max, let step, let defaultValue):
            let binding = numberBinding(fieldID: id, defaultValue: defaultValue)
            LabeledContent(label) {
                Stepper(numberText(binding.wrappedValue), value: binding, in: min...max, step: step)
            }
        case .text(let id, let label, let placeholder, let defaultValue):
            TextField(label, text: textBinding(fieldID: id, defaultValue: defaultValue), prompt: Text(placeholder))
        case .secure(let id, let label, let placeholder):
            SecureField(label, text: secureBinding(fieldID: id), prompt: Text(placeholder))
        case .picker(let id, let label, let options, let defaultValue):
            Picker(label, selection: selectionBinding(fieldID: id, options: options, defaultValue: defaultValue)) {
                ForEach(options) { option in
                    Text(option.label).tag(option.value)
                }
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
