import SwiftUI
import CanopyDeckKit

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(FluidTheme.Surface.hairline)
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }
}

/// 同一张工具卡片里的小节名。
struct SettingsInsetLabel: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
            .foregroundStyle(FluidTheme.Ink.secondary)
    }
}

/// 助手页紧凑状态圆点徽章。
struct AssistantStatusPill: View {
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
            Circle()
                .fill(color)
                .frame(
                    width: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE,
                    height: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE
                )
            Text(label)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// 助手页就地操作反馈条（错误可选择文本便于复制排查）。
struct AssistantNoteBanner: View {
    let text: String
    let isFailure: Bool

    var body: some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundStyle(isFailure ? FluidTheme.Ink.error : FluidTheme.Ink.secondary)
            .textSelection(.enabled)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                    .fill(isFailure ? FluidTheme.Surface.terracottaTint : FluidTheme.Surface.switchWell)
            )
    }
}

/// 自然有机风胶囊切换条：对齐菜单栏 Popover 标签与工作台筛选芯片视觉语言。
struct SettingsCapsuleTabs<Option: Identifiable & Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var systemImage: ((Option) -> String?)? = nil
    var trackFill: Color = FluidTheme.Surface.switchWell

    var body: some View {
        HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
            ForEach(options) { option in
                SettingsCapsuleTabButton(
                    title: title(option),
                    systemImage: systemImage?(option),
                    selected: selection == option
                ) {
                    selection = option
                }
            }
        }
        .padding(3)
        .background(Capsule().fill(trackFill))
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct SettingsCapsuleTabButton: View {
    let title: String
    let systemImage: String?
    let selected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                if let systemImage, !systemImage.isEmpty {
                    Image(systemName: systemImage)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                }
                ZStack {
                    // 以 semibold 隐藏占位固定宽度，防止选中态切字重时引起水平抖动。
                    Text(title)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .semibold))
                        .lineLimit(1)
                        .hidden()
                    Text(title)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(selected || isHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING + 2)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background {
                if selected {
                    Capsule().fill(FluidTheme.Surface.sageTint)
                } else if isHovering {
                    Capsule().fill(FluidTheme.Surface.action)
                }
            }
            .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
