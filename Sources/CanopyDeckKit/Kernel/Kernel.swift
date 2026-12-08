import Foundation
import Observation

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
    /// 为真时只走提示，不当常驻短指标，也不画成状态卡。
    public var alertOnly: Bool
    /// 提示卡片正文。空则外壳改用短指标。
    public var detail: String
    /// 提示卡片里的预览图。
    public var imagePath: String?

    public init(
        id: String,
        ownerID: String,
        text: String,
        systemImage: String,
        level: StatusLevel = .quiet,
        readings: [(label: String, value: String)] = [],
        samples: [Double] = [],
        indicator: String = "",
        figures: [StatusFigure] = [],
        alertOnly: Bool = false,
        detail: String = "",
        imagePath: String? = nil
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
        self.alertOnly = alertOnly
        self.detail = detail
        self.imagePath = imagePath
    }

    public static func == (lhs: StatusContribution, rhs: StatusContribution) -> Bool {
        lhs.id == rhs.id
            && lhs.text == rhs.text
            && lhs.indicator == rhs.indicator
            && lhs.level == rhs.level
            && lhs.alertOnly == rhs.alertOnly
            && lhs.detail == rhs.detail
            && lhs.imagePath == rhs.imagePath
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
    /// 为假时只给面板行内动作用，不进页面、设置和本地 MCP。
    public var listed: Bool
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
        listed: Bool = true,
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
        self.listed = listed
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
    /// 为真时外壳在列表上放搜索框，按标题和副标题在本地过滤。
    public var searchable: Bool
    /// 分类芯片的顺序。条目里没出现的分类不画。
    public var categories: [String]
    /// 固定一条时要执行的命令。参数是这条的标识。
    public var pinCommandID: String?
    /// 删除一条时要执行的命令。参数是这条的标识。
    public var deleteCommandID: String?
    /// 画在搜索行右侧的命令。页面不再把它另画成一张命令卡。
    public var toolbarCommandID: String?
    /// 条目带打开标记时，行内要执行的命令。参数是这条的标识。
    public var openCommandID: String?
    /// 为真时这一页是暂存架，不画成普通列表。
    public var shelf: Bool

    public init(
        id: String,
        ownerID: String,
        title: String,
        systemImage: String,
        pageURL: String? = nil,
        itemCommandID: String? = nil,
        searchable: Bool = false,
        categories: [String] = [],
        pinCommandID: String? = nil,
        deleteCommandID: String? = nil,
        toolbarCommandID: String? = nil,
        openCommandID: String? = nil,
        shelf: Bool = false
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.systemImage = systemImage
        self.pageURL = pageURL
        self.itemCommandID = itemCommandID
        self.searchable = searchable
        self.categories = categories
        self.pinCommandID = pinCommandID
        self.deleteCommandID = deleteCommandID
        self.toolbarCommandID = toolbarCommandID
        self.openCommandID = openCommandID
        self.shelf = shelf
    }
}

/// 拖放。外壳收到文件后按标识转交。
public struct DropContribution: Identifiable {
    public let id: String
    public let ownerID: String
    public var title: String
    /// 为真时，拖近屏幕顶部的文件交给这一条。
    public var approach: Bool
    public var handle: @MainActor ([URL]) async -> String

    public init(
        id: String,
        ownerID: String,
        title: String,
        approach: Bool = false,
        handle: @escaping @MainActor ([URL]) async -> String
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.approach = approach
        self.handle = handle
    }
}

/// 展开页上的一格。有状态的插件一格对应一条状态；只有命令或面板的插件占一格。
public struct PluginPageSlot: Identifiable, Equatable, Sendable {
    public let id: String
    public let ownerID: String
    /// 这一格对应的状态。没有状态的插件为 nil。
    public let statusID: String?

    public init(id: String, ownerID: String, statusID: String?) {
        self.id = id
        self.ownerID = ownerID
        self.statusID = statusID
    }
}

/// 结果条目。命令结果和列表面板共用。
public struct ResultItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String
    public var imagePath: String?
    /// 外壳用来画分类芯片。空字符串表示不参加分类。
    public var category: String
    /// 固定的条目由工具排在前面。外壳只按这个标记画。
    public var pinned: Bool
    /// 为真且面板声明了打开命令时，行内放打开按钮。
    public var opens: Bool

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        imagePath: String? = nil,
        category: String = "",
        pinned: Bool = false,
        opens: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.imagePath = imagePath
        self.category = category
        self.pinned = pinned
        self.opens = opens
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
    /// 服务插件为真。设置页据此与工具分开，避免和剪贴板、暂存架排在一起。
    var isService: Bool { get }
    /// 视窗为真。启用状态记在视窗集合里，不跟工具混在一起。
    var isViewport: Bool { get }
    var serviceDependencies: [String] { get }
    func activate(_ kernel: Kernel)
    func deactivate()
}

