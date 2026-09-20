import SwiftUI
import CanopyDeckKit

/// CanopyDeck 灵动岛内嵌设置面板：交互时序、外接热区、登录启动、权限状态与插件列表
@MainActor
struct SettingsView: View {
    var settingsStore = SettingsStore.shared
    var permissionManager = PermissionManager.shared
    var pluginRegistry = PluginRegistry.shared
    
    @State private var selectedTab: SettingsTab = .general
    
    enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "偏好配置"
        case status = "权限与插件"
        
        var id: String { rawValue }
    }
    
    var body: some View {
        VStack(spacing: 8) {
            // 分段选择器
            Picker("", selection: $selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    if selectedTab == .general {
                        generalSection
                    } else {
                        statusSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .padding(.bottom, 12)
        .onAppear {
            permissionManager.refreshStatus()
        }
    }
    
    @ViewBuilder
    private var generalSection: some View {
        // 交互时序卡片
        VStack(alignment: .leading, spacing: 6) {
            Text("交互时序")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
            
            VStack(spacing: 8) {
                HStack {
                    Text("悬停展开延迟")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Stepper(value: hoverExpandDelayBinding, in: 40...600, step: 10) {
                        Text("\(settingsStore.settings.hoverExpandDelayMs) ms")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
                
                Divider().background(Color.white.opacity(0.1))
                
                HStack {
                    Text("收起宽限缓冲")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Stepper(value: collapseDelayBinding, in: 100...1200, step: 20) {
                        Text("\(settingsStore.settings.collapseDelayMs) ms")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.06))
            .cornerRadius(8)
        }
        
        // 选项开关卡片
        VStack(alignment: .leading, spacing: 6) {
            Text("系统与外接屏")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
            
            VStack(spacing: 8) {
                Toggle(isOn: externalHotZoneBinding) {
                    Text("外接平直屏顶部热区唤出")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                }
                .toggleStyle(.switch)
                
                Divider().background(Color.white.opacity(0.1))
                
                Toggle(isOn: launchAtLoginBinding) {
                    Text("登录时自动启动")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                }
                .toggleStyle(.switch)
            }
            .padding(10)
            .background(Color.white.opacity(0.06))
            .cornerRadius(8)
        }
    }
    
    @ViewBuilder
    private var statusSection: some View {
        // 系统权限卡片
        VStack(alignment: .leading, spacing: 6) {
            Text("系统权限")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
            
            VStack(spacing: 8) {
                HStack {
                    Text("辅助功能 (碰顶感知)")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Text(permissionManager.isAccessibilityGranted ? "已授权" : "未授权")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(permissionManager.isAccessibilityGranted ? .green : .orange)
                    Button("设置") {
                        PermissionManager.openSystemSettings(for: .accessibility)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(4)
                }
                
                Divider().background(Color.white.opacity(0.1))
                
                HStack {
                    Text("屏幕录制 (视口探测)")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Text(permissionManager.isScreenCaptureGranted ? "已授权" : "未授权")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(permissionManager.isScreenCaptureGranted ? .green : .secondary)
                    Button("设置") {
                        PermissionManager.openSystemSettings(for: .screenCapture)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(4)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.06))
            .cornerRadius(8)
        }
        
        // 插件列表卡片
        VStack(alignment: .leading, spacing: 6) {
            Text("已注册插件")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
            
            VStack(spacing: 6) {
                if pluginRegistry.allPlugins.isEmpty {
                    Text("暂无插件")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.4))
                } else {
                    ForEach(Array(pluginRegistry.allPlugins.enumerated()), id: \.offset) { _, plugin in
                        HStack {
                            Image(systemName: plugin.manifest.iconSystemName)
                                .font(.system(size: 11))
                                .foregroundColor(.yellow)
                            Text(plugin.manifest.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.9))
                            Spacer()
                            Text("\(priorityLabel(plugin.manifest.priority)) · \(plugin.isEngaged ? "实况中" : "待命")")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.5))
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.06))
            .cornerRadius(8)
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
