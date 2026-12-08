import AppKit
import Testing
@testable import CanopyDeckKit

@Suite("热键服务")
struct HotKeyServiceTests {
    private let pluginID = "com.canopydeck.test.hotkey"
    private let commandID = "com.canopydeck.test.hotkey.run"

    @Test("绑定表按命令、打开快捷键和召唤排列，并跳过外壳与停用插件")
    @MainActor
    func testBindingTable() {
        let kernel = Kernel()
        let tool = HotKeyFixturePlugin(id: pluginID, displayName: "测试工具")
        let disabled = HotKeyFixturePlugin(id: "com.canopydeck.test.disabled", displayName: "停用")
        let shell = HotKeyFixturePlugin(id: ShellID.notch, displayName: "刘海", isViewport: true)
        kernel.install(tool)
        kernel.install(disabled)
        kernel.install(shell)
        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID, shortcut: "shift+cmd+k", showsPage: false),
            command(id: commandID + ".page", shortcut: "ctrl+opt+p", showsPage: true)
        ])
        var settings = UserSettings()
        settings.launcherShortcut = "ctrl+opt+space"
        settings.pluginOpenShortcuts = [
            pluginID: "opt+cmd+o",
            ShellID.notch: "cmd+shift+n",
            disabled.id: "cmd+shift+d"
        ]
        settings.disabledPluginIDs = [disabled.id]
        settings.commandShortcutOverrides = [
            UserSettings.commandShortcutKey(pluginID: pluginID, commandID: commandID + ".page"): ""
        ]

        let bindings = kernel.makeHotKeyBindings(settings: settings)

        #expect(bindings.map(\.action) == [.perform, .openPlugin, .summon])
        #expect(bindings.map(\.shortcut) == ["cmd+shift+k", "cmd+opt+o", "ctrl+opt+space"])
        #expect(bindings[0].commandID == commandID)
        #expect(bindings[1].commandID == HotKeyBinding.openCommandID)
        #expect(bindings[2].ownerID == HotKeyBinding.summonOwnerID)
    }

    @Test("停用插件的命令快捷键不进绑定表")
    @MainActor
    func testDisabledPluginDropsCommandBindings() {
        let kernel = Kernel()
        kernel.install(HotKeyFixturePlugin(id: pluginID, displayName: "测试工具"))
        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID, shortcut: "shift+cmd+k", showsPage: false)
        ])
        var settings = UserSettings()
        settings.disabledPluginIDs = [pluginID]

        let bindings = kernel.makeHotKeyBindings(settings: settings)
        #expect(bindings.filter { $0.ownerID == pluginID }.isEmpty)
    }

    @Test("服务按绑定表注册，触发后按动作分发，换表后旧快捷键消失")
    @MainActor
    func testRegisterDispatchAndReplace() async {
        let kernel = Kernel()
        let manager = GlobalHotKeyManager()
        let service = HotKeyServicePlugin(manager: manager)
        var performed = false
        var performedPage = false
        var openedPage: String?
        var openedPlugin: String?
        var summoned = false
        kernel.onCommandShortcut = { openedPage = $0 }
        kernel.onPluginOpen = { openedPlugin = $0 }
        kernel.onSummon = { summoned = true }
        kernel.install(HotKeyFixturePlugin(id: pluginID, displayName: "测试工具"))
        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID, shortcut: "cmd+shift+k", showsPage: false, mark: { performed = true })
        ])
        kernel.install(service)

        var settings = UserSettings()
        settings.launcherShortcut = "ctrl+opt+s"
        settings.pluginOpenShortcuts = [pluginID: "cmd+opt+o"]
        kernel.publishHotKeyBindings(using: settings)

        #expect(manager.registeredShortcuts == ["cmd+opt+o", "cmd+shift+k", "ctrl+opt+s"])

        #expect(manager.handleKeyEvent(keyEvent(characters: "k", flags: [.command, .shift], keyCode: 40)))
        await waitUntil { performed }
        #expect(performed)
        #expect(openedPage == nil)

        #expect(manager.handleKeyEvent(keyEvent(characters: "o", flags: [.command, .option], keyCode: 31)))
        await waitUntil { openedPlugin == pluginID }
        #expect(openedPlugin == pluginID)

        #expect(manager.handleKeyEvent(keyEvent(characters: "s", flags: [.control, .option], keyCode: 1)))
        await waitUntil { summoned }
        #expect(summoned)

        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID + ".page", shortcut: "cmd+shift+p", showsPage: true, mark: { performedPage = true })
        ])
        settings.pluginOpenShortcuts = [:]
        settings.launcherShortcut = ""
        kernel.publishHotKeyBindings(using: settings)

        #expect(manager.registeredShortcuts == ["cmd+shift+p"])
        #expect(manager.handleKeyEvent(keyEvent(characters: "p", flags: [.command, .shift], keyCode: 35)))
        await waitUntil { openedPage == pluginID }
        #expect(openedPage == pluginID)
        #expect(performedPage == false)
        #expect(manager.handleKeyEvent(keyEvent(characters: "k", flags: [.command, .shift], keyCode: 40)) == false)

        service.deactivate()
        #expect(manager.registeredShortcuts.isEmpty)
        #expect(kernel.hooks.hotKey == nil)
    }

    @Test("同一组合后来的登记失败并留下日志，先登记的仍然有效")
    @MainActor
    func testConflictKeepsTheFirstBinding() async {
        let kernel = Kernel()
        let manager = GlobalHotKeyManager()
        let service = HotKeyServicePlugin(manager: manager)
        kernel.install(service)
        var settings = UserSettings()
        settings.launcherShortcut = "cmd+shift+k"
        kernel.install(HotKeyFixturePlugin(id: pluginID, displayName: "测试工具"))
        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID, shortcut: "cmd+shift+k", showsPage: false)
        ])
        kernel.publishHotKeyBindings(using: settings)

        #expect(manager.registeredShortcuts == ["cmd+shift+k"])
        #expect(manager.owner(of: GlobalHotKey(shortcut: "cmd+shift+k")!)?.pluginID == pluginID)
        #expect(kernel.logs.contains { $0.contains("召唤快捷键未注册 cmd+shift+k") })
    }

    @Test("外壳未启动时展开、收起和补监听都不碰视口")
    @MainActor
    func testInactiveNotchShellIgnoresSurfaceRequests() {
        let shell = NotchShell.shared
        shell.expand()
        shell.collapse()
        shell.setHoverExpandSuspended(true)
        shell.resumeMonitoring()
        shell.setHoverExpandSuspended(false)
    }

    private func command(
        id: String,
        shortcut: String,
        showsPage: Bool,
        mark: @escaping @MainActor () -> Void = {}
    ) -> CommandContribution {
        CommandContribution(
            id: id,
            ownerID: pluginID,
            title: "测试",
            systemImage: "circle",
            shortcut: shortcut,
            showsPage: showsPage
        ) { _ in
            mark()
            return "ok"
        }
    }

    private func keyEvent(characters: String, flags: NSEvent.ModifierFlags, keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    @MainActor
    private func waitUntil(predicate: @MainActor () -> Bool) async {
        for _ in 0..<20 {
            if predicate() { return }
            await Task.yield()
        }
    }
}

@MainActor
private final class HotKeyFixturePlugin: CanopyPlugin {
    let id: String
    let displayName: String
    let isViewport: Bool

    init(id: String, displayName: String, isViewport: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.isViewport = isViewport
    }

    func activate(_ kernel: Kernel) {}

    func deactivate() {}
}