extension CanopyPlugin {
    public var isService: Bool { false }
    public var isViewport: Bool { false }
    public var serviceDependencies: [String] { [] }
}

/// 平台上的服务钩子。工具按这些名字调用，实现留在平台里。
public struct ServiceHooks {
    /// 访达路径。
    public var finder: (@MainActor () async -> FinderContext)?
    /// 把当前剪贴板粘进先前的应用。返回是否粘上。
    public var paste: (@MainActor () async -> Bool)?
    /// 分享一组路径。返回是否打开了分享。
    public var share: (@MainActor ([URL]) -> Bool)?
    /// 把快捷键绑定表交给热键实现。卸下后清空。
    public var hotKey: (@MainActor ([HotKeyBinding]) -> Void)?

    public init() {}
}

/// 这一次 `performCommand` 自己带回来的句子。页面按这次返回值显示，不读全局结果。
public struct CommandRunResult: Equatable, Sendable {
    public var message: String
    public var isFailure: Bool

    public init(message: String, isFailure: Bool) {
        self.message = message
        self.isFailure = isFailure
    }
}

/// 内核：装卸、登记、事件、配置。不创建窗口。
@MainActor
@Observable
public final class Kernel {
    public static let shared = Kernel()

    /// 访达、粘贴、分享、热键。粘贴在内核建立时接上，其余由对应实现接上。
    public var hooks = ServiceHooks()

    public private(set) var statuses: [StatusContribution] = []
    public private(set) var commands: [CommandContribution] = []
    public private(set) var panels: [PanelContribution] = []
    public private(set) var drops: [DropContribution] = []
    public private(set) var plugins: [any CanopyPlugin] = []
    /// 有字段的插件把字段表留在这里。停用后保留，避免字段跟着进程一起消失。设置窗口画在该插件下面。
    public private(set) var preferencePages: [PluginPreferencePage] = []
    public var selectedStatusID: String?
    /// 当前要展开的插件。没有状态的插件也靠它被选中。
    public var focusedOwnerID: String?
    /// 用户点过芯片或用快捷键打开过某个插件。在此之前，展开页跟着插件顺序里的第一页走。
    private var didChooseFocus = false
    public private(set) var lastResultTitle: String = ""
    public private(set) var lastResultMessage: String = ""
    /// 这一次结果自己的条目。没有列表时是空，不用上一条命令留下的条目。
    public private(set) var lastResultItems: [ResultItem] = []
    /// 这一次结果的图标。命令用自己的图标，其余用勾或警示。
    public private(set) var lastResultSystemImage: String = "checkmark.circle"
    public private(set) var lastResultIsFailure = false
    /// 最近一次写入结果的命令。快捷键行靠它认领。点按回执用 `performCommand` 的返回值。
    public private(set) var lastResultCommandID = ""
    /// 只在命令结果写入时增加。快捷键行靠它刷新，面板刷新不碰它。
    public private(set) var lastResultToken = 0
    public private(set) var logs: [String] = []

    init() {
        hooks.paste = { await FrontAppPaste.deliver() }
    }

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
    /// 实况页底栏和状态项菜单里的「设置…」。窗口属于菜单栏外壳，内核只转发。
    public var onOpenSettings: (@MainActor () -> Void)?
    /// 某个插件的面板刚被替换。宿主用来给暂存架接上自己的拖放。
    public var onPanelsReplaced: (@MainActor (_ owner: String, _ panels: [PanelContribution]) -> Void)?
    /// 条目或结果更新时加一。外壳读这个值来刷新列表，登记表本身不带窗口。
    public private(set) var resultGeneration = 0
    private var resultHandlers: [String: @MainActor (String, String, Bool) -> Void] = [:]

    private var commandResults: [String: [ResultItem]] = [:]
    private var heldForService: Set<String> = []
    /// 还会登记状态、但第一条还没到的插件。常驻短指标不能越过它们。
    private var statusExpectedOwners: Set<String> = []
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

