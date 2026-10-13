import CanopyDeckKit

/// 召唤、打开插件、要看页面的命令，都落到当前这一面。直接执行的命令不经过这里。
@MainActor
final class ShellRouter {
    static let shared = ShellRouter()

    private weak var menuBar: MenuBarShell?

    private init() {}

    func attach(menuBar: MenuBarShell) {
        self.menuBar = menuBar
        NotchShell.shared.onExpanded = { [weak self] in
            self?.menuBar?.closeDeck()
        }
        Kernel.shared.onCommandShortcut = { [weak self] ownerID in
            self?.present(ownerID: ownerID)
        }
        Kernel.shared.onPluginOpen = { [weak self] ownerID in
            self?.present(ownerID: ownerID)
        }
        Kernel.shared.onSummon = { [weak self] in
            self?.presentSummon()
        }
        Kernel.shared.onOpenSettings = { [weak self] in
            self?.menuBar?.presentSettings()
        }
    }

    /// 点状态项：明确要甲板。岛若正展开，先收起。
    func userRequestedDeck() {
        guard Kernel.shared.isEnabled(ShellID.menuBar) else { return }
        NotchShell.shared.collapse()
        menuBar?.presentDeck()
    }

    /// 快捷键把某个插件送到当前该打开的那一面。
    func present(ownerID: String) {
        Kernel.shared.focus(ownerID: ownerID)
        showPreferredSurface()
    }

    /// 召唤快捷键。不改当前插件，只打开那一面。
    func presentSummon() {
        showPreferredSurface()
    }

    private var notchAvailable: Bool {
        Kernel.shared.isEnabled(ShellID.notch) && NotchShell.shared.hasNotchScreen
    }

    private func showPreferredSurface() {
        if notchAvailable {
            menuBar?.closeDeck()
            NotchShell.shared.expand()
        } else if Kernel.shared.isEnabled(ShellID.menuBar) {
            NotchShell.shared.collapse()
            menuBar?.presentDeck()
        }
    }
}
