import CanopyToolWire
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
    /// 菜单栏「图标 + 指标」模式下置于指标前的语义短前缀；空串表示不显示前缀。
    public var indicatorLabel: String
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
        indicatorLabel: String = "",
        figures: [StatusFigure] = [],
        alertOnly: Bool = false,
        detail: String = "",
        imagePath: String? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.text = text
        self.indicator = indicator
        self.indicatorLabel = indicatorLabel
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
            && lhs.indicatorLabel == rhs.indicatorLabel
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
    /// 为真时属于高危动作，默认不对本机助手开放，需显式开启。
    public var requiresExplicitAssistantOptIn: Bool
    /// 为真时命令需要参数，不作为无参按钮或快捷键展示。
    public var requiresParameters: Bool
    public var perform: @MainActor (FinderContext) async -> CommandRunResult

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
        requiresExplicitAssistantOptIn: Bool = false,
        requiresParameters: Bool = false,
        perform: @escaping @MainActor (FinderContext) async -> CommandRunResult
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
        self.requiresExplicitAssistantOptIn = requiresExplicitAssistantOptIn
        self.requiresParameters = requiresParameters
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
    /// 为真时这一页是受管开发服务启动器。
    public var services: Bool
    /// 列表为空时的提示文案。
    public var emptyHint: String?
    /// 行尾删除/停止按钮图标。缺省为 `trash`。
    public var deleteIcon: String?
    /// 行尾删除/停止按钮悬停说明。缺省为「删除」。
    public var deleteHelp: String?
    /// 为真时列表为空也保留工具栏按钮。
    public var showToolbarWhenEmpty: Bool
    /// 为真时行尾删除/停止动作启用两段式确认。
    public var confirmsDelete: Bool
    /// 为真时搜索与分类过滤改由工具进程通过 `.queryPanel` 远程查询有界窗口。
    public var remoteSearch: Bool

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
        shelf: Bool = false,
        services: Bool = false,
        emptyHint: String? = nil,
        deleteIcon: String? = nil,
        deleteHelp: String? = nil,
        showToolbarWhenEmpty: Bool = false,
        confirmsDelete: Bool = false,
        remoteSearch: Bool = false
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
        self.services = services
        self.emptyHint = emptyHint
        self.deleteIcon = deleteIcon
        self.deleteHelp = deleteHelp
        self.showToolbarWhenEmpty = showToolbarWhenEmpty
        self.confirmsDelete = confirmsDelete
        self.remoteSearch = remoteSearch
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
    /// 为假时隐藏行尾删除/停止动作。
    public var deletable: Bool

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        imagePath: String? = nil,
        category: String = "",
        pinned: Bool = false,
        opens: Bool = false,
        deletable: Bool = true
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.imagePath = imagePath
        self.category = category
        self.pinned = pinned
        self.opens = opens
        self.deletable = deletable
    }
}

/// 一条待登记的快捷键。内核只保留这张表；真正向系统注册的是热键服务。
public struct HotKeyBinding: Equatable, Sendable {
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
    /// 只展开这个工具。
    case openPlugin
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
    /// 工具默认打开快捷键（`pluginOpenShortcuts` 缺席时生效，空字符串覆写表示用户关闭）。
    var defaultOpenShortcut: String? { get }
    func activate(_ kernel: Kernel)
    func deactivate()
}

extension CanopyPlugin {
    public var isService: Bool { false }
    public var isViewport: Bool { false }
    public var serviceDependencies: [String] { [] }
    public var defaultOpenShortcut: String? { nil }
}

/// 通过任务局部状态在单次命令执行期内抑制自动粘贴，支持并发安全与自定义钩子隔离。
/// 仅对结构化并发与 `Task {}` 子任务生效，调用链内不得在 `Task.detached` 中依赖此标记。
private enum PasteSuppression {
    @TaskLocal static var isSuppressed = false
}

