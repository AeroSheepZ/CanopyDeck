import SwiftUI
import CanopyDeckKit

/// CanopyDeck 设置窗口：交互时序、外接热区、登录启动、权限状态与插件列表
@MainActor
struct SettingsView: View {
    var settingsStore = SettingsStore.shared
    var permissionManager = PermissionManager.shared
    var pluginRegistry = PluginRegistry.shared
    
    var body: some View {
        Form {
            Section("交互时序") {
                Stepper(value: hoverExpandDelayBinding, in: 40...600, step: 10) {
                    LabeledContent("悬停展开延迟") {
                        Text("\(settingsStore.settings.hoverExpandDelayMs) ms")
                    }
                }
                Stepper(value: collapseDelayBinding, in: 100...1200, step: 20) {
                    LabeledContent("收起宽限缓冲") {
                        Text("\(settingsStore.settings.collapseDelayMs) ms")
                    }
                }
            }
            
            Section("外接显示器") {
                Toggle("启用顶部热区唤出", isOn: externalHotZoneBinding)
            }
            
            Section("通用") {
                Toggle("登录时启动", isOn: launchAtLoginBinding)
            }
            
            Section("插件") {
                if pluginRegistry.allPlugins.isEmpty {
                    Text("暂无已注册插件")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(pluginRegistry.allPlugins.enumerated()), id: \.offset) { _, plugin in
                        LabeledContent(plugin.manifest.name) {
                            Text("\(priorityLabel(plugin.manifest.priority)) · \(plugin.isEngaged ? "实况中" : "待命")")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            
            Section("权限") {
                LabeledContent("辅助功能") {
                    Text(permissionManager.isAccessibilityGranted ? "已授权" : "未授权")
                        .foregroundStyle(permissionManager.isAccessibilityGranted ? .secondary : .primary)
                }
                LabeledContent("屏幕录制") {
                    Text(permissionManager.isScreenCaptureGranted ? "已授权" : "未授权")
                        .foregroundStyle(permissionManager.isScreenCaptureGranted ? .secondary : .primary)
                }
                HStack {
                    Button("前往辅助功能设置") {
                        PermissionManager.openSystemSettings(for: .accessibility)
                    }
                    Button("前往屏幕录制设置") {
                        PermissionManager.openSystemSettings(for: .screenCapture)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 500)
        .onAppear {
            permissionManager.refreshStatus()
        }
    }
    
    private var hoverExpandDelayBinding: Binding<Int> {
        Binding(
            get: { settingsStore.settings.hoverExpandDelayMs },
            set: { newValue in
                settingsStore.update { $0.hoverExpandDelayMs = newValue }
            }
        )
    }
    
    private var collapseDelayBinding: Binding<Int> {
        Binding(
            get: { settingsStore.settings.collapseDelayMs },
            set: { newValue in
                settingsStore.update { $0.collapseDelayMs = newValue }
            }
        )
    }
    
    private var externalHotZoneBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.settings.enableExternalHotZone },
            set: { newValue in
                settingsStore.update { $0.enableExternalHotZone = newValue }
            }
        )
    }
    
    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.settings.launchAtLogin },
            set: { newValue in
                settingsStore.update { $0.launchAtLogin = newValue }
                LoginItemManager.applyCurrentSetting()
            }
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
