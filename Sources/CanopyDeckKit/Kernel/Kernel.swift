import CanopyToolWire
import Foundation
import Observation

/// 外壳标识。内核只拿字符串，不认识任何窗口。
public enum ShellID {
    public static let notch = "com.canopydeck.shell.notch"
    public static let menuBar = "com.canopydeck.shell.menubar"
}

/// 命令执行前，宿主服务代取的访达目标。
public struct FinderContext: Sendable, Equatable {
    public var paths: [String]
    public var failure: String?

    public init(paths: [String], failure: String? = nil) {
        self.paths = paths
        self.failure = failure
    }
}

/// 状态一行。采样点由工具提供，图由外壳画。
public struct StatusContribution: Identifiable, Equatable, Sendable {
    public let id: String
    public let ownerID: String
    /// 展开后和菜单列表里的标题。
    public var text: String
    /// 外壳紧凑位置和菜单栏图标旁边的短指标。空字符串表示该处不写文字。
    public var indicator: String
    public var systemImage: String
    public var level: StatusLevel
    public var readings: [(label: String, value: String)]
    public var samples: [Double]
    public var figures: [StatusFigure]

    public init(
        id: String,
        ownerID: String,
        text: String,
        systemImage: String,
        level: StatusLevel = .quiet,
        readings: [(label: String, value: String)] = [],
        samples: [Double] = [],
        indicator: String = "",
        figures: [StatusFigure] = []
    ) {
        self.id = id
        self.ownerID = ownerID
        self.text = text
        self.indicator = indicator
        self.systemImage = systemImage
        self.level = level
        self.readings = readings
        self.samples = samples
        self.figures = figures
    }

    public static func == (lhs: StatusContribution, rhs: StatusContribution) -> Bool {
        lhs.id == rhs.id
            && lhs.text == rhs.text
            && lhs.indicator == rhs.indicator
            && lhs.level == rhs.level
            && lhs.samples == rhs.samples
            && lhs.figures == rhs.figures
            && lhs.readings.map(\.label) == rhs.readings.map(\.label)
            && lhs.readings.map(\.value) == rhs.readings.map(\.value)
    }
}

/// 一条命令。执行体留在登记它的工具里。
public struct CommandContribution: Identifiable {
    public let id: String
    public let ownerID: String
    public var title: String
    public var systemImage: String
    public var shortcut: String?
    public var needsFinderTargets: Bool
    /// 为真时快捷键只展开这个插件。为假时快捷键只执行。
    public var showsPage: Bool
    /// 页面上怎样描述这条命令将要使用的访达路径。
    public var finderPathUse: FinderPathUse?
    public var perform: @MainActor (FinderContext) async -> String

    public init(
        id: String,
        ownerID: String,
        title: String,
        systemImage: String,
        shortcut: String? = nil,
        needsFinderTargets: Bool = false,
        showsPage: Bool = false,
        finderPathUse: FinderPathUse? = nil,
        perform: @escaping @MainActor (FinderContext) async -> String
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.needsFinderTargets = needsFinderTargets
        self.showsPage = showsPage
        self.finderPathUse = finderPathUse
        self.perform = perform
    }
}

/// 一块面板的数据。外壳画列表、图片，或打开网页地址。
public struct PanelContribution: Identifiable {
    public let id: String
    public let ownerID: String
    public var title: String
    public var systemImage: String
    public var pageURL: String?
    /// 点一条时要执行的命令。参数是这条的标识。
    public var itemCommandID: String?

    public init(
        id: String,
        ownerID: String,
        title: String,
        systemImage: String,
        pageURL: String? = nil,
        itemCommandID: String? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.systemImage = systemImage
        self.pageURL = pageURL
        self.itemCommandID = itemCommandID
    }
}

/// 拖放。外壳收到文件后按标识转交。
public struct DropContribution: Identifiable {
    public let id: String
    public let ownerID: String
    public var title: String
    public var handle: @MainActor ([URL]) async -> String

    public init(
        id: String,
        ownerID: String,
        title: String,
        handle: @escaping @MainActor ([URL]) async -> String
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.handle = handle
    }
}

