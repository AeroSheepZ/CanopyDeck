import CanopyDeckKit

/// 召唤和要看页面的命令都打开命令面板。直接执行的命令不经过这里。
@MainActor
final class ShellRouter {
    static let shared = ShellRouter()

    private weak var menuBar: MenuBarShell?

    private init() {}

    func attach(menuBar: MenuBarShell) {
        self.menuBar = menuBar
        Kernel.shared.onCommandShortcut = { [weak self] ownerID in
            self?.presentTool(ownerID)
        }
        Kernel.shared.onPluginOpen = { [weak self] ownerID in
            self?.presentTool(ownerID)
        }
        Kernel.shared.onSummon = { [weak self] in
            self?.presentSearch()
        }
        Kernel.shared.onOpenSettings = { [weak self] in
            self?.menuBar?.presentSettings()
        }
    }

    /// 点状态项。打开搜索根，不展开刘海。
    func userRequestedPalette() {
        presentSearch()
    }

    private func presentTool(_ ownerID: String) {
        guard Kernel.shared.isEnabled(ShellID.palette) else { return }
        Kernel.shared.focus(ownerID: ownerID)
        CommandPaletteShell.shared.presentTool(ownerID: ownerID)
    }

    /// 召唤快捷键。停在搜索根，不选中工具。
    private func presentSearch() {
        guard Kernel.shared.isEnabled(ShellID.palette) else { return }
        CommandPaletteShell.shared.presentSearch()
    }
}
