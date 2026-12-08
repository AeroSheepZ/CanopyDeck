import AppKit

/// 状态项右键菜单的操作。标题只在这里。关掉刘海不在这一列，去设置窗口的视图页。
public enum ShellChromeAction: String, Hashable {
    case resumeMenuBar
    case update
    case openSettings
    case quit

    @MainActor
    public var title: String {
        switch self {
        case .resumeMenuBar:
            return String(localized: "启用指标", bundle: .module)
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
    /// 菜单栏外壳关掉时，菜单最前面多一项重新启用。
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
