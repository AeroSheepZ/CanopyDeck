import AppKit
import CanopyDeckKit
import Observation
import SwiftUI

/// 统一 L3 主工作台窗口的导航目的地：工作台页与设置分区共用一扇窗口。
enum MainWindowDestination: Hashable {
    case services
    case preferences
    case tools
    case assistant
    case system
}

/// 供 `MenuBarShell` 与 `SettingsWindowView` 共享的窗口导航状态，支持原地切页不重建视图。
@MainActor
@Observable
final class MainWindowModel {
    var destination: MainWindowDestination

    init(destination: MainWindowDestination = .preferences) {
        self.destination = destination
    }
}

/// 菜单栏外壳的统一 L3 主工作台窗口（左侧半透导航轨 + 右侧实心清晰工作区）。
@MainActor
struct SettingsWindowView: View {
    var model: MainWindowModel
    var languageDraft: SettingsLanguageDraft
    var onboarding = PermissionOnboardingSession.shared
    @State private var titlebarInset: CGFloat = 0

    var body: some View {
        Group {
            if onboarding.shows {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: titlebarInset)
                        .frame(maxWidth: .infinity)
                    PermissionOnboardingView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .background(FluidTheme.Canvas.page)
            } else {
                workspaceSplit
            }
        }
        // 左侧导航轨透出底层 NSVisualEffectView(.sidebar)，右侧主区使用实心 Canvas.page 形成清晰层次。
        .background(Color.clear)
        .background(WindowTitlebarProbe(inset: $titlebarInset))
        .frame(
            minWidth: FluidTheme.Dimension.MAIN_WINDOW_MIN_WIDTH,
            minHeight: FluidTheme.Dimension.MAIN_WINDOW_MIN_HEIGHT
        )
    }

    private var workspaceSplit: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(FluidTheme.Surface.hairline)
                .frame(width: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
                .frame(maxHeight: .infinity)
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(FluidTheme.Canvas.page)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 为左上角系统交通灯预留安全带，且整段顶部保持透明可拖动。
            Color.clear
                .frame(height: max(titlebarInset, FluidTheme.Panel.CARD_PADDING))
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    navSectionLabel(String(localized: "工作台", bundle: .module))
                    MainSidebarButton(
                        title: String(localized: "开发服务", bundle: .module),
                        systemImage: "play.rectangle.on.rectangle",
                        selected: model.destination == .services
                    ) {
                        model.destination = .services
                    }
                }

                Rectangle()
                    .fill(FluidTheme.Surface.hairline)
                    .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)

                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    navSectionLabel(String(localized: "设置", bundle: .module))
                    MainSidebarButton(
                        title: String(localized: "通用", bundle: .module),
                        systemImage: "slider.horizontal.3",
                        selected: model.destination == .preferences
                    ) {
                        model.destination = .preferences
                    }
                    MainSidebarButton(
                        title: String(localized: "工具", bundle: .module),
                        systemImage: "square.grid.2x2",
                        selected: model.destination == .tools
                    ) {
                        model.destination = .tools
                    }
                    MainSidebarButton(
                        title: String(localized: "助手", bundle: .module),
                        systemImage: "bubble.left.and.bubble.right",
                        selected: model.destination == .assistant
                    ) {
                        model.destination = .assistant
                    }
                    MainSidebarButton(
                        title: String(localized: "系统", bundle: .module),
                        systemImage: "gearshape",
                        selected: model.destination == .system
                    ) {
                        model.destination = .system
                    }
                }
            }
            .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
            .padding(.top, FluidTheme.Panel.SECTION_SPACING)

            Spacer(minLength: 0)
        }
        .frame(width: FluidTheme.Dimension.MAIN_NAV_SIDEBAR_WIDTH)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.clear)
    }

    private func navSectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
            .foregroundStyle(FluidTheme.Ink.caption)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.bottom, 1)
    }

    private var detailPane: some View {
        VStack(spacing: 0) {
            if model.destination == .services {
                // 顶部留出与标题栏对齐的可拖动带，下方直接衔接开发服务工作台。
                Color.clear
                    .frame(height: max(titlebarInset * 0.5, FluidTheme.Panel.SECTION_SPACING))
                    .frame(maxWidth: .infinity)
                ProjectsWindowView(embedded: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Color.clear
                    .frame(height: max(titlebarInset * 0.5, FluidTheme.Panel.SECTION_SPACING))
                    .frame(maxWidth: .infinity)
                settingsDetail
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private var settingsDetail: some View {
        switch model.destination {
        case .preferences:
            SettingsPreferencesForm(languageDraft: languageDraft)
        case .tools:
            SettingsToolsForm()
        case .assistant:
            SettingsAssistantForm()
        case .system:
            SettingsSystemForm(languageDraft: languageDraft)
        case .services:
            EmptyView()
        }
    }
}

/// 统一 `6pt` 圆角导航按钮，对齐菜单栏 Popover 顶部标签的悬停与选中态反馈。
private struct MainSidebarButton: View {
    let title: String
    let systemImage: String
    let selected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Image(systemName: systemImage)
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: selected ? .semibold : .medium))
                    .frame(width: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE)
                Text(title)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? FluidTheme.Ink.primary : (isHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary))
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.SECTION_SPACING)
            .background {
                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                    .fill(selected ? FluidTheme.Surface.selected : (isHovering ? FluidTheme.Surface.card : Color.clear))
            }
            .contentShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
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
