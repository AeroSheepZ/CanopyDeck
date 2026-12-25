import SwiftUI
import CanopyDeckKit

/// 设置窗口的页面底。度量取自 `FluidTheme.Panel`，限定可读宽度避免宽窗拉伸。
struct SettingsPage<Content: View>: View {
    let title: String?
    let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: FluidTheme.Panel.PAGE_TITLE_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .padding(.bottom, 2)
                }
                content
            }
            .frame(maxWidth: FluidTheme.Dimension.SETTINGS_CONTENT_MAX_WIDTH, alignment: .leading)
            .padding(.horizontal, FluidTheme.Panel.PAGE_PADDING_HORIZONTAL)
            .padding(.vertical, FluidTheme.Panel.PAGE_PADDING_VERTICAL)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)
        .background(FluidTheme.Canvas.page)
    }
}

/// 一组设置。标题在上，行间发丝线，外层 inset 圆角卡底与极细描边。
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
                .foregroundStyle(FluidTheme.Ink.secondary)
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(FluidTheme.Panel.CARD_PADDING + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        }
        .overlay {
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
                .strokeBorder(FluidTheme.Surface.hairline, lineWidth: 0.5)
        }
    }
}

/// 左侧标题和说明，右侧放控件。末行可传 `showsDivider: false` 去掉多余发丝线。
struct SettingsRow<Control: View>: View {
    let label: String
    let hint: String?
    let isEnabled: Bool
    let showsDivider: Bool
    let control: Control

    init(
        _ label: String,
        hint: String? = nil,
        isEnabled: Bool = true,
        showsDivider: Bool = true,
        @ViewBuilder control: () -> Control
    ) {
        self.label = label
        self.hint = hint
        self.isEnabled = isEnabled
        self.showsDivider = showsDivider
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    Text(label)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.primary)
                    if let hint {
                        Text(hint)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                    }
                }
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                control
            }
            if showsDivider {
                Rectangle()
                    .fill(FluidTheme.Surface.hairline)
                    .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
            }
        }
        .opacity(isEnabled ? 1 : FluidTheme.Panel.TEXT_DISABLED_OPACITY)
    }
}

struct SettingsFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.caption)
    }
}

/// 与菜单栏 Popover 对齐的 `6pt` 圆角矩形微底色操作按钮，统一悬停与禁用态。
struct SettingsActionButton: View {
    let title: String
    let isProminent: Bool
    let isEnabled: Bool
    let systemImage: String?
    let spins: Bool
    let action: () -> Void
    @State private var isHovering = false

    init(
        _ title: String,
        isProminent: Bool = false,
        isEnabled: Bool = true,
        systemImage: String? = nil,
        spins: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isProminent = isProminent
        self.isEnabled = isEnabled
        self.systemImage = systemImage
        self.spins = spins
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING + 1) {
                if let systemImage {
                    ActiveSymbol(systemName: systemImage, active: spins)
                }
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
            .foregroundStyle(
                !isEnabled
                    ? FluidTheme.Ink.disabled
                    : (isProminent ? FluidTheme.ColorPalette.ON_ACCENT : FluidTheme.Ink.primary)
            )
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

/// 一组快捷键键帽。符号来自 `GlobalHotKey.keycapSymbols`。
struct SettingsKeycaps: View {
    let symbols: [String]

    var body: some View {
        HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
            ForEach(symbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.KEYCAP_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(FluidTheme.Surface.selected)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
            }
        }
    }
}