/// 结果条目。命令面板和剪贴板历史共用。
public struct ResultItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String

    public var imagePath: String?

    public init(id: String, title: String, subtitle: String = "", imagePath: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.imagePath = imagePath
    }
}

/// 一条待登记的快捷键。内核只保留这张表；真正向系统注册的是热键服务。
public struct HotKeyBinding: Equatable, Sendable {
    public static let summonOwnerID = "com.canopydeck.summon"
    public static let summonCommandID = "show"
    public static let openCommandID = "open"

    public var ownerID: String
    public var commandID: String
    public var shortcut: String
    public var action: HotKeyAction

    public init(ownerID: String, commandID: String, shortcut: String, action: HotKeyAction) {
        self.ownerID = ownerID
        self.commandID = commandID
        self.shortcut = shortcut
        self.action = action
    }
}

public enum HotKeyAction: Equatable, Sendable {
    /// 要看页面。不执行命令。
    case showPage
    /// 直接执行命令。
    case perform
    /// 只展开这个插件。
    case openPlugin
    /// 召唤当前这一面。不切换插件。
    case summon
}

/// 装进内核的插件。外壳、服务、工具都是这一个协议。
@MainActor
public protocol CanopyPlugin: AnyObject {
    var id: String { get }
    var displayName: String { get }
    /// 服务插件为真。设置页据此与工具分开，避免和剪贴板、AirDrop 排在一起。
    var isService: Bool { get }
    var serviceDependencies: [String] { get }
    func activate(_ kernel: Kernel)
    func deactivate()
}

extension CanopyPlugin {
    public var isService: Bool { false }
    public var serviceDependencies: [String] { [] }
}

/// 内核：装卸、登记、事件、配置。不创建窗口。
@MainActor
@Observable
public final class Kernel {
    public static let shared = Kernel()

    public private(set) var statuses: [StatusContribution] = []
    public private(set) var commands: [CommandContribution] = []
    public private(set) var panels: [PanelContribution] = []
    public private(set) var drops: [DropContribution] = []
    public private(set) var plugins: [any CanopyPlugin] = []
    /// 有字段的插件把字段表留在这里。停用后保留，避免字段跟着进程一起消失。设置窗口画在该插件下面。
    public private(set) var preferencePages: [PluginPreferencePage] = []
    public var selectedStatusID: String?
    /// 当前要在甲板里展开的插件。没有状态的插件也靠它被选中。
    public var focusedOwnerID: String?
    /// 用户点过芯片或用快捷键打开过某个插件。在此之前，展开页跟着紧凑指标走。
    private var didChooseFocus = false
    public private(set) var lastResultTitle: String = ""
    public private(set) var lastResultMessage: String = ""
    public private(set) var lastResultIsFailure = false
    public private(set) var logs: [String] = []

    /// 命令需要访达路径时由服务插件填上。
    public var resolveFinderTargets: (@MainActor () async -> FinderContext)?
    /// 偏好写入、绑定表更新之后通知外壳。
    public var onSettingsSaved: (@MainActor () -> Void)?
    /// 要看页面的命令快捷键。由应用把这个插件展开到当前这一面，不执行命令。
    public var onCommandShortcut: (@MainActor (_ ownerID: String) -> Void)?
    /// 插件的打开快捷键。只展开，不执行命令。
    public var onPluginOpen: (@MainActor (_ ownerID: String) -> Void)?
    /// 召唤快捷键。不切换插件。
    public var onSummon: (@MainActor () -> Void)?
    /// 当前应该登记的快捷键。热键服务据此向系统注册。
    public private(set) var hotKeyBindings: [HotKeyBinding] = []
    /// 绑定表变化时由热键服务接上。服务卸下后清空。
    var syncHotKeys: (@MainActor ([HotKeyBinding]) -> Void)?
    /// 实况页底栏和状态项菜单里的「设置…」。窗口属于菜单栏外壳，内核只转发。
    public var onOpenSettings: (@MainActor () -> Void)?
    /// 条目或结果更新时加一。外壳读这个值来刷新列表，登记表本身不带窗口。
    public private(set) var resultGeneration = 0
    private var resultHandlers: [String: @MainActor (String, String, Bool) -> Void] = [:]

