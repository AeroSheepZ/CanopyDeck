import SwiftUI
import CanopyDeckKit

/// 工具页：内置工具的启停、顺序、偏好与快捷键。
@MainActor
struct SettingsToolsForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var expandedPluginID: String?

    private var tools: [any CanopyPlugin] {
        _ = settingsStore.settings.pluginOrder
        return kernel.orderedPlugins().filter { !$0.isViewport && !$0.isService }
    }

    var body: some View {
        SettingsPage(title: String(localized: "工具", bundle: .module)) {
            SettingsCard(String(localized: "内置工具", bundle: .module)) {
                SettingsFootnote(text: String(localized: "排在前面的工具，在菜单栏面板的切换条里也排在前面。", bundle: .module))
                if tools.isEmpty {
                    SettingsFootnote(text: String(localized: "没有工具", bundle: .module))
                } else {
                    ForEach(tools, id: \.id) { plugin in
                        if plugin.id != tools.first?.id {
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
            }
        }
    }
}
