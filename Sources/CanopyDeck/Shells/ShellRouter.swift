import AppKit
import CanopyDeckKit

/// 召唤、打开插件、要看页面的命令，都落到当前这一面。直接执行的命令不经过这里。
@MainActor
final class ShellRouter {
    static let shared = ShellRouter()

    private static let SUMMON_OWNER_ID = "com.canopydeck.summon"
    private weak var menuBar: MenuBarShell?

    private init() {}

    func attach(menuBar: MenuBarShell) {
        self.menuBar = menuBar
        IslandWindowCoordinator.shared.onIslandExpanded = { [weak self] in
            self?.menuBar?.closeDeck()
        }
        Kernel.shared.onCommandShortcut = { [weak self] ownerID in
            self?.present(ownerID: ownerID)
        }
        Kernel.shared.onPluginOpen = { [weak self] ownerID in
            self?.present(ownerID: ownerID)
        }
        Kernel.shared.onSettingsSaved = { [weak self] in
            Kernel.shared.rebindAllHotKeys()
            self?.registerSummonShortcut()
        }
        Kernel.shared.onOpenSettings = { [weak self] in
            self?.menuBar?.presentSettings()
        }
        registerSummonShortcut()
    }

    /// 点状态项：明确要甲板。岛若正展开，先收起。
    func userRequestedDeck() {
        guard Kernel.shared.isEnabled(ShellID.menuBar) else { return }
        IslandWindowCoordinator.shared.collapseExpandedIslands()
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

    func registerSummonShortcut() {
        GlobalHotKeyManager.shared.unregisterCommands(forPluginID: Self.SUMMON_OWNER_ID)
        let shortcut = SettingsStore.shared.settings.launcherShortcut
        do {
            try GlobalHotKeyManager.shared.register(
                shortcut: shortcut,
                pluginID: Self.SUMMON_OWNER_ID,
                commandID: "show"
            ) { [weak self] in
                Task { @MainActor in
                    self?.presentSummon()
                }
            }
        } catch {
            Kernel.shared.log("召唤快捷键未注册 \(shortcut)")
        }
    }

    private var notchAvailable: Bool {
        Kernel.shared.isEnabled(ShellID.notch) && IslandWindowCoordinator.shared.hasNotchScreen
    }

    private func showPreferredSurface() {
        if notchAvailable {
            menuBar?.closeDeck()
            IslandWindowCoordinator.shared.expandLiveSurface()
        } else if Kernel.shared.isEnabled(ShellID.menuBar) {
            IslandWindowCoordinator.shared.collapseExpandedIslands()
            menuBar?.presentDeck()
        }
    }
}
