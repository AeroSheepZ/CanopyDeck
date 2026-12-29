import SwiftUI
import CanopyDeckKit

private enum PluginSettingsCardKeys {
    static let openShortcutErrorKey = "plugin-open"
    static let servicesPluginID = "com.canopydeck.plugin.services"
}

/// 工具卡片行。每个工具均可展开配置打开快捷键，按需显示偏好与命令快捷键。
@MainActor
struct PluginSettingsCard<DragHandleGesture: Gesture>: View {
    var plugin: any CanopyPlugin
    var isExpanded: Bool
    var isDragging: Bool = false
    var canMoveUp: Bool = true
    var canMoveDown: Bool = true
    var dragHandleGesture: DragHandleGesture?
    var toggleExpanded: () -> Void
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var shortcutErrors: [String: String] = [:]
    @State private var isHandleHovering = false

    private var pluginID: String { plugin.id }

    private var isServicesPlugin: Bool { pluginID == PluginSettingsCardKeys.servicesPluginID }

    private var page: PluginPreferencePage? {
        kernel.preferencePages.first { $0.pluginID == pluginID }
    }

    private var commands: [CommandContribution] {
        kernel.commands.filter { $0.ownerID == pluginID && $0.listed && !$0.requiresParameters }
    }

    private var isPluginEnabled: Bool {
        kernel.isEnabled(pluginID)
    }

    private var blockedServiceName: String? {
        let missing = plugin.serviceDependencies.first { serviceID in
            !kernel.isEnabled(serviceID) || !kernel.plugins.contains { $0.id == serviceID }
        }
        guard let missing else { return nil }
        return kernel.plugins.first { $0.id == missing }?.displayName ?? missing
    }

    private var hasDetails: Bool {
        isServicesPlugin || page != nil || showsOpenShortcut || !commands.isEmpty
    }

    private var showsOpenShortcut: Bool {
        true
    }

    private var openShortcut: String {
        kernel.effectiveOpenShortcut(for: pluginID) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            header
            if let blockedServiceName {
                SettingsFootnote(text: String(localized: "依赖的服务「\(blockedServiceName)」已关闭，现在不运行。开关仍是启用偏好：可以关掉，不能在服务关闭时打开。", bundle: .module))
            }
            if isExpanded, hasDetails {
                details
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            dragHandle
            if hasDetails {
                Button(action: toggleExpanded) {
                    headerLabel
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
            } else {
                headerLabel
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            }
            Toggle("", isOn: enabledBinding)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!PluginEnableSwitch.allowsToggle(
                    preferenceEnabled: isPluginEnabled,
                    serviceBlocked: blockedServiceName != nil
                ))
        }
        .accessibilityActions {
            if canMoveUp {
                Button(String(localized: "上移", bundle: .module)) {
                    kernel.movePlugin(pluginID, earlier: true)
                }
            }
            if canMoveDown {
                Button(String(localized: "下移", bundle: .module)) {
                    kernel.movePlugin(pluginID, earlier: false)
                }
            }
        }
    }

