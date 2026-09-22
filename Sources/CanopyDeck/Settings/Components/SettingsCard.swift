import SwiftUI
import CanopyDeckKit

/// 设置面板分组卡片容器：统一分组标题、卡片内边距、底色与圆角
struct SettingsCard<Content: View>: View {
    let title: String
    let content: Content
    
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.GROUP_TITLE_FONT_SIZE, weight: .semibold))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
            
            VStack(spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                content
            }
            .padding(FluidTheme.Panel.CARD_PADDING)
            .background(Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY))
            .cornerRadius(FluidTheme.Panel.CARD_CORNER_RADIUS)
        }
    }
}

/// 设置面板单行控件容器：左侧标签 + 右侧控件槽，支持整行禁用置灰
struct SettingsRow<Control: View>: View {
    let label: String
    let hint: String?
    let isEnabled: Bool
    let control: Control
    
    init(_ label: String, hint: String? = nil, isEnabled: Bool = true, @ViewBuilder control: () -> Control) {
        self.label = label
        self.hint = hint
        self.isEnabled = isEnabled
        self.control = control()
    }
    
    var body: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(label)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                
                if let hint {
                    Text(hint)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                }
            }
            Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            control
        }
        .opacity(isEnabled ? 1.0 : FluidTheme.Panel.TEXT_DISABLED_OPACITY)
    }
}

/// 设置面板行间分隔线：统一厚度与白色不透明度
struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(FluidTheme.Panel.DIVIDER_OPACITY))
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }
}
