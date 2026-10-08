import SwiftUI
import CanopyDeckKit

/// 设置面板行内胶囊操作按钮（如「设置」「申请授权」「恢复默认」）
struct SettingsActionButton: View {
    let title: String
    let isProminent: Bool
    let action: () -> Void
    
    init(_ title: String, isProminent: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isProminent = isProminent
        self.action = action
    }
    
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .background(
                    Color.white.opacity(
                        isProminent
                            ? FluidTheme.Panel.ACTION_PROMINENT_BACKGROUND_OPACITY
                            : FluidTheme.Panel.ACTION_BACKGROUND_OPACITY
                    )
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 设置面板数值步进行：等宽数值回显 + 步进控件
struct SettingsStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    let isEnabled: Bool
    
    init(value: Binding<Int>, range: ClosedRange<Int>, step: Int, unit: String, isEnabled: Bool = true) {
        self._value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.isEnabled = isEnabled
    }
    
    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            Text("\(value) \(unit)")
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
        }
        // 禁用必须真实生效：仅置灰外观而步进器仍可点击，等于伪造一个不生效的偏好
        .disabled(!isEnabled)
    }
}

/// 设置面板开关行：统一标签与右侧开关控件
struct SettingsToggleRow: View {
    let label: String
    let hint: String?
    let isEnabled: Bool
    let isOn: Binding<Bool>
    
    init(label: String, hint: String? = nil, isEnabled: Bool = true, isOn: Binding<Bool>) {
        self.label = label
        self.hint = hint
        self.isEnabled = isEnabled
        self.isOn = isOn
    }
    
    var body: some View {
        SettingsRow(label, hint: hint, isEnabled: isEnabled) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                // 禁用必须真实生效：仅置灰外观而开关仍可拨动，等于伪造一个不生效的偏好
                .disabled(!isEnabled)
        }
    }
}

/// 一组快捷键键帽。符号由平台从快捷键声明转换，插件不自己画。
struct SettingsShortcutKeys: View {
    let symbols: [String]
    
    var body: some View {
        HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
            ForEach(symbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                    .padding(.horizontal, FluidTheme.Panel.KEYCAP_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
            }
        }
    }
}