    @ViewBuilder
    private var dragHandle: some View {
        let icon = Image(systemName: "line.3.horizontal")
            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
            .foregroundStyle(isDragging ? FluidTheme.ColorPalette.RUNNING_STRONG : (isHandleHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.caption))
            .frame(width: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE, height: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE)
            .background {
                if isHandleHovering && !isDragging {
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS - 4, style: .continuous)
                        .fill(FluidTheme.Surface.action)
                }
            }
            .contentShape(Rectangle())
            .onHover { isHandleHovering = $0 }
            .help(String(localized: "拖动排序", bundle: .module))
            .accessibilityHidden(true)
        if let dragHandleGesture {
            icon.gesture(dragHandleGesture)
        } else {
            icon
        }
    }

    private var headerLabel: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if hasDetails {
                Image(systemName: "chevron.right")
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE)
            }
            Text(plugin.displayName)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.primary)
        }
    }

    @ViewBuilder
    private var details: some View {
        if isServicesPlugin {
            serviceDirectoriesSection
        }
        if let page {
            SettingsInsetLabel(String(localized: "偏好", bundle: .module))
            ForEach(page.fields) { field in
                fieldRow(field, showsDivider: showsOpenShortcut || field.id != page.fields.last?.id)
                    .disabled(!isPluginEnabled)
            }
            if !isPluginEnabled {
                SettingsFootnote(text: String(localized: "已停用。打开开关后，上面的偏好才会生效。", bundle: .module))
            }
        }
        if showsOpenShortcut {
            SettingsInsetLabel(String(localized: "快捷键", bundle: .module))
            SettingsFootnote(text: String(localized: "「打开」和「打开页面」会打开菜单栏面板并切到这个工具。「直接执行」只做那一件事。「关闭」是不用这个快捷键，「默认」改回工具原来的按键。", bundle: .module))
            SettingsRow(
                String(localized: "打开", bundle: .module),
                hint: String(localized: "只展开这个工具的页面", bundle: .module),
                showsDivider: !commands.isEmpty
            ) {
                shortcutControls(
                    shortcut: openShortcut,
                    errorKey: PluginSettingsCardKeys.openShortcutErrorKey,
                    onCommit: commitOpenShortcut,
                    onClear: { setOpenShortcut("") },
                    onReset: resetOpenShortcut
                )
            }
        }
        if !commands.isEmpty {
            ForEach(commands) { command in
                SettingsRow(
                    command.title,
                    hint: command.showsPage ? String(localized: "打开页面", bundle: .module) : String(localized: "直接执行", bundle: .module),
                    showsDivider: command.id != commands.last?.id
                ) {
                    shortcutControls(
                        shortcut: kernel.effectiveShortcut(for: command) ?? "",
                        errorKey: command.id,
                        onCommit: { commitShortcut($0, command: command) },
                        onClear: { setOverride("", command: command) },
                        onReset: { resetShortcut(command: command) }
                    )
                }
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
                ShortcutCaptureControl(shortcut: shortcut, placeholder: String(localized: "无", bundle: .module)) { raw in
                    onCommit(raw)
                }
                SettingsActionButton(String(localized: "关闭", bundle: .module)) {
                    shortcutErrors[errorKey] = nil
                    onClear()
                }
                SettingsActionButton(String(localized: "默认", bundle: .module)) {
                    shortcutErrors[errorKey] = nil
                    onReset()
                }
            }
            if let error = shortcutErrors[errorKey] {
                Text(error)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.error)
            }
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: {
                PluginEnableSwitch.showsOn(
                    preferenceEnabled: kernel.isEnabled(pluginID),
                    serviceBlocked: blockedServiceName != nil
                )
            },
            set: { kernel.setEnabled($0, id: pluginID) }
        )
    }

    private func commitOpenShortcut(_ raw: String) {
        if let conflict = kernel.shortcutConflict(raw: raw, ignoringPluginOpenID: pluginID) {
            shortcutErrors[PluginSettingsCardKeys.openShortcutErrorKey] = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutErrors[PluginSettingsCardKeys.openShortcutErrorKey] = nil
        setOpenShortcut(raw)
    }

    private func resetOpenShortcut() {
        if let defaultShortcut = plugin.defaultOpenShortcut, !defaultShortcut.isEmpty,
           let conflict = kernel.shortcutConflict(raw: defaultShortcut, ignoringPluginOpenID: pluginID) {
            shortcutErrors[PluginSettingsCardKeys.openShortcutErrorKey] = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutErrors[PluginSettingsCardKeys.openShortcutErrorKey] = nil
        setOpenShortcut(nil)
    }

    private func resetShortcut(command: CommandContribution) {
        if let defaultShortcut = command.shortcut, !defaultShortcut.isEmpty,
           let conflict = kernel.shortcutConflict(raw: defaultShortcut, ignoringCommandID: command.id) {
            shortcutErrors[command.id] = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutErrors[command.id] = nil
        setOverride(nil, command: command)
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
            shortcutErrors[command.id] = String(localized: "已被\(conflict)占用", bundle: .module)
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
    private var serviceDirectoriesSection: some View {
        let directories = settingsStore.settings.serviceScanDirectories
        SettingsInsetLabel(String(localized: "扫描目录", bundle: .module))
        SettingsFootnote(text: String(localized: "默认不自动扫描任何目录。添加后自动识别 package.json、Workspace 与包管理器。", bundle: .module))
        if directories.isEmpty {
            SettingsRow(String(localized: "尚未添加目录", bundle: .module), showsDivider: false) {
                SettingsActionButton(String(localized: "添加目录…", bundle: .module), isProminent: true) {
                    ServiceDirectoryPicker.chooseDirectoryAsync { path in
                        if let path {
                            ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                        }
                    }
                }
            }
        } else {
            ForEach(directories, id: \.self) { directory in
                SettingsRow(directory) {
                    SettingsActionButton(String(localized: "移除", bundle: .module)) {
                        ServiceDirectoryPicker.removeDirectory(directory, from: settingsStore)
                    }
                }
            }
            SettingsRow("", showsDivider: false) {
                SettingsActionButton(String(localized: "添加目录…", bundle: .module)) {
                    ServiceDirectoryPicker.chooseDirectoryAsync { path in
                        if let path {
                            ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: PluginPreferenceField, showsDivider: Bool) -> some View {
        switch field {
        case .toggle(let id, let label, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled, showsDivider: showsDivider) {
                Toggle("", isOn: boolBinding(fieldID: id, defaultValue: defaultValue))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!isPluginEnabled)
            }
        case .stepper(let id, let label, let min, let max, let step, let defaultValue):
            let binding = numberBinding(fieldID: id, defaultValue: defaultValue)
            SettingsRow(label, isEnabled: isPluginEnabled, showsDivider: showsDivider) {
                Stepper(value: binding, in: min...max, step: step) {
                    Text(numberText(binding.wrappedValue))
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.caption)
                }
                .disabled(!isPluginEnabled)
            }
        case .text(let id, let label, let placeholder, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled, showsDivider: showsDivider) {
                TextField("", text: textBinding(fieldID: id, defaultValue: defaultValue), prompt: Text(placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                    .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
                    .background(FluidTheme.Canvas.page)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                            .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                    )
                    .disabled(!isPluginEnabled)
            }
        case .secure(let id, let label, let placeholder):
            SettingsRow(label, isEnabled: isPluginEnabled, showsDivider: showsDivider) {
                SecureField("", text: secureBinding(fieldID: id), prompt: Text(placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                    .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
                    .background(FluidTheme.Canvas.page)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                            .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                    )
                    .disabled(!isPluginEnabled)
            }
        case .picker(let id, let label, let options, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled, showsDivider: showsDivider) {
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
