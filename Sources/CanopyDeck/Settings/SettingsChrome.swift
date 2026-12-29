import SwiftUI
import CanopyDeckKit

/// 设置窗口的页面底：自然有机风暖米纸面与克制顶距。
struct SettingsPage<Content: View>: View {
    let title: String?
    let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP + 2) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.PAGE_TITLE_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .padding(.bottom, 2)
                }
                content
            }
            .frame(maxWidth: FluidTheme.Dimension.SETTINGS_CONTENT_MAX_WIDTH, alignment: .leading)
            .padding(.horizontal, FluidTheme.Panel.PAGE_PADDING_HORIZONTAL)
            .padding(.top, FluidTheme.Panel.PAGE_PADDING_TOP)
            .padding(.bottom, FluidTheme.Panel.PAGE_PADDING_BOTTOM)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
    }
}

/// 自然有机风 Paper Card：亚麻底、16pt 圆角、无描边、极柔棕影。
struct SettingsCard<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING + 2) {
            Text(title)
                .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.GROUP_TITLE_FONT_SIZE + 2, weight: .medium))
                .foregroundStyle(FluidTheme.Ink.primary)
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(FluidTheme.Panel.CARD_PADDING + 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .organicPaperCard(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS)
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

/// 自然有机风 Handmade Button：全圆角胶囊，主按钮深棕底暖米字，破坏性按钮深陶底暖米字，按下切换高对比鼠尾草/深陶。
struct SettingsActionButton: View {
    let title: String
    let isProminent: Bool
    let isEnabled: Bool
    let isDestructive: Bool
    let systemImage: String?
    let spins: Bool
    let action: () -> Void
    @State private var isHovering = false

    init(
        _ title: String,
        isProminent: Bool = false,
        isEnabled: Bool = true,
        isDestructive: Bool = false,
        systemImage: String? = nil,
        spins: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isProminent = isProminent
        self.isEnabled = isEnabled
        self.isDestructive = isDestructive
        self.systemImage = systemImage
        self.spins = spins
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING + 2) {
                if let systemImage {
                    ActiveSymbol(systemName: systemImage, active: spins)
                }
                Text(title)
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(OrganicPillButtonStyle(
            isProminent: isProminent,
            isDestructive: isDestructive,
            isEnabled: isEnabled,
            isHovering: isHovering && isEnabled
        ))
        .disabled(!isEnabled)
        .onHover { isHovering = $0 }
    }
}

private struct OrganicPillButtonStyle: ButtonStyle {
    let isProminent: Bool
    let isDestructive: Bool
    let isEnabled: Bool
    let isHovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = {
            if !isEnabled { return FluidTheme.Surface.switchWell }
            if isDestructive {
                if configuration.isPressed { return FluidTheme.ColorPalette.DESTRUCTIVE_PRESSED }
                return isHovering ? FluidTheme.ColorPalette.DESTRUCTIVE.opacity(0.90) : FluidTheme.ColorPalette.DESTRUCTIVE
            }
            if configuration.isPressed {
                return isProminent ? FluidTheme.ColorPalette.RUNNING_STRONG : FluidTheme.Surface.selected
            }
            if isProminent {
                return isHovering ? FluidTheme.ColorPalette.BARK.opacity(0.90) : FluidTheme.ColorPalette.BARK
            }
            return isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action
        }()
        let ink: Color = {
            if !isEnabled { return FluidTheme.Ink.disabled }
            if isProminent || isDestructive { return FluidTheme.ColorPalette.ON_BARK }
            return FluidTheme.Ink.primary
        }()

        return configuration.label
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING + 2)
            .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING + 1)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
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
                    .background(FluidTheme.Canvas.page)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS - 2, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS - 2, style: .continuous)
                            .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                    )
            }
        }
    }
}
