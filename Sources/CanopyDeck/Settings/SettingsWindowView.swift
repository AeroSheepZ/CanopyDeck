import AppKit
import SwiftUI
import CanopyDeckKit

/// 独立设置窗口的尺寸。
enum SettingsWindowMetrics {
    static let WIDTH: CGFloat = 760
    static let HEIGHT: CGFloat = 520
    static let MIN_WIDTH: CGFloat = 640
    static let MIN_HEIGHT: CGFloat = 420
    static let SIDEBAR_IDEAL: CGFloat = 180
}

/// 设置窗口侧栏项：通用、工具、助手、系统。
private enum SettingsWindowPane: Hashable {
    case preferences
    case tools
    case assistant
    case system
}

/// 菜单栏外壳的设置窗口。
@MainActor
struct SettingsWindowView: View {
    var languageDraft: SettingsLanguageDraft
    var onboarding = PermissionOnboardingSession.shared
    @State private var selection: SettingsWindowPane = .preferences
    @State private var titlebarInset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: titlebarInset)
                .frame(maxWidth: .infinity)
            Group {
                if onboarding.shows {
                    PermissionOnboardingView()
                } else {
                    settingsSplit
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // 窗体材质由 AppKit NSVisualEffectView 托底（含标题带）；这里保持透明以免盖住。
        .background(Color.clear)
        .background(WindowTitlebarProbe(inset: $titlebarInset))
        .frame(
            minWidth: SettingsWindowMetrics.MIN_WIDTH,
            minHeight: SettingsWindowMetrics.MIN_HEIGHT
        )
    }

    private var settingsSplit: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(FluidTheme.Surface.hairline)
                .frame(width: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
                .frame(maxHeight: .infinity)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            sidebarButton(.preferences, title: String(localized: "通用", bundle: .module), systemImage: "slider.horizontal.3")
            sidebarButton(.tools, title: String(localized: "工具", bundle: .module), systemImage: "square.grid.2x2")
            sidebarButton(.assistant, title: String(localized: "助手", bundle: .module), systemImage: "bubble.left.and.bubble.right")
            sidebarButton(.system, title: String(localized: "系统", bundle: .module), systemImage: "gearshape")
            Spacer(minLength: 0)
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .frame(width: SettingsWindowMetrics.SIDEBAR_IDEAL)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(FluidTheme.Surface.card)
    }

    private func sidebarButton(_ pane: SettingsWindowPane, title: String, systemImage: String) -> some View {
        let selected = selection == pane
        return Button {
            selection = pane
        } label: {
            sidebarButtonLabel(title, systemImage: systemImage, selected: selected)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                .padding(.vertical, FluidTheme.Panel.CARD_ROW_SPACING)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                            .fill(FluidTheme.Surface.selected)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
        }
        .buttonStyle(PressButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sidebarButtonLabel(_ title: String, systemImage: String, selected: Bool = false) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .preferences:
            SettingsPreferencesForm(languageDraft: languageDraft)
        case .tools:
            SettingsToolsForm()
        case .assistant:
            SettingsAssistantForm()
        case .system:
            SettingsSystemForm(languageDraft: languageDraft)
        }
    }
}

/// 标题藏起来之后，交通灯那一条仍占的高度。内容从它下面开始。
private struct WindowTitlebarProbe: NSViewRepresentable {
    @Binding var inset: CGFloat

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.onInset = { value in
            guard inset != value else { return }
            inset = value
        }
        return view
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.onInset = { value in
            guard inset != value else { return }
            inset = value
        }
    }

    final class Probe: NSView {
        var onInset: ((CGFloat) -> Void)?
        private var last: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            publish()
        }

        override func layout() {
            super.layout()
            publish()
        }

        private func publish() {
            guard let window else { return }
            let band = window.frame.height - window.contentLayoutRect.height
            guard last != band else { return }
            last = band
            let report = onInset
            DispatchQueue.main.async {
                report?(band)
            }
        }
    }
}
