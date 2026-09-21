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
    
    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            Text("\(value) \(unit)")
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
        }
    }
}

/// 设置面板开关行：统一标签与右侧开关控件
struct SettingsToggleRow: View {
    let label: String
    let isOn: Binding<Bool>
    
    var body: some View {
        SettingsRow(label) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
}
