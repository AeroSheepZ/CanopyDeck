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

/// 助手页统一 `6pt` 圆角微底色操作按钮，与菜单栏 Popover 视觉一致。
struct AssistantPillButton: View {
    let title: String
    let isProminent: Bool
    let isEnabled: Bool
    let action: () -> Void
    @State private var isHovering = false

    init(
        _ title: String,
        isProminent: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isProminent = isProminent
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                .foregroundStyle(
                    !isEnabled
                        ? FluidTheme.Ink.disabled
                        : (isProminent ? FluidTheme.ColorPalette.ON_ACCENT : FluidTheme.Ink.primary)
                )
                .lineLimit(1)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING + 1)
                .background(
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                        .fill(
                            isProminent && isEnabled
                                ? FluidTheme.ColorPalette.ACCENT
                                : (isHovering && isEnabled ? FluidTheme.Surface.selected : FluidTheme.Surface.action)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(PressButtonStyle())
        .disabled(!isEnabled)
        .onHover { isHovering = $0 }
    }
}

/// 助手页就地操作反馈条（错误可选择文本便于复制排查）。
struct AssistantNoteBanner: View {
    let text: String
    let isFailure: Bool

    var body: some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundStyle(isFailure ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.secondary)
            .textSelection(.enabled)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                    .fill(FluidTheme.Surface.switchWell)
            )
    }
}
