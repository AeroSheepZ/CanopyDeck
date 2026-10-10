import SwiftUI
import CanopyDeckKit

/// 插件页：外壳、服务、工具分开列，本地助手只控制命令是否对助手开放。
@MainActor
struct PluginSettingsPage: View {
    var kernel = Kernel.shared

    var body: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            shellCard
            if !services.isEmpty {
                pluginCard("服务", plugins: services, hint: { _ in
                    "给别的工具提供能力。关掉后，依赖它的工具会一起停"
                })
            }
            pluginCard("工具", plugins: tools, hint: nil)
            agentCard
        }
    }

    private var shells: [any CanopyPlugin] {
        kernel.plugins.filter { isShell($0.id) }
    }

    private var services: [any CanopyPlugin] {
        kernel.plugins.filter { $0.isService }
    }

    private var tools: [any CanopyPlugin] {
        kernel.plugins.filter { !isShell($0.id) && !$0.isService }
    }

    private var shellCard: some View {
        SettingsCard("外壳") {
            pluginToggles(shells, hint: shellHint)
        }
    }

    private func pluginCard(
        _ title: String,
        plugins: [any CanopyPlugin],
        hint: ((any CanopyPlugin) -> String?)?
    ) -> some View {
        SettingsCard(title) {
            if plugins.isEmpty {
                SettingsRow("没有\(title)") { EmptyView() }
            } else {
                pluginToggles(plugins, hint: hint)
            }
        }
    }

    @ViewBuilder
    private func pluginToggles(
        _ plugins: [any CanopyPlugin],
        hint: ((any CanopyPlugin) -> String?)?
    ) -> some View {
        ForEach(Array(plugins.enumerated()), id: \.element.id) { index, plugin in
            if index > 0 {
                SettingsRowDivider()
            }
            SettingsToggleRow(
                label: plugin.displayName,
                hint: hint?(plugin),
                isOn: Binding(
                    get: { kernel.isEnabled(plugin.id) },
                    set: { kernel.setEnabled($0, id: plugin.id) }
                )
            )
        }
    }

    private var agentCard: some View {
        SettingsCard("对本地助手开放") {
            SettingsRow(
                "调用范围",
                hint: "打开后本机助手可以调用。菜单栏和命令面板里的命令不受这个开关影响。"
            ) {
                EmptyView()
            }
            let groups = commandGroups
            if groups.isEmpty {
                SettingsRowDivider()
                SettingsRow("没有命令") { EmptyView() }
            } else {
                ForEach(Array(groups.enumerated()), id: \.element.ownerID) { _, group in
                    SettingsRowDivider()
                    SettingsRow(group.ownerName) { EmptyView() }
                    ForEach(group.commands) { command in
                        SettingsRowDivider()
                        SettingsToggleRow(
                            label: command.title,
                            isOn: Binding(
                                get: { !SettingsStore.shared.settings.mcpHiddenCommandIDs.contains(command.id) },
                                set: { visible in
                                    SettingsStore.shared.update { settings in
                                        if visible {
                                            settings.mcpHiddenCommandIDs.remove(command.id)
                                        } else {
                                            settings.mcpHiddenCommandIDs.insert(command.id)
                                        }
                                    }
                                }
                            )
                        )
                    }
                }
            }
        }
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
