import SwiftUI
import CanopyDeckKit

/// 插件设置页：已注册插件的启用状态与优先级仲裁视图
@MainActor
struct PluginSettingsPage: View {
    var pluginRegistry = PluginRegistry.shared
    
    var body: some View {
        SettingsCard("已注册插件") {
            if pluginRegistry.allPlugins.isEmpty {
                Text("暂无插件")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                ForEach(Array(pluginRegistry.allPlugins.enumerated()), id: \.element.manifest.id) { index, plugin in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    pluginRow(for: plugin)
                }
            }
        }
    }
    
    /// 单个插件行：图标、名称、优先级与实况状态、启用开关
    private func pluginRow(for plugin: any CanopyPlugin) -> some View {
        let isEnabled = pluginRegistry.isEnabled(pluginID: plugin.manifest.id)
        
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Image(systemName: plugin.manifest.iconSystemName)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                .foregroundColor(FluidTheme.Panel.ACCENT_COLOR)
            
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(plugin.manifest.name)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                
                Text(pluginStatusDescription(for: plugin, isEnabled: isEnabled))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
            
            Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            
            Toggle("", isOn: enabledBinding(forPluginID: plugin.manifest.id))
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
    
    /// 插件状态描述：优先级可读名 + 启用与实况状态
    private func pluginStatusDescription(for plugin: any CanopyPlugin, isEnabled: Bool) -> String {
        let priority = priorityLabel(plugin.manifest.priority)
        guard isEnabled else { return "\(priority) · 已停用" }
        return "\(priority) · \(plugin.isEngaged ? "实况中" : "待命")"
    }
    
    private func enabledBinding(forPluginID pluginID: String) -> Binding<Bool> {
        Binding(
            get: { pluginRegistry.isEnabled(pluginID: pluginID) },
            set: { pluginRegistry.setEnabled($0, forPluginID: pluginID) }
        )
    }
    
    /// 插件优先级可读名（界面文案映射）
    private func priorityLabel(_ priority: PluginPriority) -> String {
        switch priority {
        case .passiveStatus:
            return "被动状态"
        case .contextualMedia:
            return "上下文媒体"
        case .physicalInteraction:
            return "物理高频交互"
        }
    }
}
