import CanopyDeckKit
import SwiftUI

/// 快捷键总览页：集中管理全局打开与可直接执行的命令快捷键，直观排查冲突。
@MainActor
struct SettingsShortcutsForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var shortcutErrors: [String: String] = [:]
    @State private var activeRecordingID: String?

    private var tools: [any CanopyPlugin] {
        _ = settingsStore.settings.pluginOrder
        return kernel.orderedPlugins().filter { !$0.isViewport && !$0.isService }
    }

    var body: some View {
        SettingsPage(title: String(localized: "快捷键", bundle: .module)) {
            SettingsCard(String(localized: "全局快捷键", bundle: .module)) {
                SettingsFootnote(text: String(localized: "点击键帽即可重新录制，按 Esc 取消。清除后不触发该操作，恢复默认仅在自定义覆盖后出现。", bundle: .module))
                if tools.isEmpty {
                    SettingsFootnote(text: String(localized: "没有工具", bundle: .module))
                } else {
                    ForEach(tools, id: \.id) { plugin in
                        let directCommands = shortcutCommands(for: plugin.id)
                        let enabled = kernel.isEnabled(plugin.id)
                        SettingsInsetLabel(plugin.displayName)
                            .padding(.top, plugin.id == tools.first?.id ? 0 : FluidTheme.Panel.SECTION_SPACING)
                        SettingsRow(
                            String(localized: "打开面板", bundle: .module),
                            hint: enabled ? nil : String(localized: "工具已停用", bundle: .module),
                            isEnabled: enabled,
                            showsDivider: !directCommands.isEmpty || plugin.id != tools.last?.id
                        ) {
                            shortcutControls(
                                shortcut: kernel.effectiveOpenShortcut(for: plugin.id) ?? "",
                                hasOverride: settingsStore.settings.pluginOpenShortcuts[plugin.id] != nil,
                                errorKey: openErrorKey(for: plugin.id),
                                isEnabled: enabled,
                                onCommit: { commitOpenShortcut($0, for: plugin) },
                                onClear: { clearOpenShortcut(for: plugin) },
                                onReset: { resetOpenShortcut(for: plugin) }
                            )
                        }
                        ForEach(directCommands) { command in
                            let key = UserSettings.commandShortcutKey(pluginID: command.ownerID, commandID: command.id)
                            let hasOverride = settingsStore.settings.commandShortcutOverrides[key] != nil
                            let effective = kernel.effectiveShortcut(for: command) ?? ""
                            let hint: String = {
                                if !command.showsPage {
                                    return String(localized: "直接执行", bundle: .module)
                                }
                                if hasOverride {
                                    return effective.isEmpty
                                        ? String(localized: "已清除", bundle: .module)
                                        : String(localized: "已有自定义快捷键", bundle: .module)
                                }
                                return String(localized: "工具默认快捷键", bundle: .module)
                            }()
                            SettingsRow(
                                command.title,
                                hint: hint,
                                isEnabled: enabled,
                                showsDivider: command.id != directCommands.last?.id || plugin.id != tools.last?.id
                            ) {
                                shortcutControls(
                                    shortcut: effective,
                                    hasOverride: hasOverride,
                                    errorKey: command.id,
                                    isEnabled: enabled,
                                    onCommit: { commitShortcut($0, command: command) },
                                    onClear: { clearShortcut(command: command) },
                                    onReset: { resetShortcut(command: command) }
                                )
                            }
                        }
                    }
                }
            }
        }
        .onDisappear {
            activeRecordingID = nil
        }
    }

    private func recordingBinding(for key: String) -> Binding<Bool> {
        Binding(
            get: { activeRecordingID == key },
            set: { shouldRecord in
                if shouldRecord {
                    activeRecordingID = key
                } else if activeRecordingID == key {
                    activeRecordingID = nil
                }
            }
        )
    }

    /// 去重隐藏与插件「打开」重复且无绑定/覆盖的 `showsPage` 命令，同时保留已有自定义或默认按键的条目。
    private func shortcutCommands(for pluginID: String) -> [CommandContribution] {
        kernel.commands.filter { command in
            guard command.ownerID == pluginID, command.listed, !command.requiresParameters else { return false }
            if !command.showsPage { return true }
            let key = UserSettings.commandShortcutKey(pluginID: command.ownerID, commandID: command.id)
            if settingsStore.settings.commandShortcutOverrides[key] != nil { return true }
            return !(command.shortcut ?? "").isEmpty
        }
    }

    private func openErrorKey(for pluginID: String) -> String {
        "open:\(pluginID)"
    }

    private func shortcutControls(
        shortcut: String,
        hasOverride: Bool,
        errorKey: String,
        isEnabled: Bool,
        onCommit: @escaping (String) -> Void,
        onClear: @escaping () -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .trailing, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                ShortcutCaptureControl(
                    shortcut: shortcut,
                    placeholder: String(localized: "未设置", bundle: .module),
                    isRecording: recordingBinding(for: errorKey)
                ) { raw in
                    onCommit(raw)
                }
                .disabled(!isEnabled)
                if !shortcut.isEmpty {
                    SettingsActionButton(String(localized: "清除", bundle: .module), isEnabled: isEnabled) {
                        if activeRecordingID == errorKey { activeRecordingID = nil }
                        shortcutErrors[errorKey] = nil
                        onClear()
                    }
                }
                if hasOverride {
                    SettingsActionButton(String(localized: "默认", bundle: .module), isEnabled: isEnabled) {
                        if activeRecordingID == errorKey { activeRecordingID = nil }
                        shortcutErrors[errorKey] = nil
                        onReset()
                    }
                }
            }
            if let error = shortcutErrors[errorKey] {
                Text(error)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.error)
            }
        }
    }

    private func commitOpenShortcut(_ raw: String, for plugin: any CanopyPlugin) {
        let errorKey = openErrorKey(for: plugin.id)
        if let conflict = kernel.shortcutConflict(raw: raw, ignoringPluginOpenID: plugin.id) {
            shortcutErrors[errorKey] = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutErrors[errorKey] = nil
        let defaultShortcut = plugin.defaultOpenShortcut ?? ""
        setOpenShortcut(raw == defaultShortcut ? nil : raw, for: plugin.id)
    }

    private func clearOpenShortcut(for plugin: any CanopyPlugin) {
        let defaultShortcut = plugin.defaultOpenShortcut ?? ""
        setOpenShortcut(defaultShortcut.isEmpty ? nil : "", for: plugin.id)
    }

    private func resetOpenShortcut(for plugin: any CanopyPlugin) {
        let errorKey = openErrorKey(for: plugin.id)
        if let defaultShortcut = plugin.defaultOpenShortcut, !defaultShortcut.isEmpty,
           let conflict = kernel.shortcutConflict(raw: defaultShortcut, ignoringPluginOpenID: plugin.id) {
            shortcutErrors[errorKey] = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutErrors[errorKey] = nil
        setOpenShortcut(nil, for: plugin.id)
    }

    private func setOpenShortcut(_ raw: String?, for pluginID: String) {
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
        let defaultShortcut = command.shortcut ?? ""
        setOverride(raw == defaultShortcut ? nil : raw, command: command)
    }

    private func clearShortcut(command: CommandContribution) {
        let defaultShortcut = command.shortcut ?? ""
        setOverride(defaultShortcut.isEmpty ? nil : "", command: command)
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
}