    /// 按已保存的外部工具再装一次。文件要已经在支持目录里，这里不下载，也不弹权限。
    public func installSavedExternalTools() {
        for tool in SettingsStore.shared.settings.installedExternalTools {
            installExternal(tool)
        }
    }

    /// 用落盘后的可执行文件装上外部工具。标识若已被内置插件占用，则跳过，不替换它。
    public func installExternal(_ tool: InstalledExternalTool) {
        guard RemoteToolInstaller.isSafeComponent(tool.id),
              RemoteToolInstaller.isSafeComponent(tool.executable) else {
            log("外部工具名称不安全，已跳过")
            return
        }
        if let existing = plugins.first(where: { $0.id == tool.id }) {
            guard (existing as? ExternalToolPlugin)?.executableURL != nil else {
                log("外部工具标识与已有插件冲突 \(tool.id)")
                return
            }
            removeInstalled(tool.id)
        }
        install(ExternalToolPlugin(
            id: tool.id,
            displayName: tool.name,
            executableName: tool.executable,
            executableURL: RemoteToolInstaller.localExecutable(id: tool.id, executable: tool.executable),
            serviceDependencies: tool.serviceDependencies,
            publishesStatus: tool.publishesStatus
        ))
    }

    /// 第一帧标识和清单不一致。停掉进程，删掉安装记录和文件，下次启动不再拉起。
    func discardMismatchedExternalTool(_ id: String) {
        uninstallExternal(id: id)
    }

    /// 卸掉外部工具：停掉进程，删掉安装记录和文件。内置插件不受影响。
    public func uninstallExternal(id: String) {
        guard RemoteToolInstaller.isSafeComponent(id) else {
            log("外部工具名称不安全，未卸下")
            return
        }
        let recorded = SettingsStore.shared.settings.installedExternalTools.contains { $0.id == id }
        let runningExternal = (plugins.first(where: { $0.id == id }) as? ExternalToolPlugin)?.executableURL != nil
        guard recorded || runningExternal else { return }
        SettingsStore.shared.update { settings in
            settings.installedExternalTools.removeAll { $0.id == id }
            settings.disabledPluginIDs.remove(id)
        }
        if runningExternal {
            removeInstalled(id)
        }
        try? FileManager.default.removeItem(at: RemoteToolInstaller.directory(id: id))
    }

    /// 卸掉一个已经用文件地址装上的外部工具。内置插件不受影响。
    public func retireExternal(id: String) {
        guard (plugins.first(where: { $0.id == id }) as? ExternalToolPlugin)?.executableURL != nil else { return }
        removeInstalled(id)
    }