    private var commandResults: [String: [ResultItem]] = [:]
    private var heldForService: Set<String> = []
    public private(set) var activeResultCommandID: String?

    public func items(for commandID: String) -> [ResultItem] {
        commandResults[commandID] ?? []
    }

    /// 外壳各自订阅命令结果。停用时只撤掉自己的那一份。
    public func addResultHandler(id: String, _ handler: @escaping @MainActor (String, String, Bool) -> Void) {
        resultHandlers[id] = handler
    }

    public func removeResultHandler(id: String) {
        resultHandlers.removeValue(forKey: id)
    }

    public func install(_ plugin: any CanopyPlugin) {
        guard !plugins.contains(where: { $0.id == plugin.id }) else { return }
        plugins.append(plugin)
        if isEnabled(plugin.id), dependenciesMet(plugin) {
            plugin.activate(self)
        } else if isEnabled(plugin.id) {
            heldForService.insert(plugin.id)
        }
        publishHotKeyBindings()
    }

    public func refreshToolPreferences() {
        for plugin in plugins {
            (plugin as? ExternalToolPlugin)?.pushPreferences()
        }
        publishHotKeyBindings()
        onSettingsSaved?()
    }

    public func stopAll() {
        for plugin in plugins {
            plugin.deactivate()
        }
    }

    /// 对本地助手开放的命令。隐藏集合为空时全部开放。
    public func commandsForLocalAgent() -> [CommandContribution] {
        let hidden = SettingsStore.shared.settings.mcpHiddenCommandIDs
        return commands.filter { !hidden.contains($0.id) }
    }

    public func isEnabled(_ id: String) -> Bool {
        let settings = SettingsStore.shared.settings
        if id == ShellID.notch || id == ShellID.menuBar {
            return !settings.disabledShellIDs.contains(id)
        }
        return !settings.disabledPluginIDs.contains(id)
    }

    public func setEnabled(_ enabled: Bool, id: String) {
        SettingsStore.shared.update { settings in
            if id == ShellID.notch || id == ShellID.menuBar {
                if enabled {
                    settings.disabledShellIDs.remove(id)
                } else {
                    settings.disabledShellIDs.insert(id)
                }
            } else if enabled {
                settings.disabledPluginIDs.remove(id)
            } else {
                settings.disabledPluginIDs.insert(id)
            }
        }
        guard let plugin = plugins.first(where: { $0.id == id }) else { return }
        if enabled, dependenciesMet(plugin) {
            heldForService.remove(id)
            plugin.activate(self)
            releaseHeldPlugins()
        } else if enabled {
            heldForService.insert(id)
        } else {
            heldForService.remove(id)
            plugin.deactivate()
            clearContributions(owner: id)
            holdDependents(of: id)
        }
    }

    private func dependenciesMet(_ plugin: any CanopyPlugin) -> Bool {
        plugin.serviceDependencies.allSatisfy { serviceID in
            isEnabled(serviceID) && plugins.contains { $0.id == serviceID }
        }
    }

    private func holdDependents(of serviceID: String) {
        for plugin in plugins where plugin.serviceDependencies.contains(serviceID) && isEnabled(plugin.id) {
            plugin.deactivate()
            clearContributions(owner: plugin.id)
            heldForService.insert(plugin.id)
        }
    }

    private func releaseHeldPlugins() {
        for plugin in plugins where heldForService.contains(plugin.id) && isEnabled(plugin.id) && dependenciesMet(plugin) {
            plugin.activate(self)
            heldForService.remove(plugin.id)
        }
    }