/// 平台上的服务钩子。工具按这些名字调用，实现留在平台里。
public struct ServiceHooks {
    /// 访达路径。
    public var finder: (@MainActor () async -> FinderContext)?
    private var rawPaste: (@MainActor () async -> Bool)?
    /// 把当前剪贴板粘进先前的应用。返回是否粘上。
    public var paste: (@MainActor () async -> Bool)? {
        get {
            guard !PasteSuppression.isSuppressed else { return nil }
            return rawPaste
        }
        set {
            rawPaste = newValue
        }
    }
    /// 分享一组路径。返回是否打开了分享。
    public var share: (@MainActor ([URL]) -> Bool)?
    /// 把快捷键绑定表交给热键实现。卸下后清空。
    public var hotKey: (@MainActor ([HotKeyBinding]) -> Void)?
    /// 由外壳托管模态目录选择（避免 `.transient` Popover 失焦自动收起）。
    public var chooseDirectory: (@MainActor () -> String?)?

    public init() {}
}

/// 这一次 `performCommand` 自己带回来的句子。页面按这次返回值显示，不读全局结果。
public struct CommandRunResult: Equatable, Sendable {
    public var message: String
    public var isFailure: Bool
    public var serviceEnsure: ServiceEnsureResult?
    public var serviceLogs: ServiceLogTail?
    public var clipboardItems: [ClipboardItemSummary]?
    public var clipboardItem: ClipboardItemDetail?

    public init(
        message: String,
        isFailure: Bool,
        serviceEnsure: ServiceEnsureResult? = nil,
        serviceLogs: ServiceLogTail? = nil,
        clipboardItems: [ClipboardItemSummary]? = nil,
        clipboardItem: ClipboardItemDetail? = nil
    ) {
        self.message = message
        self.isFailure = isFailure
        self.serviceEnsure = serviceEnsure
        self.serviceLogs = serviceLogs
        self.clipboardItems = clipboardItems
        self.clipboardItem = clipboardItem
    }
}

/// 面板有界远程查询结果，区分空匹配与真实查询失败。
public struct PanelQueryResult: Sendable, Equatable {
    public let items: [ResultItem]
    public let errorMessage: String?