    private func removeInstalled(_ id: String) {
        if let existing = plugins.first(where: { $0.id == id }) {
            existing.deactivate()
        }
        plugins.removeAll { $0.id == id }
        heldForService.remove(id)
        clearContributions(owner: id)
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

    /// 对本地助手开放的命令。行内动作不开放。停用的工具不开放。隐藏集合为空时，其余命令全部开放。
    public func commandsForLocalAgent() -> [CommandContribution] {
        let settings = SettingsStore.shared.settings
        let hidden = settings.mcpHiddenCommandIDs
        return commands.filter { command in
            command.listed
                && !hidden.contains(command.id)
                && isEnabled(command.ownerID, in: settings)
        }
    }

    public func isEnabled(_ id: String) -> Bool {
        isEnabled(id, in: SettingsStore.shared.settings)
    }

    public func setEnabled(_ enabled: Bool, id: String) {
        let viewport = isViewport(id)
        SettingsStore.shared.update { settings in
            if viewport {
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

    /// 已有插件留在自己的位置上更新。位置来自插件显示顺序，不看来谁先登记。
    public func replaceStatuses(owner: String, with next: [StatusContribution]) {
        replaceOwned(&statuses, owner: owner, with: next, ownerID: \.ownerID)
        if !didChooseFocus {
            followPluginOrder()
        }
    }

    /// 显示顺序。`pluginOrder` 里记下的标识在前，其余插件按安装顺序接在后面。
    public func orderedPlugins() -> [any CanopyPlugin] {
        let saved = settingsProvider().pluginOrder
        var seen = Set<String>()
        var result: [any CanopyPlugin] = []
        for id in saved {
            guard seen.insert(id).inserted, let plugin = plugins.first(where: { $0.id == id }) else { continue }
            result.append(plugin)
        }
        for plugin in plugins where !seen.contains(plugin.id) {
            result.append(plugin)
        }
        return result
    }

    /// 展开页的格子，顺序与 `orderedPlugins()` 一致。外壳和没有页面的插件不出现。
    public func pageSlots() -> [PluginPageSlot] {
        var slots: [PluginPageSlot] = []
        for plugin in orderedPlugins() {
            if pluginGroup(plugin) != .tool || !isEnabled(plugin.id) { continue }
            let owned = statuses.filter { $0.ownerID == plugin.id }
            if !owned.isEmpty {
                for status in owned {
                    slots.append(PluginPageSlot(id: status.id, ownerID: plugin.id, statusID: status.id))
                }
                continue
            }
            let hasPage = commands.contains { $0.ownerID == plugin.id } || panels.contains { $0.ownerID == plugin.id }
            if hasPage {
                slots.append(PluginPageSlot(id: plugin.id, ownerID: plugin.id, statusID: nil))
            }
        }
        return slots
    }

    /// 在工具里与相邻的一个交换，并记下工具顺序。外壳和服务保持安装顺序。换位后展开页改到新的第一页。
    public func movePlugin(_ id: String, earlier: Bool) {
        let ordered = orderedPlugins()
        guard let plugin = ordered.first(where: { $0.id == id }), pluginGroup(plugin) == .tool else { return }
        let peers = ordered.enumerated().filter { pluginGroup($0.element) == .tool }
        guard let peerIndex = peers.firstIndex(where: { $0.element.id == id }) else { return }
        let targetPeer = earlier ? peerIndex - 1 : peerIndex + 1
        guard peers.indices.contains(targetPeer) else { return }
        var ids = peers.map(\.element.id)
        ids.swapAt(peerIndex, targetPeer)
        SettingsStore.shared.set(\.pluginOrder, to: ids)
        didChooseFocus = false
        applyDisplayOrder()
    }

    /// 工具里还能不能往该方向移动。外壳和服务不能调顺序。
    public func canMovePlugin(_ id: String, earlier: Bool) -> Bool {
        let ordered = orderedPlugins()
        guard let plugin = ordered.first(where: { $0.id == id }), pluginGroup(plugin) == .tool else { return false }
        let peers = ordered.filter { pluginGroup($0) == .tool }
        guard let index = peers.firstIndex(where: { $0.id == id }) else { return false }
        let target = earlier ? index - 1 : index + 1
        return peers.indices.contains(target)
    }

    /// 选中某个插件。它有状态时，状态卡跟着切到第一条。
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

    /// 当前正在展示的插件。显式焦点优先，否则落到显示顺序里的第一页。
    public func resolvedOwnerID() -> String? {
        if let focusedOwnerID { return focusedOwnerID }
        if let id = selectedStatusID, let status = status(id: id) { return status.ownerID }
        return pageSlots().first?.ownerID
    }

    /// 这条快捷键是否已经被召唤、插件打开或其他命令占用。没有冲突时返回 nil。
    /// 改召唤时两个忽略参数都留空，避免和自己冲突。改打开时传入该插件标识。改命令时传入该命令标识。
    public func shortcutConflict(
        raw: String,
        ignoringCommandID: String? = nil,
        ignoringPluginOpenID: String? = nil
    ) -> String? {
        guard let hotKey = GlobalHotKey(shortcut: raw) else { return String(localized: "格式无效", bundle: .module) }
        let settings = settingsProvider()
        let editingLauncher = ignoringCommandID == nil && ignoringPluginOpenID == nil
        if !editingLauncher,
           let launcher = GlobalHotKey(shortcut: settings.launcherShortcut),
           launcher.rawRepresentation == hotKey.rawRepresentation {
            return String(localized: "召唤", bundle: .module)
        }
        for (pluginID, shortcut) in settings.pluginOpenShortcuts {
            if pluginID == ignoringPluginOpenID { continue }
            guard !shortcut.isEmpty,
                  let existing = GlobalHotKey(shortcut: shortcut),
                  existing.rawRepresentation == hotKey.rawRepresentation else { continue }
            let name = plugins.first { $0.id == pluginID }?.displayName ?? pluginID
            return String(localized: "\(name) 的打开", bundle: .module)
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
        replaceOwned(&commands, owner: owner, with: next, ownerID: \.ownerID)
        if !didChooseFocus {
            followPluginOrder()
        }
        publishHotKeyBindings()
    }

    public func replacePanels(owner: String, with next: [PanelContribution]) {
        replaceOwned(&panels, owner: owner, with: next, ownerID: \.ownerID)
        if !didChooseFocus {
            followPluginOrder()
        }
        onPanelsReplaced?(owner, next)
    }

    public func replaceDrops(owner: String, with next: [DropContribution]) {
        replaceOwned(&drops, owner: owner, with: next, ownerID: \.ownerID)
    }

    /// 用工具登记的字段表替换该插件的设置页。空表表示这个插件没有自己的偏好。
    public func replacePreferenceFields(owner: String, title: String, fields: [PluginPreferenceField]) {
        preferencePages.removeAll { $0.pluginID == owner }
        if !fields.isEmpty {
            preferencePages.append(PluginPreferencePage(pluginID: owner, title: title, fields: fields))
        }
        preferencePages = sortedByPluginOrder(preferencePages, ownerID: \.pluginID)
    }

    public func status(id: String) -> StatusContribution? {
        statuses.first { $0.id == id }
    }

    /// 常驻短指标上的那一条。
    /// 没指定时取显示顺序里第一条可作指标的状态。只提醒的状态跳过。
    /// 更靠前的插件若还会登记可作指标的状态、但第一条还没到，就不改用后面已经先到的状态。
    public func leadingStatus() -> StatusContribution? {
        let settings = SettingsStore.shared.settings
        if let id = settings.leadingStatusID {
            if let status = status(id: id) {
                if StatusRole.isIndicator(status) { return status }
            } else if let owner = pluginID(owningStatus: id), isEnabled(owner) {
                return nil
            }
        }
        return firstOrderedStatus()
    }

    /// 这个插件还会登记状态。停用、退出或确认没有状态时清掉。
    func setStatusExpected(_ owner: String, expected: Bool) {
        var owners = statusExpectedOwners
        let changed: Bool
        if expected {
            changed = owners.insert(owner).inserted
        } else {
            changed = owners.remove(owner) != nil
        }
        if changed {
            statusExpectedOwners = owners
        }
    }

    /// 按显示顺序取第一条可作指标的状态。只提醒的跳过。遇到还在等待可作指标状态的插件就停。
    private func firstOrderedStatus() -> StatusContribution? {
        for plugin in orderedPlugins() {
            guard pluginGroup(plugin) == .tool, isEnabled(plugin.id) else { continue }
            let owned = statuses.filter { $0.ownerID == plugin.id }
            if let status = owned.first(where: StatusRole.isIndicator) {
                return status
            }
            if owned.isEmpty, statusExpectedOwners.contains(plugin.id) {
                return nil
            }
        }
        return nil
    }

    /// 紧凑显示或插件顺序改了，且用户还没点选过页面时，展开页回到显示顺序里的第一页。
    public func alignUnchosenFocus() {
        if !didChooseFocus {
            followPluginOrder()
        }
    }

    /// 还没被用户点选时，展开页打开显示顺序里第一个有页面的工具。
    private func followPluginOrder() {
        guard let slot = pageSlots().first else {
            focusedOwnerID = nil
            selectedStatusID = nil
            return
        }
        focusedOwnerID = slot.ownerID
        selectedStatusID = slot.statusID
    }

    private enum PluginGroup {
        case shell
        case service
        case tool
    }

    private func pluginGroup(_ plugin: any CanopyPlugin) -> PluginGroup {
        if plugin.isViewport {
            return .shell
        }
        if plugin.isService {
            return .service
        }
        return .tool
    }

    /// 按当前显示顺序重排已经登记的内容，并在用户还没点选时回到第一页。
    private func applyDisplayOrder() {
        statuses = sortedByPluginOrder(statuses, ownerID: \.ownerID)
        commands = sortedByPluginOrder(commands, ownerID: \.ownerID)
        panels = sortedByPluginOrder(panels, ownerID: \.ownerID)
        drops = sortedByPluginOrder(drops, ownerID: \.ownerID)
        preferencePages = sortedByPluginOrder(preferencePages, ownerID: \.pluginID)
        if !didChooseFocus {
            followPluginOrder()
        }
    }

    private func replaceOwned<T>(_ items: inout [T], owner: String, with next: [T], ownerID: (T) -> String) {
        items.removeAll { ownerID($0) == owner }
        items.append(contentsOf: next)
        items = sortedByPluginOrder(items, ownerID: ownerID)
    }

    /// 同一插件内保持原有先后。Swift 的排序不稳定，所以用原来的下标作次序。
    private func sortedByPluginOrder<T>(_ items: [T], ownerID: (T) -> String) -> [T] {
        let ranks = Dictionary(uniqueKeysWithValues: orderedPlugins().enumerated().map { ($1.id, $0) })
        return items.enumerated().sorted { lhs, rhs in
            let left = ranks[ownerID(lhs.element)] ?? Int.max
            let right = ranks[ownerID(rhs.element)] ?? Int.max
            if left != right { return left < right }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 状态标识以插件标识为前缀。用来判断指定的紧凑指标属于哪一个插件。
    private func pluginID(owningStatus id: String) -> String? {
        plugins.map(\.id)
            .filter { id == $0 || id.hasPrefix($0 + ".") }
            .max { $0.count < $1.count }
    }

    /// 取访达路径。钩子没接上时返回失败，不猜测路径。
    func finderContext() async -> FinderContext {
        await hooks.finder?() ?? FinderContext(paths: [], failure: String(localized: "访达服务未安装", bundle: .module))
    }

    public func performCommand(_ id: String, paths: [String]? = nil) async -> CommandRunResult {
        guard let command = commands.first(where: { $0.id == id }) else {
            return CommandRunResult(message: "", isFailure: true)
        }
        let context: FinderContext
        if let paths {
            context = FinderContext(paths: paths)
        } else if command.needsFinderTargets {
            let resolved = await finderContext()
            if let failure = resolved.failure, !failure.isEmpty {
                publishResult(title: command.title, message: failure, isFailure: true, commandID: id, items: nil)
                return CommandRunResult(message: failure, isFailure: true)
            }
            context = resolved
        } else {
            context = FinderContext(paths: [])
        }
        let message = await command.perform(context)
        publishResult(title: command.title, message: message, isFailure: false, commandID: id, items: commandResults[id])
        return CommandRunResult(message: message, isFailure: false)
    }

    /// 写入某个命令或面板的条目。只有命令标识会把结果卡片切过来，面板刷新不盖住上一条命令结果。
    public func storeItems(_ items: [ResultItem], for id: String) {
        commandResults[id] = items
        if commands.contains(where: { $0.id == id }) {
            activeResultCommandID = id
        }
        resultGeneration += 1
    }

    /// 拖近屏幕顶部时转交的拖放。取登记时标明的那一条。
    public func preferredDropID() -> String? {
        drops.first { $0.approach }?.id
    }

    /// 当前优先拖放属于哪一个插件。没有拖放时为 nil。
    public func preferredDropOwnerID() -> String? {
        guard let id = preferredDropID() else { return nil }
        return drops.first { $0.id == id }?.ownerID
    }

    /// 把文件交给已登记的拖放，不另外发提示。
    public func deliverDrop(_ id: String, urls: [URL]) async {
        guard let drop = drops.first(where: { $0.id == id }) else { return }
        _ = await drop.handle(urls)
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
        lastResultCommandID = commandID
        lastResultToken += 1
        lastResultItems = items ?? []
        lastResultSystemImage = commands.first(where: { $0.id == commandID })?.systemImage
            ?? (isFailure ? "exclamationmark.triangle" : "checkmark.circle")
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
            followPluginOrder()
        }
        publishHotKeyBindings()
    }

    /// 按当前命令、打开快捷键和召唤快捷键重写绑定表，并交给热键服务。
    private func publishHotKeyBindings() {
        publishHotKeyBindings(using: settingsProvider())
    }

    func publishHotKeyBindings(using settings: UserSettings) {
        hotKeyBindings = makeHotKeyBindings(settings: settings)
        hooks.hotKey?(hotKeyBindings)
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
            _ = await performCommand(binding.commandID)
        case .openPlugin:
            onPluginOpen?(binding.ownerID)
        case .summon:
            onSummon?()
        }
    }

    /// 测试注入一份偏好，避免读到本机已经保存的快捷键。
    var settingsProvider: @MainActor () -> UserSettings = { SettingsStore.shared.settings }

    private func appendCommandBindings(owner: String, settings: UserSettings, to bindings: inout [HotKeyBinding]) {
        // 停用的工具不占快捷键。打开快捷键已在 appendOpenShortcut 里按启用过滤，命令快捷键原先不过滤。
        guard isEnabled(owner, in: settings) else { return }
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
        guard !isViewport(owner), isEnabled(owner, in: settings) else { return }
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
        if isViewport(id) {
            return !settings.disabledShellIDs.contains(id)
        }
        return !settings.disabledPluginIDs.contains(id)
    }

    private func isViewport(_ id: String) -> Bool {
        plugins.first { $0.id == id }?.isViewport == true
    }
}
