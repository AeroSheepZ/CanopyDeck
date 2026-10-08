import SwiftUI
import CanopyDeckKit
import CanopyPluginSPI

/// 插件设置页：已注册插件的启用状态与优先级仲裁视图，以及插件偏好自动生成表单
@MainActor
struct PluginSettingsPage: View {
    var pluginRegistry = PluginRegistry.shared
    var settingsStore = SettingsStore.shared
    
    var body: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            hotKeyConflictsCard
            registeredPluginsCard
            pluginPreferencesCards
        }
    }
    
    // MARK: - 快捷键冲突警示卡片 (Spec 5.3 裁决支持)
    
    @ViewBuilder
    private var hotKeyConflictsCard: some View {
        if !pluginRegistry.hotKeyConflicts.isEmpty {
            SettingsCard("快捷键冲突提醒") {
                ForEach(Array(pluginRegistry.hotKeyConflicts.enumerated()), id: \.offset) { index, conflict in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                            .foregroundColor(.orange)
                        
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                            switch conflict {
                            case .conflict(let shortcut, let existingPluginID):
                                Text("快捷键 \(shortcut) 冲突")
                                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                                    .foregroundColor(.white)
                                Text("已被插件 \(existingPluginID) 优先占用，请在对应插件配置中调整")
                                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                            case .invalidFormat(let shortcut):
                                Text("快捷键 \(shortcut) 格式无效")
                                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                                    .foregroundColor(.white)
                                Text("必须包含修饰键与字母键（如 cmd+shift+k）")
                                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                            case .systemRegistrationFailed(let shortcut):
                                Text("快捷键 \(shortcut) 注册失败")
                                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                                    .foregroundColor(.white)
                                Text("系统拒绝了这次热键占用，命令仍可从耳翼触发")
                                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                            }
                        }
                        Spacer()
                    }
                }
            }
        }
    }
    
    // MARK: - 已注册插件卡片
    
    private var registeredPluginsCard: some View {
        SettingsCard("已注册插件") {
            let plugins = pluginRegistry.xpcPlugins
            
            if plugins.isEmpty {
                Text("暂无插件")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                ForEach(Array(plugins.enumerated()), id: \.element.id) { index, instance in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    pluginRow(for: instance)
                }
            }
        }
    }
    
    /// 插件行：图标、名称、优先级与实况状态、启用开关（异常熔断时显式警示）
    private func pluginRow(for instance: PluginProcessInstance) -> some View {
        let isEnabled = pluginRegistry.isEnabled(pluginID: instance.id)
        let manifest = instance.manifest ?? instance.descriptor?.manifest
        let iconName = manifest?.iconSystemName ?? "puzzlepiece.extension"
        let name = manifest?.name ?? instance.id
        
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Image(systemName: iconName)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                .foregroundColor(instance.isDegraded ? .orange : FluidTheme.Panel.ACCENT_COLOR)
            
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(name)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                
                Text(instance.statusDescription(isEnabled: isEnabled))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
            
            Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            
            Toggle("", isOn: enabledBinding(forPluginID: instance.id))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(instance.isDegraded)
        }
    }
    
    // MARK: - 插件偏好自动生成表单
    
    @ViewBuilder
    private var pluginPreferencesCards: some View {
        let configurablePlugins = pluginRegistry.xpcPlugins.filter { instance in
            guard let fields = instance.descriptor?.preferenceSchema.fields else { return false }
            return !fields.isEmpty
        }
        
        ForEach(configurablePlugins) { instance in
            if let descriptor = instance.descriptor {
                preferenceCard(for: instance, descriptor: descriptor)
            }
        }
    }
    
    private func preferenceCard(for instance: PluginProcessInstance, descriptor: PluginDescriptor) -> some View {
        let isEnabled = pluginRegistry.isEnabled(pluginID: instance.id)
        let fields = descriptor.preferenceSchema.fields
        
        return SettingsCard("\(descriptor.manifest.name) 偏好") {
            ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                if index > 0 {
                    SettingsRowDivider()
                }
                fieldRow(forPluginID: instance.id, field: field, isPluginEnabled: isEnabled)
            }
        }
    }
    
    @ViewBuilder
    private func fieldRow(forPluginID pluginID: String, field: PreferenceField, isPluginEnabled: Bool) -> some View {
        let id = field.id
        let label = field.label
        
        switch field {
        case .toggle(_, _, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: defaultValue,
                extract: { if case .bool(let v) = $0 { return v }; return nil },
                wrap: { .bool($0) }
            )
            SettingsToggleRow(label: label, isEnabled: isPluginEnabled, isOn: binding)
            
        case .stepper(_, _, let min, let max, let step, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: Int(defaultValue),
                extract: { if case .number(let v) = $0 { return Int(v) }; return nil },
                wrap: { .number(Double($0)) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                SettingsStepper(
                    value: binding,
                    range: Int(min)...Int(max),
                    step: Swift.max(1, Int(step)),
                    unit: "",
                    isEnabled: isPluginEnabled
                )
            }
            
        case .text(_, _, let placeholder, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: defaultValue,
                extract: { if case .text(let v) = $0 { return v }; return nil },
                wrap: { .text($0) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                TextField(placeholder, text: binding)
                    .pluginInputFieldStyle(isEnabled: isPluginEnabled)
            }
            
        case .secure(_, _, let placeholder):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: "",
                extract: { if case .secure(let v) = $0 { return v }; return nil },
                wrap: { .secure($0) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                SecureField(placeholder, text: binding)
                    .pluginInputFieldStyle(isEnabled: isPluginEnabled)
            }
            
        case .picker(_, _, let options, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: defaultValue,
                extract: { if case .selection(let v) = $0 { return v }; return nil },
                wrap: { .selection($0) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Picker("", selection: binding) {
                    ForEach(options, id: \.value) { opt in
                        Text(opt.label).tag(opt.value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .disabled(!isPluginEnabled)
            }
        }
    }
    
    private func preferenceBinding<T>(
        pluginID: String,
        fieldID: String,
        default defaultVal: T,
        extract: @escaping (PluginPreferenceValue) -> T?,
        wrap: @escaping (T) -> PluginPreferenceValue
    ) -> Binding<T> {
        let prefs = settingsStore.pluginPreferences(for: pluginID)
        return Binding(
            get: {
                if let val = prefs[fieldID], let extracted = extract(val) {
                    return extracted
                }
                return defaultVal
            },
            set: { newValue in
                pluginRegistry.updatePluginPreference(pluginID: pluginID, fieldID: fieldID, value: wrap(newValue))
            }
        )
    }
    
    private func enabledBinding(forPluginID pluginID: String) -> Binding<Bool> {
        Binding(
            get: { pluginRegistry.isEnabled(pluginID: pluginID) },
            set: { pluginRegistry.setEnabled($0, forPluginID: pluginID) }
        )
    }
}

/// 插件输入框统一视觉修饰器（抽取复用，消除重复样式代码）
private struct PluginInputFieldModifier: ViewModifier {
    let isEnabled: Bool
    
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
            .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
            .cornerRadius(FluidTheme.Panel.INPUT_CORNER_RADIUS)
            .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
            .disabled(!isEnabled)
    }
}

private extension View {
    func pluginInputFieldStyle(isEnabled: Bool) -> some View {
        modifier(PluginInputFieldModifier(isEnabled: isEnabled))
    }
}
