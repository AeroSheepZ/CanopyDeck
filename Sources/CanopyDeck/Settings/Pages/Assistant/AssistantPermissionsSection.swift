import CanopyDeckKit
import SwiftUI

/// 助手页「权限」分段：需显式授权的高危/隐私命令置顶，普通命令按工具分组折叠并显示开放数量摘要。
@MainActor
struct AssistantPermissionsSection: View {
    var model: AssistantSettingsModel
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared

    private struct CommandEntry: Identifiable {
        let plugin: any CanopyPlugin
        let command: CommandContribution
        var id: String { command.id }
    }

    private var explicitOptInEntries: [CommandEntry] {
        _ = settingsStore.settings.pluginOrder
        _ = settingsStore.settings.disabledPluginIDs
        return kernel.orderedPlugins().flatMap { plugin -> [CommandEntry] in
            guard kernel.isEnabled(plugin.id) else { return [] }
            return kernel.commands
                .filter { $0.ownerID == plugin.id && $0.listed && $0.requiresExplicitAssistantOptIn }
                .map { CommandEntry(plugin: plugin, command: $0) }
        }
    }

    private var standardGroups: [(plugin: any CanopyPlugin, commands: [CommandContribution])] {
        _ = settingsStore.settings.pluginOrder
        _ = settingsStore.settings.disabledPluginIDs
        return kernel.orderedPlugins().compactMap { plugin in
            guard kernel.isEnabled(plugin.id) else { return nil }
            let commands = kernel.commands.filter {
                $0.ownerID == plugin.id && $0.listed && !$0.requiresExplicitAssistantOptIn
            }
            guard !commands.isEmpty else { return nil }
            return (plugin, commands)
        }
    }

    var body: some View {
        if !explicitOptInEntries.isEmpty {
            SettingsCard(String(localized: "需显式授权", bundle: .module)) {
                SettingsFootnote(text: String(localized: "以下操作涉及高危终止或敏感数据，默认关闭。开启后本机助手（CLI / MCP）才可调用。", bundle: .module))
                ForEach(explicitOptInEntries) { entry in
                    let missingPrereqs = !kernel.arePrerequisitesAllowed(for: entry.command.id, settings: settingsStore.settings)
                    let hint = explicitOptInHint(pluginName: entry.plugin.displayName, missingPrereqs: missingPrereqs)
                    SettingsRow(
                        entry.command.title,
                        hint: hint,
                        showsDivider: entry.id != explicitOptInEntries.last?.id
                    ) {
                        Toggle("", isOn: agentBinding(entry.command))
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }
        }
        SettingsCard(String(localized: "普通命令", bundle: .module)) {
            SettingsFootnote(text: String(localized: "同时控制 canopy CLI 与 CanopyMCP 可见并可执行的命令。工具页停用的工具不会出现。", bundle: .module))
            if standardGroups.isEmpty {
                SettingsFootnote(text: String(localized: "没有可以交给助手的命令", bundle: .module))
            } else {
                ForEach(standardGroups, id: \.plugin.id) { group in
                    let allowedCount = group.commands.filter {
                        kernel.isCommandAllowedForAssistant($0, settings: settingsStore.settings)
                    }.count
                    if group.plugin.id != standardGroups.first?.plugin.id {
                        SettingsDivider()
                    }
                    DisclosureGroup(isExpanded: groupExpandedBinding(for: group.plugin.id)) {
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                            ForEach(group.commands) { command in
                                let missingPrereqs = !kernel.arePrerequisitesAllowed(for: command.id, settings: settingsStore.settings)
                                SettingsRow(
                                    command.title,
                                    hint: missingPrereqs
                                        ? String(localized: "需同时开启前置命令（启动或复用服务、停止服务）才会对本机助手生效", bundle: .module)
                                        : nil,
                                    showsDivider: command.id != group.commands.last?.id
                                ) {
                                    Toggle("", isOn: agentBinding(command))
                                        .toggleStyle(.switch)
                                        .labelsHidden()
                                }
                            }
                        }
                        .padding(.top, FluidTheme.Panel.SECTION_SPACING)
                    } label: {
                        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                            Text(group.plugin.displayName)
                                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                                .foregroundStyle(FluidTheme.Ink.primary)
                            Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                            Text(String(localized: "已开放 \(allowedCount) / \(group.commands.count)", bundle: .module))
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                                .foregroundStyle(FluidTheme.Ink.caption)
                        }
                    }
                }
            }
        }
    }

    private func explicitOptInHint(pluginName: String, missingPrereqs: Bool) -> String {
        guard missingPrereqs else { return pluginName }
        let prereqHint = String(localized: "需同时开启前置命令（启动或复用服务、停止服务）才会对本机助手生效", bundle: .module)
        return "\(pluginName) · \(prereqHint)"
    }

    private func groupExpandedBinding(for pluginID: String) -> Binding<Bool> {
        Binding(
            get: { model.expandedPermissionPluginIDs.contains(pluginID) },
            set: { expanded in
                if expanded {
                    model.expandedPermissionPluginIDs.insert(pluginID)
                } else {
                    model.expandedPermissionPluginIDs.remove(pluginID)
                }
            }
        )
    }

    private func agentBinding(_ command: CommandContribution) -> Binding<Bool> {
        Binding(
            get: { kernel.isCommandAllowedForAssistant(command, settings: settingsStore.settings) },
            set: { visible in
                settingsStore.update { settings in
                    if command.requiresExplicitAssistantOptIn {
                        if visible {
                            settings.assistantAllowedCommandIDs.insert(command.id)
                        } else {
                            settings.assistantAllowedCommandIDs.remove(command.id)
                        }
                    } else {
                        if visible {
                            settings.assistantHiddenCommandIDs.remove(command.id)
                        } else {
                            settings.assistantHiddenCommandIDs.insert(command.id)
                        }
                    }
                }
            }
        )
    }
}
