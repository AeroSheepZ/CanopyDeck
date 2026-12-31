import CanopyDeckKit
import SwiftUI

/// 单条工具偏好字段渲染器，供通用页「工具偏好」复用。
@MainActor
struct PluginPreferenceFieldRow: View {
    let pluginID: String
    let field: PluginPreferenceField
    let isPluginEnabled: Bool
    let showsDivider: Bool
    var settingsStore = SettingsStore.shared

    var body: some View {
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
