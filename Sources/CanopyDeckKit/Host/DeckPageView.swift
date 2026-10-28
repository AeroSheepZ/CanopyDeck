import AppKit
import SwiftUI

/// 甲板底栏和状态项右键菜单共用的操作。标题只在这里。关掉刘海不在这一列，去设置窗口的视图页。
public enum ShellChromeAction: String, Hashable {
    case resumeMenuBar
    case update
    case openSettings
    case quit

    @MainActor
    public var title: String {
        switch self {
        case .resumeMenuBar:
            return String(localized: "启用指标和甲板", bundle: .module)
        case .update:
            return ShellUpdateCenter.shared.buttonTitle
        case .openSettings:
            return String(localized: "设置…", bundle: .module)
        case .quit:
            return String(localized: "退出 CanopyDeck", bundle: .module)
        }
    }
}

@MainActor
public enum ShellChromeCatalog {
    /// 菜单栏外壳关掉时，菜单最前面多一项重新启用。实况页底栏只在外壳开着时出现，不含这一项。
    public static func actions(menuBarEnabled: Bool) -> [ShellChromeAction] {
        var actions: [ShellChromeAction] = []
        if !menuBarEnabled {
            actions.append(.resumeMenuBar)
        }
        if ShellUpdateCenter.shared.showsButton {
            actions.append(.update)
        }
        actions.append(contentsOf: [.openSettings, .quit])
        return actions
    }

    public static func perform(_ action: ShellChromeAction) {
        switch action {
        case .resumeMenuBar:
            Kernel.shared.setEnabled(true, id: ShellID.menuBar)
        case .update:
            ShellUpdateCenter.shared.start()
        case .openSettings:
            if let open = Kernel.shared.onOpenSettings {
                open()
            } else {
                Kernel.shared.log("设置窗口没有接入")
            }
        case .quit:
            NSApp.terminate(nil)
        }
    }
}

/// 展开后的实况页。岛的主槽和菜单栏甲板画这一块。底栏是设置和退出；有更新时多一项目。
public struct DeckPageView: View {
    var kernel: Kernel

    public init(kernel: Kernel = .shared) {
        self.kernel = kernel
    }

    public var body: some View {
        VStack(spacing: 0) {
            DeckContentView(kernel: kernel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle()
                .fill(FluidTheme.Surface.hairline)
                .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var footer: some View {
        let updateCenter = ShellUpdateCenter.shared
        let actions = ShellChromeCatalog.actions(menuBarEnabled: true)
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                ForEach(actions.filter { $0 != .quit }, id: \.self) { action in
                    footerButton(action == .update ? updateCenter.buttonTitle : action.title) {
                        ShellChromeCatalog.perform(action)
                    }
                }
                Spacer(minLength: 0)
                if let quit = actions.first(where: { $0 == .quit }) {
                    footerButton(quit.title) {
                        ShellChromeCatalog.perform(quit)
                    }
                }
            }
        .padding(.horizontal, FluidTheme.Chrome.FACE_CARD_PADDING - FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .frame(height: FluidTheme.Dimension.DECK_FOOTER_HEIGHT)
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(1)
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
    }
}
