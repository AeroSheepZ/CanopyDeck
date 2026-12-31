import AppKit
import CanopyDeckKit
import Observation
import SwiftUI

/// 统一 L3 主工作台窗口的导航目的地：工作台页与设置分区共用一扇窗口。
enum MainWindowDestination: Hashable {
    case services
    case preferences
    case tools
    case shortcuts
    case assistant
    case system
}

/// 供 `MenuBarShell` 与 `SettingsWindowView` 共享的窗口导航状态，支持原地切页不重建视图。
@MainActor
@Observable
final class MainWindowModel {
    var destination: MainWindowDestination
    var isFullScreen: Bool = false

    init(destination: MainWindowDestination = .preferences) {
        self.destination = destination
    }
}

/// 菜单栏外壳的统一 L3 主工作台窗口（左侧亚麻导航轨 + 右侧暖米纸面工作区）。
@MainActor
struct SettingsWindowView: View {
    var model: MainWindowModel
    var languageDraft: SettingsLanguageDraft
    var onboarding = PermissionOnboardingSession.shared

    private var fullScreenTopExtra: CGFloat {
        model.isFullScreen ? FluidTheme.Panel.CARD_PADDING : 0
    }

    var body: some View {
        Group {
            if onboarding.shows {
                PermissionOnboardingView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background {
                        ZStack {
                            FluidTheme.Canvas.page
                            PaperGrainOverlay()
                        }
                        .ignoresSafeArea(edges: .top)
                    }
            } else {
                workspaceSplit
            }
        }
        .background {
            FluidTheme.Canvas.page.ignoresSafeArea(edges: .top)
        }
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
                .ignoresSafeArea(edges: .top)
            detailPane
                .padding(.top, fullScreenTopExtra)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background {
                    ZStack {
                        FluidTheme.Canvas.page
                        PaperGrainOverlay()
                    }
                    .ignoresSafeArea(edges: .top)
                }
        }
    }

    private var sidebar: some View {
        // 依赖窗口原生顶部安全区（macOS 14/15 为 28pt，新系统为 32pt）避开交通灯；全屏隐藏标题栏时补回 12pt。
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
                    title: String(localized: "快捷键", bundle: .module),
                    systemImage: "command",
                    selected: model.destination == .shortcuts
                ) {
                    model.destination = .shortcuts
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

            Spacer(minLength: 0)
        }
        .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
        .padding(.top, FluidTheme.Panel.PAGE_PADDING_TOP + fullScreenTopExtra)
        .frame(width: FluidTheme.Dimension.MAIN_NAV_SIDEBAR_WIDTH)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                FluidTheme.Canvas.subtlePane
                PaperGrainOverlay()
            }
            .ignoresSafeArea(edges: .top)
        }
    }

    private func navSectionLabel(_ title: String) -> some View {
        Text(title)
            .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE + 0.5, weight: .medium))
            .foregroundStyle(FluidTheme.Ink.caption)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.bottom, 1)
    }

    private var detailPane: some View {
        // 与左侧导航轨共享同一原生顶部安全区（macOS 14/15 为 28pt，新系统为 32pt），右侧各页顶距统一为 PAGE_PADDING_TOP（6pt）。
        Group {
            if model.destination == .services {
                ProjectsWindowView(embedded: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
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
        case .shortcuts:
            SettingsShortcutsForm()
        case .assistant:
            SettingsAssistantForm()
        case .system:
            SettingsSystemForm(languageDraft: languageDraft)
        case .services:
            EmptyView()
        }
    }
}

/// 自然有机风胶囊导航按钮，对齐菜单栏 Popover 顶部标签的悬停与选中态反馈。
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
                Capsule()
                    .fill(selected ? FluidTheme.Surface.sageTint : (isHovering ? FluidTheme.Surface.action : Color.clear))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
