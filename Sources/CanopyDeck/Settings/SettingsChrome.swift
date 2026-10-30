import SwiftUI
import CanopyDeckKit

/// 设置窗口的页面底。度量与甲板卡片同源，取自 `FluidTheme.Panel`。
struct SettingsPage<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
                content
            }
            .padding(FluidTheme.Panel.CARD_PADDING)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
    }
}

/// 一组设置。标题在上，行间发丝线，外层 inset 圆角卡底。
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
        .padding(FluidTheme.Panel.CARD_PADDING)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        }
    }
}

/// 左侧标题和说明，右侧放控件。禁用时整行变淡，控件自身仍要 `.disabled`。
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
            Rectangle()
                .fill(FluidTheme.Surface.hairline)
                .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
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

struct SettingsActionButton: View {
    let title: String
    let isProminent: Bool
    let systemImage: String?
    let spins: Bool
    let action: () -> Void

    init(
        _ title: String,
        isProminent: Bool = false,
        systemImage: String? = nil,
        spins: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isProminent = isProminent
        self.systemImage = systemImage
        self.spins = spins
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
                if let systemImage {
                    ActiveSymbol(systemName: systemImage, active: spins)
                }
                Text(title)
            }
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
            .foregroundStyle(isProminent ? FluidTheme.ColorPalette.ON_ACCENT : FluidTheme.Ink.secondary)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
            .background(isProminent ? FluidTheme.ColorPalette.ACCENT : Color.clear)
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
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
