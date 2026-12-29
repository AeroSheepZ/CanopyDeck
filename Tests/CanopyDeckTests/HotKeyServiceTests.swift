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

        // 用户显式覆写（openPlugin）优先于插件默认声明（command），避免升级默认值抢占既有配置。
        #expect(bindings.map(\.action) == [.openPlugin, .perform])
        #expect(bindings.map(\.shortcut) == ["cmd+opt+o", "cmd+shift+k"])
        #expect(bindings[0].commandID == HotKeyBinding.openCommandID)
        #expect(bindings[1].commandID == commandID)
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

    @Test("默认打开快捷键生效、可被空字符串关闭、参与冲突检测且内置 5 工具无冲突")
    @MainActor
    func testDefaultOpenShortcutsAndConflicts() {
        let kernel = Kernel()
        let pluginA = HotKeyFixturePlugin(id: "com.test.a", displayName: "A", defaultOpenShortcut: "ctrl+opt+s")
        let pluginB = HotKeyFixturePlugin(id: "com.test.b", displayName: "B", defaultOpenShortcut: "ctrl+opt+o")
        kernel.install(pluginA)
        kernel.install(pluginB)

        let initialSettings = UserSettings()
        kernel.settingsProvider = { initialSettings }
        #expect(kernel.effectiveOpenShortcut(for: "com.test.a") == "ctrl+opt+s")
        #expect(kernel.effectiveOpenShortcut(for: "com.test.b") == "ctrl+opt+o")
        #expect(kernel.shortcutConflict(raw: "ctrl+opt+s", ignoringPluginOpenID: "com.test.b") != nil)
        #expect(kernel.shortcutConflict(raw: "ctrl+opt+s", ignoringPluginOpenID: "com.test.a") == nil)

        // 默认打开快捷键会进入热键绑定表，并跳过已停用工具、服务插件与外壳视窗。
        let servicePlugin = HotKeyFixturePlugin(id: "com.test.svc", displayName: "Svc", isService: true, defaultOpenShortcut: "ctrl+opt+j")
        kernel.install(servicePlugin)
        let defaultBindings = kernel.makeHotKeyBindings(settings: initialSettings)
        #expect(defaultBindings.filter { $0.action == .openPlugin }.map(\.shortcut) == ["ctrl+opt+s", "ctrl+opt+o"])
        #expect(kernel.shortcutConflict(raw: "ctrl+opt+j") == nil)

        // 升级场景：用户显式覆写后安装插件的打开快捷键时，必须优先于先安装插件的新增默认值。
        var upgradeSettings = UserSettings()
        upgradeSettings.pluginOpenShortcuts["com.test.b"] = "ctrl+opt+s"
        let upgradeBindings = kernel.makeHotKeyBindings(settings: upgradeSettings)
        let sBindings = upgradeBindings.filter { $0.shortcut == "ctrl+opt+s" }
        #expect(sBindings.count == 1)
        #expect(sBindings.first?.ownerID == "com.test.b")

        // 停用工具不再占用其默认打开快捷键，且带参命令也不应阻塞快捷键绑定。
        var disabledPluginSettings = UserSettings()
        disabledPluginSettings.disabledPluginIDs = ["com.test.a"]
        let frozenPluginDisabled = disabledPluginSettings
        kernel.settingsProvider = { frozenPluginDisabled }
        kernel.replaceCommands(owner: "com.test.b", with: [
            CommandContribution(
                id: "com.test.b.param",
                ownerID: "com.test.b",
                title: "带参命令",
                systemImage: "play",
                shortcut: "ctrl+opt+z",
                requiresParameters: true
            ) { _ in CommandRunResult(message: "ok", isFailure: false) }
        ])
        #expect(kernel.shortcutConflict(raw: "ctrl+opt+s", ignoringPluginOpenID: "com.test.b") == nil)
        #expect(kernel.shortcutConflict(raw: "ctrl+opt+z", ignoringPluginOpenID: "com.test.b") == nil)
        #expect(kernel.makeHotKeyBindings(settings: frozenPluginDisabled).map(\.ownerID) == ["com.test.b"])

        // 空字符串覆写显式关闭默认快捷键，解除冲突。
        var disabledSettings = UserSettings()
        disabledSettings.pluginOpenShortcuts["com.test.a"] = ""
        let frozenDisabled = disabledSettings
        kernel.settingsProvider = { frozenDisabled }
        #expect(kernel.effectiveOpenShortcut(for: "com.test.a") == nil)
        #expect(kernel.shortcutConflict(raw: "ctrl+opt+s", ignoringPluginOpenID: "com.test.b") == nil)

        // 纯数据构造验证内置 5 个工具全部声明唯一默认打开快捷键（按 rawRepresentation 归一化），不注册全局 Carbon 热键、不启动子进程。
        let toolPlugins = Kernel.makeBuiltInToolPlugins()
        #expect(toolPlugins.count == 5)
        let normalizedShortcuts = toolPlugins.compactMap { $0.defaultOpenShortcut.flatMap { GlobalHotKey(shortcut: $0)?.rawRepresentation } }
        #expect(normalizedShortcuts.count == 5)
        #expect(Set(normalizedShortcuts).count == 5)
        let commandReserved = Set(["ctrl+opt+t", "ctrl+opt+e", "ctrl+opt+c", "ctrl+opt+a"].compactMap { GlobalHotKey(shortcut: $0)?.rawRepresentation })
        #expect(Set(normalizedShortcuts).isDisjoint(with: commandReserved))
    }

    @Test("movePlugin(toIndex:persist:) 正确调整工具顺序、钳制越界下标、去重保留未加载插件 ID 并忽略非工具插件")
    @MainActor
    func testMovePluginToIndexReordersAndClamps() {
        var storedOrder: [String] = ["t1", "unloaded.plugin", "t2", "unloaded.plugin", "t3", "unloaded.tail"]
        var persistCalls = 0
        let kernel = Kernel()
        kernel.settingsProvider = { UserSettings(pluginOrder: storedOrder) }
        kernel.install(HotKeyFixturePlugin(id: "t1", displayName: "T1"))
        kernel.install(HotKeyFixturePlugin(id: "t2", displayName: "T2"))
        kernel.install(HotKeyFixturePlugin(id: "t3", displayName: "T3"))
        kernel.install(HotKeyFixturePlugin(id: "svc.1", displayName: "Svc", isService: true))

        let persist: ([String]) -> Void = { next in
            persistCalls += 1
            storedOrder = next
        }

        // 同下标与非工具插件不触发持久化。
        kernel.movePlugin("t1", toIndex: 0, persist: persist)
        kernel.movePlugin("svc.1", toIndex: 0, persist: persist)
        #expect(persistCalls == 0)

        kernel.movePlugin("t3", toIndex: -5, persist: persist)
        #expect(kernel.orderedPlugins().filter { !$0.isService }.map(\.id) == ["t3", "t1", "t2"])
        #expect(storedOrder == ["t3", "unloaded.plugin", "t1", "t2", "unloaded.tail"])

        kernel.movePlugin("t3", toIndex: 99, persist: persist)
        #expect(kernel.orderedPlugins().filter { !$0.isService }.map(\.id) == ["t1", "t2", "t3"])
        #expect(storedOrder == ["t1", "unloaded.plugin", "t2", "t3", "unloaded.tail"])

        kernel.movePlugin("t3", earlier: true, persist: persist)
        #expect(kernel.orderedPlugins().filter { !$0.isService }.map(\.id) == ["t1", "t3", "t2"])
        #expect(storedOrder == ["t1", "unloaded.plugin", "t3", "t2", "unloaded.tail"])

        kernel.movePlugin("t3", earlier: false, persist: persist)
        #expect(kernel.orderedPlugins().filter { !$0.isService }.map(\.id) == ["t1", "t2", "t3"])
        #expect(storedOrder == ["t1", "unloaded.plugin", "t2", "t3", "unloaded.tail"])
        #expect(persistCalls == 4)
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
    let isService: Bool
    let defaultOpenShortcut: String?

    init(id: String, displayName: String, isViewport: Bool = false, isService: Bool = false, defaultOpenShortcut: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.isViewport = isViewport
        self.isService = isService
        self.defaultOpenShortcut = defaultOpenShortcut
    }

    func activate(_ kernel: Kernel) {}

    func deactivate() {}
}