    /// 已有插件留在原位更新。新插件按安装顺序插入，避免后更新的状态挤到菜单栏图标上。
    public func replaceStatuses(owner: String, with next: [StatusContribution]) {
        if let previousIndex = statuses.firstIndex(where: { $0.ownerID == owner }) {
            statuses.removeAll { $0.ownerID == owner }
            statuses.insert(contentsOf: next, at: min(previousIndex, statuses.count))
        } else if !next.isEmpty {
            let order = plugins.map(\.id)
            let ownerRank = order.firstIndex(of: owner) ?? order.count
            let insertAt = statuses.firstIndex { existing in
                (order.firstIndex(of: existing.ownerID) ?? order.count) > ownerRank
            } ?? statuses.count
            statuses.insert(contentsOf: next, at: insertAt)
        }
        if !didChooseFocus {
            followLeadingStatus()
        }
    }

    /// 选中某个插件。它有状态时，甲板里的状态卡跟着切到第一条。
    public func focus(ownerID: String) {
        didChooseFocus = true
        focusedOwnerID = ownerID
        if selectedStatusID.flatMap({ status(id: $0) })?.ownerID != ownerID {
            selectedStatusID = statuses.first { $0.ownerID == ownerID }?.id
        }
    }

    /// 选中某一条状态，并把它所属的插件定为当前插件。
    public func focus(statusID: String) {
        guard let status = status(id: statusID) else { return }
        didChooseFocus = true
        selectedStatusID = statusID
        focusedOwnerID = status.ownerID
    }

    /// 当前正在展示的插件。显式焦点优先，否则落到当前状态。
    public func resolvedOwnerID() -> String? {
        if let focusedOwnerID { return focusedOwnerID }
        if let id = selectedStatusID, let status = status(id: id) { return status.ownerID }
        return statuses.first?.ownerID ?? commands.first?.ownerID
    }

    /// 这条快捷键是否已经被召唤、插件打开或其他命令占用。没有冲突时返回 nil。
    /// 改召唤时两个忽略参数都留空，避免和自己冲突。改打开时传入该插件标识。改命令时传入该命令标识。
    public func shortcutConflict(
        raw: String,
        ignoringCommandID: String? = nil,
        ignoringPluginOpenID: String? = nil
    ) -> String? {
        guard let hotKey = GlobalHotKey(shortcut: raw) else { return "格式无效" }
        let settings = settingsProvider()
        let editingLauncher = ignoringCommandID == nil && ignoringPluginOpenID == nil
        if !editingLauncher,
           let launcher = GlobalHotKey(shortcut: settings.launcherShortcut),
           launcher.rawRepresentation == hotKey.rawRepresentation {
            return "召唤"
        }
        for (pluginID, shortcut) in settings.pluginOpenShortcuts {
            if pluginID == ignoringPluginOpenID { continue }
            guard !shortcut.isEmpty,
                  let existing = GlobalHotKey(shortcut: shortcut),
                  existing.rawRepresentation == hotKey.rawRepresentation else { continue }
            let name = plugins.first { $0.id == pluginID }?.displayName ?? pluginID
            return "\(name) 的打开"
        }
        for command in commands {
            if command.id == ignoringCommandID { continue }
            guard let shortcut = effectiveShortcut(for: command),
                  let existing = GlobalHotKey(shortcut: shortcut),
                  existing.rawRepresentation == hotKey.rawRepresentation else { continue }
            return command.title
        }
        return nil
    }

    /// 生效的命令快捷键。覆盖表缺席时用插件声明；空字符串表示用户关掉了它。
    public func effectiveShortcut(for command: CommandContribution) -> String? {
        resolvedShortcut(for: command, settings: settingsProvider())
    }

    private func resolvedShortcut(for command: CommandContribution, settings: UserSettings) -> String? {
        let key = UserSettings.commandShortcutKey(pluginID: command.ownerID, commandID: command.id)
        if let override = settings.commandShortcutOverrides[key] {
            return override.isEmpty ? nil : override
        }
        return command.shortcut
    }

    public func replaceCommands(owner: String, with next: [CommandContribution]) {
        commands.removeAll { $0.ownerID == owner }
        commands.append(contentsOf: next)
        publishHotKeyBindings()
    }

    public func replacePanels(owner: String, with next: [PanelContribution]) {
        panels.removeAll { $0.ownerID == owner }
        panels.append(contentsOf: next)
    }