    public init(items: [ResultItem], errorMessage: String? = nil) {
        self.items = items
        self.errorMessage = errorMessage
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
    /// 当前由工具进程推送的监听 TCP 端口快照。
    public private(set) var listeningPorts: [ListeningPort] = []
    private var portsOwnerID: String?
    /// 当前由工具进程推送的开发服务与项目快照。
    public private(set) var servicesSnapshot: ServicesSnapshot = ServicesSnapshot()
    private var servicesOwnerID: String?
    /// 按面板 ID 注册的通用条目装饰器，避免内核硬编码具体插件 ID 与展示文案。
    private var panelDecorators: [String: @MainActor ([ResultItem]) -> [ResultItem]] = [:]
    private var rawDecoratedPanelItems: [String: [ResultItem]] = [:]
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
    /// 要看页面的命令快捷键。由菜单栏外壳打开对应工具页，不执行命令。
    public var onCommandShortcut: (@MainActor (_ ownerID: String) -> Void)?
    /// 工具的打开快捷键。只打开，不执行命令。
    public var onPluginOpen: (@MainActor (_ ownerID: String) -> Void)?
    /// 当前应该登记的快捷键。热键服务据此向系统注册。
    public private(set) var hotKeyBindings: [HotKeyBinding] = []
    /// 「设置…」。窗口属于菜单栏外壳，内核只转发。
    public var onOpenSettings: (@MainActor () -> Void)?
    /// 打开全量项目列表窗口（L3）。窗口由菜单栏外壳拥有。
    public var onOpenProjectsWindow: (@MainActor () -> Void)?
    /// 条目或结果更新时加一。外壳读这个值来刷新列表，登记表本身不带窗口。
    public private(set) var resultGeneration = 0
    /// 按面板/命令 ID 隔离的更新计数，避免无关工具刷新打断当前远程搜索。
    public private(set) var panelRevisions: [String: Int] = [:]
    private var resultHandlers: [String: @MainActor (String, String, Bool) -> Void] = [:]

    private var commandResults: [String: [ResultItem]] = [:]
    private var heldForService: Set<String> = []
    /// 还会登记状态、但第一条还没到的插件。常驻短指标不能越过它们。
    private var statusExpectedOwners: Set<String> = []
    public private(set) var activeResultCommandID: String?

    public func items(for commandID: String) -> [ResultItem] {
        commandResults[commandID] ?? []
    }

    /// 向声明了远程查询能力的面板所属工具发起有界查询。
    public func queryPanel(_ panelID: String, query: String, category: String?, limit: Int = 200) async -> PanelQueryResult {
        guard let panel = panels.first(where: { $0.id == panelID }) else {
            let message = String(localized: "找不到面板", bundle: .module)
            log("远程查询失败：找不到面板 \(panelID)")
            return PanelQueryResult(items: [], errorMessage: message)
        }
        guard let plugin = plugins.first(where: { $0.id == panel.ownerID }) as? ExternalToolPlugin else {
            let message = String(localized: "该工具不支持远程搜索", bundle: .module)
            log("远程查询失败：面板 \(panelID) 所属工具 \(panel.ownerID) 不支持远程查询")
            return PanelQueryResult(items: [], errorMessage: message)
        }
        let response = await plugin.queryPanel(
            panelID: panelID,
            query: query,
            category: category,
            limit: limit
        )
        if response.isFailure {
            let detail = response.message.isEmpty ? String(localized: "未知错误", bundle: .module) : response.message
            log("远程查询失败（\(panelID)）：\(detail)")
            return PanelQueryResult(items: [], errorMessage: detail)
        }
        return PanelQueryResult(items: response.items.map(ExternalToolPlugin.item))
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

    /// 本机助手（CLI / MCP）访问某条命令的校验结果。
    public enum AgentCommandAccess {
        case allowed(CommandContribution)
        case notAllowed(CommandContribution)
        case notFound
    }

    /// 对本机助手（CLI / MCP）开放的命令。行内动作不开放，停用的工具不开放。
    public func commandsForLocalAgent() -> [CommandContribution] {
        let settings = settingsProvider()
        return commands.filter { isCommandAllowedForAssistant($0, settings: settings) }
    }

    /// 校验命令对本机助手是否可见，区分「不存在」与「未开放」。
    public func agentCommandAccess(for commandID: String) -> AgentCommandAccess {
        guard let command = commands.first(where: { $0.id == commandID }) else {
            return .notFound
        }
        let allowed = isCommandAllowedForAssistant(command, settings: settingsProvider())
        return allowed ? .allowed(command) : .notAllowed(command)
    }

    /// 命令是否允许本机助手访问的唯一判断：显式拒绝优先，高危命令走白名单 Opt-In。
    public func isCommandAllowedForAssistant(_ command: CommandContribution, settings: UserSettings) -> Bool {
        guard command.listed,
              isEnabled(command.ownerID, in: settings),
              !settings.assistantHiddenCommandIDs.contains(command.id) else {
            return false
        }
        if command.requiresExplicitAssistantOptIn {
            return settings.assistantAllowedCommandIDs.contains(command.id)
        }
        return true
    }

    /// 判断复合命令的前置命令是否均对本机助手开放。
    public func arePrerequisitesAllowed(for commandID: String, settings: UserSettings) -> Bool {
        AssistantCommandPolicy.prerequisiteCommandIDs(for: commandID).allSatisfy { prerequisiteID in
            guard let command = commands.first(where: { $0.id == prerequisiteID }) else { return false }
            return isCommandAllowedForAssistant(command, settings: settings)
        }
    }

    public func isEnabled(_ id: String) -> Bool {
        isEnabled(id, in: settingsProvider())
    }

    public func setEnabled(_ enabled: Bool, id: String) {
        guard !isViewport(id) else { return }
        let optInCommandIDs = commands
            .filter { $0.ownerID == id && $0.requiresExplicitAssistantOptIn }
            .map(\.id)
        SettingsStore.shared.update { settings in
            if enabled {
                settings.disabledPluginIDs.remove(id)
            } else {
                settings.disabledPluginIDs.insert(id)
                // 停用工具时按命令 ID 前缀及运行时登记一并收回高危授权，覆盖未激活或已崩溃场景。
                let prefix = id + "."
                settings.assistantAllowedCommandIDs = settings.assistantAllowedCommandIDs.filter { commandID in
                    !optInCommandIDs.contains(commandID) && !commandID.hasPrefix(prefix)
                }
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

    func dependenciesMet(_ plugin: any CanopyPlugin) -> Bool {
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

    /// 在工具里与相邻的一个交换，并记下工具顺序（保留尚未加载的插件 ID；会重置焦点选择标记 `didChooseFocus`）。
    public func movePlugin(_ id: String, earlier: Bool, persist: (([String]) -> Void)? = nil) {
        let ordered = orderedPlugins()
        guard let plugin = ordered.first(where: { $0.id == id }), pluginGroup(plugin) == .tool else { return }
        let peers = ordered.filter { pluginGroup($0) == .tool }.map(\.id)
        guard let peerIndex = peers.firstIndex(of: id) else { return }
        let targetPeer = earlier ? peerIndex - 1 : peerIndex + 1
        guard peers.indices.contains(targetPeer) else { return }
        movePlugin(id, toIndex: targetPeer, persist: persist)
    }

    /// 将工具移动到工具列表的指定下标，保留 `pluginOrder` 中未加载且不重复的插件 ID（会重置 `didChooseFocus`）。
    public func movePlugin(_ id: String, toIndex targetIndex: Int, persist: (([String]) -> Void)? = nil) {
        let ordered = orderedPlugins()
        guard let plugin = ordered.first(where: { $0.id == id }), pluginGroup(plugin) == .tool else { return }
        var ids = ordered.filter { pluginGroup($0) == .tool }.map(\.id)
        guard let sourceIndex = ids.firstIndex(of: id) else { return }
        let clamped = min(max(targetIndex, 0), ids.count - 1)
        guard sourceIndex != clamped else { return }
        let moved = ids.remove(at: sourceIndex)
        ids.insert(moved, at: clamped)
        let saved = settingsProvider().pluginOrder
        let liveSet = Set(ids)
        var seenUnloaded = Set<String>()
        var nextOrder: [String] = []
        var liveCursor = 0
        for savedID in saved {
            if liveSet.contains(savedID) {
                if liveCursor < ids.count {
                    nextOrder.append(ids[liveCursor])
                    liveCursor += 1
                }
            } else if seenUnloaded.insert(savedID).inserted {
                nextOrder.append(savedID)
            }
        }
        while liveCursor < ids.count {
            nextOrder.append(ids[liveCursor])
            liveCursor += 1
        }
        if let persist {
            persist(nextOrder)
        } else {
            SettingsStore.shared.set(\.pluginOrder, to: nextOrder)
        }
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

    /// 这条快捷键是否已经被其他工具打开或命令占用。没有冲突时返回 nil。
    public func shortcutConflict(
        raw: String,
        ignoringCommandID: String? = nil,
        ignoringPluginOpenID: String? = nil
    ) -> String? {
        guard let hotKey = GlobalHotKey(shortcut: raw) else { return String(localized: "格式无效", bundle: .module) }
        let settings = settingsProvider()
        for plugin in plugins where !plugin.isViewport && !plugin.isService {
            if plugin.id == ignoringPluginOpenID { continue }
            guard isEnabled(plugin.id, in: settings),
                  let shortcut = resolvedOpenShortcut(for: plugin.id, settings: settings),
                  let existing = GlobalHotKey(shortcut: shortcut),
                  existing.rawRepresentation == hotKey.rawRepresentation else { continue }
            return String(localized: "\(plugin.displayName) 的打开", bundle: .module)
        }
        for command in commands {
            if command.id == ignoringCommandID { continue }
            guard !command.requiresParameters,
                  isEnabled(command.ownerID, in: settings),
                  let shortcut = resolvedShortcut(for: command, settings: settings),
                  let existing = GlobalHotKey(shortcut: shortcut),
                  existing.rawRepresentation == hotKey.rawRepresentation else { continue }
            return command.title
        }
        return nil
    }

    /// 生效的工具打开快捷键。覆盖表缺席时用插件声明默认值；空字符串表示用户明确关闭。
    public func effectiveOpenShortcut(for pluginID: String) -> String? {
        resolvedOpenShortcut(for: pluginID, settings: settingsProvider())
    }

    private func resolvedOpenShortcut(for pluginID: String, settings: UserSettings) -> String? {
        if let override = settings.pluginOpenShortcuts[pluginID] {
            return override.isEmpty ? nil : override
        }
        guard let fallback = plugins.first(where: { $0.id == pluginID })?.defaultOpenShortcut,
              !fallback.isEmpty else {
            return nil
        }
        return fallback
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
    }

    public func replaceDrops(owner: String, with next: [DropContribution]) {
        replaceOwned(&drops, owner: owner, with: next, ownerID: \.ownerID)
    }

    public func replacePorts(owner: String, with next: [ListeningPort]) {
        portsOwnerID = owner
        let changed = listeningPorts != next
        listeningPorts = next
        if changed {
            refreshPanelDecorations()
        }
    }

    public func replaceServicesSnapshot(owner: String, with next: ServicesSnapshot) {
        servicesOwnerID = owner
        let servicesChanged = servicesSnapshot.services != next.services
        servicesSnapshot = next
        if servicesChanged {
            refreshPanelDecorations()
        }
    }

    public func setPanelDecorator(panelID: String, _ decorator: @escaping @MainActor ([ResultItem]) -> [ResultItem]) {
        panelDecorators[panelID] = decorator
        if let raw = rawDecoratedPanelItems[panelID] ?? commandResults[panelID] {
            rawDecoratedPanelItems[panelID] = raw
            let decorated = decorator(raw)
            if commandResults[panelID] != decorated {
                commandResults[panelID] = decorated
                panelRevisions[panelID, default: 0] += 1
                resultGeneration += 1
            }
        }
    }

    private func refreshPanelDecorations() {
        var didChange = false
        for (panelID, decorator) in panelDecorators {
            guard let raw = rawDecoratedPanelItems[panelID] else { continue }
            let decorated = decorator(raw)
            if commandResults[panelID] != decorated {
                commandResults[panelID] = decorated
                panelRevisions[panelID, default: 0] += 1
                didChange = true
            }
        }
        if didChange {
            resultGeneration += 1
        }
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
            if let status = owned.first(where: { StatusRole.isIndicator($0) && !$0.indicator.isEmpty }) {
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

    public func performCommand(
        _ id: String,
        paths: [String]? = nil,
        silent: Bool = false,
        suppressPaste: Bool = false
    ) async -> CommandRunResult {
        guard let command = commands.first(where: { $0.id == id }) else {
            return CommandRunResult(message: "", isFailure: true)
        }
        let context: FinderContext
        if let paths {
            context = FinderContext(paths: paths)
        } else if command.needsFinderTargets {
            let resolved = await finderContext()
            if let failure = resolved.failure, !failure.isEmpty {
                if !silent {
                    publishResult(title: command.title, message: failure, isFailure: true, commandID: id, items: nil)
                }
                return CommandRunResult(message: failure, isFailure: true)
            }
            context = resolved
        } else {
            context = FinderContext(paths: [])
        }
        let runResult: CommandRunResult
        if suppressPaste {
            runResult = await PasteSuppression.$isSuppressed.withValue(true) {
                await command.perform(context)
            }
        } else {
            runResult = await command.perform(context)
        }
        if !silent {
            publishResult(title: command.title, message: runResult.message, isFailure: runResult.isFailure, commandID: id, items: commandResults[id])
        }
        return runResult
    }

    /// 写入某个命令或面板的条目。只有命令标识会把结果卡片切过来，面板刷新不盖住上一条命令结果。
    public func storeItems(_ items: [ResultItem], for id: String) {
        if let decorator = panelDecorators[id] {
            rawDecoratedPanelItems[id] = items
            commandResults[id] = decorator(items)
        } else {
            commandResults[id] = items
        }
        if commands.contains(where: { $0.id == id }) {
            activeResultCommandID = id
        }
        panelRevisions[id, default: 0] += 1
        resultGeneration += 1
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
        let removedPanelIDs = panels.filter { $0.ownerID == owner }.map(\.id)
        let removedCommandIDs = commands.filter { $0.ownerID == owner }.map(\.id)
        for panelID in removedPanelIDs {
            commandResults.removeValue(forKey: panelID)
            rawDecoratedPanelItems.removeValue(forKey: panelID)
            panelRevisions.removeValue(forKey: panelID)
        }
        for commandID in removedCommandIDs {
            commandResults.removeValue(forKey: commandID)
            panelRevisions.removeValue(forKey: commandID)
        }
        statuses.removeAll { $0.ownerID == owner }
        commands.removeAll { $0.ownerID == owner }
        panels.removeAll { $0.ownerID == owner }
        drops.removeAll { $0.ownerID == owner }
        if let activeResultCommandID, removedCommandIDs.contains(activeResultCommandID) {
            self.activeResultCommandID = nil
        }
        var shouldRefreshDecorators = false
        if portsOwnerID == owner {
            portsOwnerID = nil
            listeningPorts = []
            shouldRefreshDecorators = true
        }
        if servicesOwnerID == owner {
            servicesOwnerID = nil
            servicesSnapshot = ServicesSnapshot()
            shouldRefreshDecorators = true
        }
        if shouldRefreshDecorators {
            refreshPanelDecorations()
        }
        if !removedPanelIDs.isEmpty || !removedCommandIDs.isEmpty {
            resultGeneration += 1
        }
        if !didChooseFocus {
            followPluginOrder()
        }
        publishHotKeyBindings()
    }

    /// 按当前命令和打开快捷键重写绑定表，并交给热键服务。
    private func publishHotKeyBindings() {
        publishHotKeyBindings(using: settingsProvider())
    }

    func publishHotKeyBindings(using settings: UserSettings) {
        hotKeyBindings = makeHotKeyBindings(settings: settings)
        hooks.hotKey?(hotKeyBindings)
    }

    func makeHotKeyBindings(settings: UserSettings) -> [HotKeyBinding] {
        var explicitBindings: [HotKeyBinding] = []
        var defaultBindings: [HotKeyBinding] = []
        var claimedExplicitKeys = Set<String>()
        var seenOwners = Set<String>()

        func appendOwner(_ owner: String, includeOpen: Bool) {
            guard isEnabled(owner, in: settings) else { return }
            for command in commands where command.ownerID == owner && !command.requiresParameters {
                let key = UserSettings.commandShortcutKey(pluginID: command.ownerID, commandID: command.id)
                let isExplicit = settings.commandShortcutOverrides[key] != nil
                guard let shortcut = resolvedShortcut(for: command, settings: settings),
                      let hotKey = GlobalHotKey(shortcut: shortcut) else { continue }
                let binding = HotKeyBinding(
                    ownerID: command.ownerID,
                    commandID: command.id,
                    shortcut: hotKey.rawRepresentation,
                    action: command.showsPage ? .showPage : .perform
                )
                if isExplicit {
                    explicitBindings.append(binding)
                    claimedExplicitKeys.insert(hotKey.rawRepresentation)
                } else {
                    defaultBindings.append(binding)
                }
            }
            if includeOpen, !isViewport(owner), !isServicePlugin(owner) {
                let isExplicit = settings.pluginOpenShortcuts[owner] != nil
                guard let raw = resolvedOpenShortcut(for: owner, settings: settings),
                      let hotKey = GlobalHotKey(shortcut: raw) else { return }
                let binding = HotKeyBinding(
                    ownerID: owner,
                    commandID: HotKeyBinding.openCommandID,
                    shortcut: hotKey.rawRepresentation,
                    action: .openPlugin
                )
                if isExplicit {
                    explicitBindings.append(binding)
                    claimedExplicitKeys.insert(hotKey.rawRepresentation)
                } else {
                    defaultBindings.append(binding)
                }
            }
        }

        for plugin in plugins {
            seenOwners.insert(plugin.id)
            appendOwner(plugin.id, includeOpen: true)
        }
        let strayOwners = commands.map(\.ownerID).filter { !seenOwners.contains($0) }
        for owner in strayOwners where seenOwners.insert(owner).inserted {
            appendOwner(owner, includeOpen: false)
        }
        // 用户显式覆写始终优先于插件新增默认值，防止升级时默认快捷键静默抢占既有配置。
        var filteredDefaults: [HotKeyBinding] = []
        for binding in defaultBindings {
            if claimedExplicitKeys.contains(binding.shortcut) {
                log("默认快捷键已让位给用户覆写：\(binding.ownerID) \(binding.shortcut)")
                continue
            }
            filteredDefaults.append(binding)
        }
        return explicitBindings + filteredDefaults
    }

    private func isServicePlugin(_ id: String) -> Bool {
        plugins.first(where: { $0.id == id })?.isService ?? false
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
        }
    }

    /// 测试注入一份偏好，避免读到本机已经保存的快捷键。
    var settingsProvider: @MainActor () -> UserSettings = { SettingsStore.shared.settings }

    private func isEnabled(_ id: String, in settings: UserSettings) -> Bool {
        if isViewport(id) {
            return true
        }
        return !settings.disabledPluginIDs.contains(id)
    }

    private func isViewport(_ id: String) -> Bool {
        plugins.first { $0.id == id }?.isViewport == true
    }
}
