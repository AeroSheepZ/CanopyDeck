import AppKit

/// 状态项右键菜单的操作。标题只在这里。
public enum ShellChromeAction: String, Hashable {
    case checkForUpdates
    case openSettings
    case quit

    @MainActor
    public var title: String {
        switch self {
        case .checkForUpdates:
            return String(localized: "检查更新…", bundle: .module)
        case .openSettings:
            return String(localized: "设置…", bundle: .module)
        case .quit:
            return String(localized: "退出 CanopyDeck", bundle: .module)
        }
    }
}

@MainActor
public enum ShellChromeCatalog {
    public static func actions() -> [ShellChromeAction] {
        var actions: [ShellChromeAction] = [.openSettings]
        if ShellUpdateCenter.shared.isAvailable {
            actions.append(.checkForUpdates)
        }
        actions.append(.quit)
        return actions
    }

    public static func perform(_ action: ShellChromeAction) {
        switch action {
        case .checkForUpdates:
            ShellUpdateCenter.shared.check()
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
