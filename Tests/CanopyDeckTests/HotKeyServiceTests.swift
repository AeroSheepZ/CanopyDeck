import AppKit
import Testing
@testable import CanopyDeckKit

@Suite("热键服务")
struct HotKeyServiceTests {
    private let pluginID = "com.canopydeck.test.hotkey"
    private let commandID = "com.canopydeck.test.hotkey.run"

    @Test("绑定表按命令和打开快捷键排列，并跳过外壳与停用工具")
    @MainActor
    func testBindingTable() {
        let kernel = Kernel()
        let tool = HotKeyFixturePlugin(id: pluginID, displayName: "测试工具")
        let disabled = HotKeyFixturePlugin(id: "com.canopydeck.test.disabled", displayName: "停用")
        let shell = HotKeyFixturePlugin(id: ShellID.menuBar, displayName: "菜单栏", isViewport: true)
        kernel.install(tool)
        kernel.install(disabled)
        kernel.install(shell)
        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID, shortcut: "shift+cmd+k", showsPage: false),
            command(id: commandID + ".page", shortcut: "ctrl+opt+p", showsPage: true)
        ])
        var settings = UserSettings()
        settings.pluginOpenShortcuts = [
            pluginID: "opt+cmd+o",
            ShellID.menuBar: "cmd+shift+n",
            disabled.id: "cmd+shift+d"
        ]
        settings.disabledPluginIDs = [disabled.id]
        settings.commandShortcutOverrides = [
            UserSettings.commandShortcutKey(pluginID: pluginID, commandID: commandID + ".page"): ""
        ]

        let bindings = kernel.makeHotKeyBindings(settings: settings)

        #expect(bindings.map(\.action) == [.perform, .openPlugin])
        #expect(bindings.map(\.shortcut) == ["cmd+shift+k", "cmd+opt+o"])
        #expect(bindings[0].commandID == commandID)
        #expect(bindings[1].commandID == HotKeyBinding.openCommandID)
    }

    @Test("停用工具的命令快捷键不进绑定表")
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
        kernel.onCommandShortcut = { openedPage = $0 }
        kernel.onPluginOpen = { openedPlugin = $0 }
        kernel.install(HotKeyFixturePlugin(id: pluginID, displayName: "测试工具"))
        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID, shortcut: "cmd+shift+k", showsPage: false, mark: { performed = true })
        ])
        kernel.install(service)

        var settings = UserSettings()
        settings.pluginOpenShortcuts = [pluginID: "cmd+opt+o"]
        kernel.publishHotKeyBindings(using: settings)

        #expect(manager.registeredShortcuts == ["cmd+opt+o", "cmd+shift+k"])

        #expect(manager.handleKeyEvent(keyEvent(characters: "k", flags: [.command, .shift], keyCode: 40)))
        await waitUntil { performed }
        #expect(performed)
        #expect(openedPage == nil)

        #expect(manager.handleKeyEvent(keyEvent(characters: "o", flags: [.command, .option], keyCode: 31)))
        await waitUntil { openedPlugin == pluginID }
        #expect(openedPlugin == pluginID)

        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID + ".page", shortcut: "cmd+shift+p", showsPage: true, mark: { performedPage = true })
        ])
        settings.pluginOpenShortcuts = [:]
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
        settings.pluginOpenShortcuts = [pluginID: "cmd+shift+k"]
        kernel.install(HotKeyFixturePlugin(id: pluginID, displayName: "测试工具"))
        kernel.replaceCommands(owner: pluginID, with: [
            command(id: commandID, shortcut: "cmd+shift+k", showsPage: false)
        ])
        kernel.publishHotKeyBindings(using: settings)

        #expect(manager.registeredShortcuts == ["cmd+shift+k"])
        #expect(manager.owner(of: GlobalHotKey(shortcut: "cmd+shift+k")!)?.pluginID == pluginID)
        #expect(!kernel.logs.isEmpty)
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
            return CommandRunResult(message: "ok", isFailure: false)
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