    public func replaceDrops(owner: String, with next: [DropContribution]) {
        drops.removeAll { $0.ownerID == owner }
        drops.append(contentsOf: next)
    }

    /// 用工具登记的字段表替换该插件的设置页。空表表示这个插件没有自己的偏好。
    public func replacePreferenceFields(owner: String, title: String, fields: [PluginPreferenceField]) {
        preferencePages.removeAll { $0.pluginID == owner }
        guard !fields.isEmpty else { return }
        preferencePages.append(PluginPreferencePage(pluginID: owner, title: title, fields: fields))
        let order = plugins.map(\.id)
        preferencePages.sort { lhs, rhs in
            (order.firstIndex(of: lhs.pluginID) ?? order.count) < (order.firstIndex(of: rhs.pluginID) ?? order.count)
        }
    }

    public func status(id: String) -> StatusContribution? {
        statuses.first { $0.id == id }
    }

    /// 菜单栏图标和外壳常驻短指标上的那一条。没指定时取登记表第一条。
    /// 指定的那条还没登记、但它的插件仍启用时，不改用已经先到的其他状态。
    public func leadingStatus() -> StatusContribution? {
        let settings = SettingsStore.shared.settings
        if let id = settings.leadingStatusID {
            if let status = status(id: id) { return status }
            if let owner = pluginID(owningStatus: id), isEnabled(owner) {
                return nil
            }
            return statuses.first
        }
        return statuses.first
    }

    /// 紧凑显示改了，且用户还没点选过页面时，展开页跟着改。
    public func alignUnchosenFocus() {
        if !didChooseFocus {
            followLeadingStatus()
        }
    }

    /// 还没被用户点选时，展开页和紧凑指标用同一条状态。
    private func followLeadingStatus() {
        if let leading = leadingStatus() {
            focusedOwnerID = leading.ownerID
            selectedStatusID = leading.id
        } else {
            focusedOwnerID = nil
            selectedStatusID = nil
        }
    }

    /// 状态标识以插件标识为前缀。用来判断指定的紧凑指标属于哪一个插件。
    private func pluginID(owningStatus id: String) -> String? {
        plugins.map(\.id)
            .filter { id == $0 || id.hasPrefix($0 + ".") }
            .max { $0.count < $1.count }
    }

    public func performCommand(_ id: String, paths: [String]? = nil) async {
        guard let command = commands.first(where: { $0.id == id }) else { return }
        let context: FinderContext
        if let paths {
            context = FinderContext(paths: paths)
        } else if command.needsFinderTargets {
            let resolved = await resolveFinderTargets?() ?? FinderContext(paths: [], failure: "访达服务未安装")
            if let failure = resolved.failure, !failure.isEmpty {
                publishResult(title: command.title, message: failure, isFailure: true, commandID: id, items: nil)
                return
            }
            context = resolved
        } else {
            context = FinderContext(paths: [])
        }
        let message = await command.perform(context)
        publishResult(title: command.title, message: message, isFailure: false, commandID: id, items: commandResults[id])
    }

    public func storeItems(_ items: [ResultItem], for commandID: String) {
        commandResults[commandID] = items
        activeResultCommandID = commandID
        resultGeneration += 1
    }

    /// 外壳收到文件时转交的拖放。优先 AirDrop。
    public func preferredDropID() -> String? {
        drops.first { $0.id == "com.canopydeck.plugin.airdrop.send" }?.id ?? drops.first?.id
    }

    public func performDrop(_ id: String, urls: [URL]) async {
        guard let drop = drops.first(where: { $0.id == id }) else { return }
        let message = await drop.handle(urls)
        publishResult(title: drop.title, message: message, isFailure: false, commandID: id, items: nil)
    }

    public func log(_ line: String) {
        logs.append(line)
        if logs.count > 200 {
            logs.removeFirst(logs.count - 200)
        }
    }

    private func publishResult(
        title: String,
        message: String,
        isFailure: Bool,
        commandID: String,
        items: [ResultItem]?
    ) {
        lastResultTitle = title
        lastResultMessage = message
        lastResultIsFailure = isFailure
        if items != nil {
            activeResultCommandID = commandID
        }
        resultGeneration += 1
        let handlers = Array(resultHandlers.values)
        for handler in handlers {
            handler(title, message, isFailure)
        }
        log("\(title): \(message)")
    }

    public func clearOwner(_ owner: String) {
        clearContributions(owner: owner)
    }

    private func clearContributions(owner: String) {
        statuses.removeAll { $0.ownerID == owner }
        commands.removeAll { $0.ownerID == owner }
        panels.removeAll { $0.ownerID == owner }
        drops.removeAll { $0.ownerID == owner }
        if !didChooseFocus {
            followLeadingStatus()
        }
        publishHotKeyBindings()
    }

    /// 按当前命令、打开快捷键和召唤快捷键重写绑定表，并交给热键服务。
    private func publishHotKeyBindings() {
        publishHotKeyBindings(using: settingsProvider())
    }

    func publishHotKeyBindings(using settings: UserSettings) {
        hotKeyBindings = makeHotKeyBindings(settings: settings)
        syncHotKeys?(hotKeyBindings)
    }

    func makeHotKeyBindings(settings: UserSettings) -> [HotKeyBinding] {
        var bindings: [HotKeyBinding] = []
        var seenOwners = Set<String>()
        for plugin in plugins {
            seenOwners.insert(plugin.id)
            appendCommandBindings(owner: plugin.id, settings: settings, to: &bindings)
            appendOpenShortcut(owner: plugin.id, settings: settings, to: &bindings)
        }
        let strayOwners = commands.map(\.ownerID).filter { !seenOwners.contains($0) }
        for owner in strayOwners where seenOwners.insert(owner).inserted {
            appendCommandBindings(owner: owner, settings: settings, to: &bindings)
        }
        if let hotKey = GlobalHotKey(shortcut: settings.launcherShortcut) {
            bindings.append(HotKeyBinding(
                ownerID: HotKeyBinding.summonOwnerID,
                commandID: HotKeyBinding.summonCommandID,
                shortcut: hotKey.rawRepresentation,
                action: .summon
            ))
        }
        return bindings
    }

    /// 热键服务在系统热键触发后调用。打开页面和直接执行都从这里分出去。
    public func dispatchHotKey(_ binding: HotKeyBinding) async {
        switch binding.action {
        case .showPage:
            onCommandShortcut?(binding.ownerID)
        case .perform:
            await performCommand(binding.commandID)
        case .openPlugin:
            onPluginOpen?(binding.ownerID)
        case .summon:
            onSummon?()
        }
    }

    /// 测试注入一份偏好，避免读到本机已经保存的快捷键。
    var settingsProvider: @MainActor () -> UserSettings = { SettingsStore.shared.settings }

    private func appendCommandBindings(owner: String, settings: UserSettings, to bindings: inout [HotKeyBinding]) {
        for command in commands where command.ownerID == owner {
            guard let shortcut = resolvedShortcut(for: command, settings: settings),
                  let hotKey = GlobalHotKey(shortcut: shortcut) else { continue }
            bindings.append(HotKeyBinding(
                ownerID: command.ownerID,
                commandID: command.id,
                shortcut: hotKey.rawRepresentation,
                action: command.showsPage ? .showPage : .perform
            ))
        }
    }

    private func appendOpenShortcut(owner: String, settings: UserSettings, to bindings: inout [HotKeyBinding]) {
        guard owner != ShellID.notch, owner != ShellID.menuBar, isEnabled(owner, in: settings) else { return }
        let raw = settings.pluginOpenShortcuts[owner] ?? ""
        guard let hotKey = GlobalHotKey(shortcut: raw) else { return }
        bindings.append(HotKeyBinding(
            ownerID: owner,
            commandID: HotKeyBinding.openCommandID,
            shortcut: hotKey.rawRepresentation,
            action: .openPlugin
        ))
    }

    private func isEnabled(_ id: String, in settings: UserSettings) -> Bool {
        if id == ShellID.notch || id == ShellID.menuBar {
            return !settings.disabledShellIDs.contains(id)
        }
        return !settings.disabledPluginIDs.contains(id)
    }
}
