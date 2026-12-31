import CryptoKit
import Foundation

/// 宿主与工具进程之间的一帧。工具不认识任何外壳。
public enum ToolEnvelope: Codable, Sendable, Equatable {
    case hello(ToolManifest)
    case status(ToolStatusLine)
    case panelItems(panelID: String, items: [ToolListItem])
    /// `paste` 为真时，宿主在辅助功能已经授权的前提下，把当前剪贴板粘进先前的应用。缺省不粘贴。
    /// `share` 为真时，宿主用隔空投送发送这次命令带回的路径。缺省不分享。
    /// `isFailure` 为真时表示命令执行失败，内核与控制面据此原样透传。
    /// `ports` 非空时随本次结果同步更新内核监听端口快照，消除与 `.ports` 帧的竞态。
    case result(
        requestID: String,
        message: String,
        items: [ToolListItem],
        paste: Bool = false,
        share: Bool = false,
        isFailure: Bool = false,
        ports: [ListeningPort]? = nil,
        servicesSnapshot: ServicesSnapshot? = nil,
        serviceEnsure: ServiceEnsureResult? = nil,
        serviceLogs: ServiceLogTail? = nil,
        status: ToolStatusLine? = nil,
        clipboardItems: [ClipboardItemSummary]? = nil,
        clipboardItem: ClipboardItemDetail? = nil
    )
    case ports([ListeningPort])
    case servicesSnapshot(ServicesSnapshot)
    case scanDirectories([String])
    case customServices([CustomServiceSpec])
    case log(String)
    case perform(requestID: String, commandID: String, paths: [String])
    case queryPanel(requestID: String, panelID: String, query: String, category: String?, limit: Int)
    case dropFiles(requestID: String, dropID: String, paths: [String])
    case preferences([String: ToolPref])
    case shutdown
}

public struct ToolManifest: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var commands: [ToolCommandSpec]
    public var drops: [ToolDropSpec]
    public var panels: [ToolPanelSpec]
    public var preferences: [ToolPreferenceField]

    public init(
        id: String,
        name: String,
        commands: [ToolCommandSpec] = [],
        drops: [ToolDropSpec] = [],
        panels: [ToolPanelSpec] = [],
        preferences: [ToolPreferenceField] = []
    ) {
        self.id = id
        self.name = name
        self.commands = commands
        self.drops = drops
        self.panels = panels
        self.preferences = preferences
    }
}

/// 一条命令怎样使用访达路径。缺省表示这条命令不靠路径预览。
public enum FinderPathUse: String, Codable, Sendable, Equatable {
    /// 恰好一项，打开这一项本身。
    case item
    /// 恰好一项。文件打开所在目录，目录打开自身。
    case parent
    /// 一项或多项都使用。
    case all
}

public struct ToolCommandSpec: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var systemImage: String
    public var shortcut: String?
    public var needsFinderTargets: Bool
    /// 为真时快捷键只展开这个插件的页面。为假时立刻执行。旧帧缺这个字段时按直接执行。
    public var showsPage: Bool
    /// 页面上怎样描述这条命令将要使用的访达路径。
    public var finderPathUse: FinderPathUse?
    /// 为假时只给面板行内动作用，不进页面、设置和本地 MCP。旧帧缺这个字段时照常列入。
    public var listed: Bool
    /// 为真时属于高危动作，默认不对本机助手开放，需在设置窗「助手」页显式开启。
    public var requiresExplicitAssistantOptIn: Bool
    /// 为真时命令需要参数，仅通过面板行内动作或 CLI/MCP 调用，不作为无参按钮或快捷键展示。
    public var requiresParameters: Bool

    public init(
        id: String,
        title: String,
        systemImage: String,
        shortcut: String? = nil,
        needsFinderTargets: Bool = false,
        showsPage: Bool = false,
        finderPathUse: FinderPathUse? = nil,
        listed: Bool = true,
        requiresExplicitAssistantOptIn: Bool = false,
        requiresParameters: Bool = false
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.needsFinderTargets = needsFinderTargets
        self.showsPage = showsPage
        self.finderPathUse = finderPathUse
        self.listed = listed
        self.requiresExplicitAssistantOptIn = requiresExplicitAssistantOptIn
        self.requiresParameters = requiresParameters
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case systemImage
        case shortcut
        case needsFinderTargets
        case showsPage
        case finderPathUse
        case listed
        case requiresExplicitAssistantOptIn
        case requiresParameters
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        systemImage = try container.decode(String.self, forKey: .systemImage)
        shortcut = try container.decodeIfPresent(String.self, forKey: .shortcut)
        needsFinderTargets = try container.decodeIfPresent(Bool.self, forKey: .needsFinderTargets) ?? false
        showsPage = try container.decodeIfPresent(Bool.self, forKey: .showsPage) ?? false
        finderPathUse = try container.decodeIfPresent(FinderPathUse.self, forKey: .finderPathUse)
        listed = try container.decodeIfPresent(Bool.self, forKey: .listed) ?? true
        requiresExplicitAssistantOptIn = try container.decodeIfPresent(Bool.self, forKey: .requiresExplicitAssistantOptIn) ?? false
        requiresParameters = try container.decodeIfPresent(Bool.self, forKey: .requiresParameters) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(systemImage, forKey: .systemImage)
        try container.encodeIfPresent(shortcut, forKey: .shortcut)
        try container.encode(needsFinderTargets, forKey: .needsFinderTargets)
        try container.encode(showsPage, forKey: .showsPage)
        try container.encodeIfPresent(finderPathUse, forKey: .finderPathUse)
        try container.encode(listed, forKey: .listed)
        if requiresExplicitAssistantOptIn {
            try container.encode(requiresExplicitAssistantOptIn, forKey: .requiresExplicitAssistantOptIn)
        }
        if requiresParameters {
            try container.encode(requiresParameters, forKey: .requiresParameters)
        }
    }
}

public struct ToolDropSpec: Codable, Sendable, Equatable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct ToolPanelSpec: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var systemImage: String
    public var pageURL: String?
    /// 点一条时要执行的命令。参数是这条的标识。缺席表示列表只展示。
    public var itemCommandID: String?
    /// 为真时外壳在列表上放搜索框，按标题和副标题在本地过滤。
    public var searchable: Bool
    /// 分类芯片的顺序。条目里没出现的分类不画。空表示不按分类过滤。
    public var categories: [String]
    /// 固定一条时要执行的命令。参数是这条的标识。缺席表示没有固定。
    public var pinCommandID: String?
    /// 删除一条时要执行的命令。参数是这条的标识。缺席表示没有删除。
    public var deleteCommandID: String?
    /// 画在搜索行右侧的命令。外壳不再把它另画成一张命令卡。
    public var toolbarCommandID: String?
    /// 条目带打开标记时，行内要执行的命令。参数是这条的标识。
    public var openCommandID: String?
    /// 为真时外壳把这一页画成暂存架：左侧分享区，右侧留下拖进来的文件。
    public var shelf: Bool
    /// 列表为空时显示的提示文案。缺省由外壳回落通用空提示。
    public var emptyHint: String?
    /// 行尾删除/停止动作的图标名。缺省为 `trash`。
    public var deleteIcon: String?
    /// 行尾删除/停止动作的悬停说明。缺省为「删除」。
    public var deleteHelp: String?
    /// 为真时列表为空也保留工具栏按钮（例如「刷新端口」）。
    public var showToolbarWhenEmpty: Bool
    /// 为真时行尾删除/停止动作启用两段式确认。
    public var confirmsDelete: Bool
    /// 为真时外壳把这一页画成受管开发服务启动器。
    public var services: Bool
    /// 为真时搜索与分类过滤改由工具进程通过 `.queryPanel` 远程查询有界窗口。
    public var remoteSearch: Bool

    public init(
        id: String,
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
        emptyHint: String? = nil,
        deleteIcon: String? = nil,
        deleteHelp: String? = nil,
        showToolbarWhenEmpty: Bool = false,
        confirmsDelete: Bool = false,
        services: Bool = false,
        remoteSearch: Bool = false
    ) {
        self.id = id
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
        self.emptyHint = emptyHint
        self.deleteIcon = deleteIcon
        self.deleteHelp = deleteHelp
        self.showToolbarWhenEmpty = showToolbarWhenEmpty
        self.confirmsDelete = confirmsDelete
        self.services = services
        self.remoteSearch = remoteSearch
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case systemImage
        case pageURL
        case itemCommandID
        case searchable
        case categories
        case pinCommandID
        case deleteCommandID
        case toolbarCommandID
        case openCommandID
        case shelf
        case emptyHint
        case deleteIcon
        case deleteHelp
        case showToolbarWhenEmpty
        case confirmsDelete
        case services
        case remoteSearch
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        systemImage = try container.decode(String.self, forKey: .systemImage)
        pageURL = try container.decodeIfPresent(String.self, forKey: .pageURL)
        itemCommandID = try container.decodeIfPresent(String.self, forKey: .itemCommandID)
        searchable = try container.decodeIfPresent(Bool.self, forKey: .searchable) ?? false
        categories = try container.decodeIfPresent([String].self, forKey: .categories) ?? []
        pinCommandID = try container.decodeIfPresent(String.self, forKey: .pinCommandID)
        deleteCommandID = try container.decodeIfPresent(String.self, forKey: .deleteCommandID)
        toolbarCommandID = try container.decodeIfPresent(String.self, forKey: .toolbarCommandID)
        openCommandID = try container.decodeIfPresent(String.self, forKey: .openCommandID)
        shelf = try container.decodeIfPresent(Bool.self, forKey: .shelf) ?? false
        emptyHint = try container.decodeIfPresent(String.self, forKey: .emptyHint)
        deleteIcon = try container.decodeIfPresent(String.self, forKey: .deleteIcon)
        deleteHelp = try container.decodeIfPresent(String.self, forKey: .deleteHelp)
        showToolbarWhenEmpty = try container.decodeIfPresent(Bool.self, forKey: .showToolbarWhenEmpty) ?? false
        confirmsDelete = try container.decodeIfPresent(Bool.self, forKey: .confirmsDelete) ?? false
        services = try container.decodeIfPresent(Bool.self, forKey: .services) ?? false
        remoteSearch = try container.decodeIfPresent(Bool.self, forKey: .remoteSearch) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(systemImage, forKey: .systemImage)
        try container.encodeIfPresent(pageURL, forKey: .pageURL)
        try container.encodeIfPresent(itemCommandID, forKey: .itemCommandID)
        try container.encode(searchable, forKey: .searchable)
        try container.encode(categories, forKey: .categories)
        try container.encodeIfPresent(pinCommandID, forKey: .pinCommandID)
        try container.encodeIfPresent(deleteCommandID, forKey: .deleteCommandID)
        try container.encodeIfPresent(toolbarCommandID, forKey: .toolbarCommandID)
        try container.encodeIfPresent(openCommandID, forKey: .openCommandID)
        if shelf {
            try container.encode(shelf, forKey: .shelf)
        }
        try container.encodeIfPresent(emptyHint, forKey: .emptyHint)
        try container.encodeIfPresent(deleteIcon, forKey: .deleteIcon)
        try container.encodeIfPresent(deleteHelp, forKey: .deleteHelp)
        if showToolbarWhenEmpty {
            try container.encode(showToolbarWhenEmpty, forKey: .showToolbarWhenEmpty)
        }
        if confirmsDelete {
            try container.encode(confirmsDelete, forKey: .confirmsDelete)
        }
        if services {
            try container.encode(services, forKey: .services)
        }
        if remoteSearch {
            try container.encode(remoteSearch, forKey: .remoteSearch)
        }
    }
}

public struct ToolReading: Codable, Sendable, Equatable {
    public var label: String
    public var value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// 一条状态要不要占用提醒位，以及提醒有多急。
public enum StatusLevel: String, Codable, Sendable, Equatable {
    /// 只是读数。可以钉在常驻短指标上，不单独提醒。
    case quiet
    /// 值得看一眼，不是坏事。
    case notice
    /// 偏离了。
    case warning
    /// 要马上看。
    case critical

    /// 提醒排序。数值小的排前面。
    public var alertRank: Int {
        switch self {
        case .critical: return 0
        case .warning: return 1
        case .notice: return 2
        case .quiet: return 3
        }
    }

    /// 静默不进提醒位。
    public var raisesAlert: Bool { self != .quiet }

    /// 告警和严重用强调色。提示保持普通前景。
    public var usesAccent: Bool {
        self == .warning || self == .critical
    }
}

/// 一条横条或叠条里的一段。`fraction` 是这一段占整条的比例。
public struct StatusMeter: Codable, Sendable, Equatable {
    public var label: String
    public var fraction: Double

    public init(label: String, fraction: Double) {
        self.label = label
        self.fraction = fraction
    }
}

/// 排行里的一行。`fraction` 以满宽为百分之百，不跟同组里的最大值比。
public struct StatusRank: Codable, Sendable, Equatable {
    public var name: String
    public var fraction: Double
    public var value: String

    public init(name: String, fraction: Double, value: String) {
        self.name = name
        self.fraction = fraction
        self.value = value
    }
}

/// 外壳能画的一块图。工具只给数，不指定窗口。
public enum StatusFigure: Codable, Sendable, Equatable {
    /// 一排细条，加上行尾说明和一条已归一化的矮曲线。
    case cores(label: String, fractions: [Double], detail: String, history: [Double], accent: Bool)
    /// 多段叠成一条。
    case stacked(label: String, segments: [StatusMeter], detail: String, accent: Bool)
    /// 一条表示满了多少。
    case meter(label: String, fraction: Double, detail: String, accent: Bool)
    /// 没有天然上限的速度，直接写字，曲线按窗口内最大值归一化。
    case rates(label: String, detail: String, history: [Double])
    /// 每行一条，满宽是百分之百。
    case ranks(label: String, rows: [StatusRank])
}

public struct ToolStatusLine: Codable, Sendable, Equatable {
    public var id: String
    /// 展开后和菜单列表里的标题。不把指标写进这里。
    public var text: String
    /// 紧凑位置和菜单栏图标旁边的短指标。
    public var indicator: String
    public var systemImage: String
    public var level: StatusLevel
    public var readings: [ToolReading]
    public var samples: [Double]
    /// 有图时外壳画图，不再把标题和短指标各占一行。
    public var figures: [StatusFigure]
    /// 为真时只参与提醒，不当菜单栏图标和左耳翼的指标。旧帧缺这个字段时仍可作指标。
    public var alertOnly: Bool
    /// 菜单栏「图标 + 指标」模式下置于指标数值前的语义短前缀（如「服务」/「SVC」）；空串表示不显示前缀。
    public var indicatorLabel: String
    /// 提示卡片正文。空则外壳改用短指标。
    public var detail: String
    /// 提示卡片里的预览图。没有图时为 nil。
    public var imagePath: String?

    public init(
        id: String,
        text: String,
        systemImage: String,
        level: StatusLevel = .quiet,
        readings: [ToolReading] = [],
        samples: [Double] = [],
        indicator: String = "",
        indicatorLabel: String = "",
        figures: [StatusFigure] = [],
        alertOnly: Bool = false,
        detail: String = "",
        imagePath: String? = nil
    ) {
        self.id = id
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

    private enum CodingKeys: String, CodingKey {
        case id
        case text
        case indicator
        case indicatorLabel
        case systemImage
        case level
        case readings
        case samples
        case figures
        case alertOnly
        case detail
        case imagePath
    }

    /// 旧帧只有 `isWarning`。真当作告警，假当作静默。有 `level` 时以它为准。
    private enum DeprecatedCodingKeys: String, CodingKey {
        case isWarning
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let deprecated = try decoder.container(keyedBy: DeprecatedCodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        indicator = try container.decodeIfPresent(String.self, forKey: .indicator) ?? ""
        indicatorLabel = try container.decodeIfPresent(String.self, forKey: .indicatorLabel) ?? ""
        systemImage = try container.decode(String.self, forKey: .systemImage)
        readings = try container.decodeIfPresent([ToolReading].self, forKey: .readings) ?? []
        samples = try container.decodeIfPresent([Double].self, forKey: .samples) ?? []
        figures = try container.decodeIfPresent([StatusFigure].self, forKey: .figures) ?? []
        alertOnly = try container.decodeIfPresent(Bool.self, forKey: .alertOnly) ?? false
        detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
        imagePath = try container.decodeIfPresent(String.self, forKey: .imagePath)
        let legacyWarning = try deprecated.decodeIfPresent(Bool.self, forKey: .isWarning)
        if let level = try container.decodeIfPresent(StatusLevel.self, forKey: .level) {
            self.level = level
        } else {
            self.level = (legacyWarning ?? false) ? .warning : .quiet
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encode(indicator, forKey: .indicator)
        if !indicatorLabel.isEmpty {
            try container.encode(indicatorLabel, forKey: .indicatorLabel)
        }
        try container.encode(systemImage, forKey: .systemImage)
        try container.encode(level, forKey: .level)
        try container.encode(readings, forKey: .readings)
        try container.encode(samples, forKey: .samples)
        try container.encode(figures, forKey: .figures)
        try container.encode(alertOnly, forKey: .alertOnly)
        try container.encode(detail, forKey: .detail)
        try container.encodeIfPresent(imagePath, forKey: .imagePath)
    }
}

public struct ToolListItem: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var imagePath: String?
    /// 外壳用来画分类芯片。空字符串表示不参加分类。
    public var category: String
    /// 固定的条目排在未固定之前。外壳只按这个标记画，不自己排序。
    public var pinned: Bool
    /// 为真且面板声明了打开命令时，外壳在行内放打开按钮。外壳不自己打开地址。
    public var opens: Bool
    /// 为假时隐藏行尾删除/停止动作（例如受保护的系统进程）。缺省为真。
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

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case subtitle
        case imagePath
        case category
        case pinned
        case opens
        case deletable
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        imagePath = try container.decodeIfPresent(String.self, forKey: .imagePath)
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        opens = try container.decodeIfPresent(Bool.self, forKey: .opens) ?? false
        deletable = try container.decodeIfPresent(Bool.self, forKey: .deletable) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(subtitle, forKey: .subtitle)
        try container.encodeIfPresent(imagePath, forKey: .imagePath)
        try container.encode(category, forKey: .category)
        try container.encode(pinned, forKey: .pinned)
        try container.encode(opens, forKey: .opens)
        if !deletable {
            try container.encode(deletable, forKey: .deletable)
        }
    }
}

/// 工具声明的一项偏好。宿主按这个表画设置，值另走 preferences 帧。
public struct ToolPreferenceOption: Codable, Sendable, Equatable {
    public var value: String
    public var label: String

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

public enum ToolPreferenceField: Codable, Sendable, Equatable {
    case toggle(id: String, label: String, defaultValue: Bool)
    case stepper(id: String, label: String, min: Double, max: Double, step: Double, defaultValue: Double)
    case text(id: String, label: String, placeholder: String, defaultValue: String)
    case secure(id: String, label: String, placeholder: String)
    case picker(id: String, label: String, options: [ToolPreferenceOption], defaultValue: String)
}

public enum ToolPref: Codable, Sendable, Equatable {
    case bool(Bool)
    case number(Double)
    case text(String)
    case selection(String)
}

public enum ToolWireError: Error {
    case truncated
    case tooLarge
}

/// 长度前缀加 JSON。同一条管道上的写入要串行。
/// 剥离 ANSI CSI/OSC 转义序列与 C0/C1/行分隔控制字符；供 CLI、日志横幅与控制面共用。
public enum TerminalTextSanitizer {
    public static func sanitizeTSVField(_ text: String) -> String {
        sanitize(text, collapseNewlines: true)
    }

    public static func sanitize(_ text: String, collapseNewlines: Bool) -> String {
        let scalars = Array(text.unicodeScalars)
        var output = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar.value == 0x1B {
                if index + 1 < scalars.count && scalars[index + 1].value == 0x5B {
                    var scan = index + 2
                    var terminated = false
                    var hitBoundary = false
                    while scan < scalars.count && scan - (index + 2) < 64 {
                        let code = scalars[scan].value
                        if code == 0x0A || code == 0x0D || code == 0x1B {
                            hitBoundary = true
                            break
                        }
                        scan += 1
                        if (0x40...0x7E).contains(code) {
                            terminated = true
                            break
                        }
                    }
                    // 行尾恰好落在未闭合的 CSI 参数中时（例如按字节上限截断），整体丢弃残片避免泄漏参数文本。
                    if terminated {
                        index = scan
                    } else if !hitBoundary && scan == scalars.count {
                        index = scalars.count
                    } else {
                        index = index + 2
                    }
                    continue
                }
                if index + 1 < scalars.count && scalars[index + 1].value == 0x5D {
                    var scan = index + 2
                    var terminated = false
                    var hitBoundary = false
                    while scan < scalars.count && scan - (index + 2) < 256 {
                        let code = scalars[scan].value
                        if code == 0x0A || code == 0x0D {
                            hitBoundary = true
                            break
                        }
                        if code == 0x07 {
                            scan += 1
                            terminated = true
                            break
                        }
                        if code == 0x1B {
                            if scan + 1 < scalars.count && scalars[scan + 1].value == 0x5C {
                                scan += 2
                                terminated = true
                                break
                            }
                            if scan + 1 == scalars.count {
                                scan = scalars.count
                                terminated = true
                                break
                            }
                        }
                        scan += 1
                    }
                    // 行尾落在未闭合 OSC 或被劈开的 ST（ESC \）中时，整体丢弃残片避免泄漏 URL/标题文本。
                    if terminated {
                        index = scan
                    } else if !hitBoundary && scan == scalars.count {
                        index = scalars.count
                    } else {
                        index = index + 2
                    }
                    continue
                }
                index += 1
                continue
            }
            let value = scalar.value
            if value == 0x0A || value == 0x0D || value == 0x2028 || value == 0x2029 {
                if collapseNewlines {
                    output.append(Unicode.Scalar(0x20)!)
                } else if value == 0x0A {
                    output.append(scalar)
                }
                index += 1
                continue
            }
            if value == 0x09 {
                output.append(collapseNewlines ? Unicode.Scalar(0x20)! : scalar)
                index += 1
                continue
            }
            if value < 0x20 || (value >= 0x7F && value <= 0x9F) {
                index += 1
                continue
            }
            output.append(scalar)
            index += 1
        }
        return String(output)
    }
}

public enum ToolFraming {
    public static let maxFrameBytes = 8_000_000

    /// 编解码 4 字节大端长度前缀 JSON 帧，供管道与本地控制套接字共用。
    public static func encodePacket<T: Encodable>(_ value: T, maxBytes: Int = maxFrameBytes) throws -> Data {
        let payload = try JSONEncoder().encode(value)
        guard payload.count <= maxBytes else { throw ToolWireError.tooLarge }
        var length = UInt32(payload.count).bigEndian
        var packet = Data(bytes: &length, count: MemoryLayout<UInt32>.size)
        packet.append(payload)
        return packet
    }

    public static func decodeLengthPrefix(_ header: Data, maxBytes: Int = maxFrameBytes) throws -> Int {
        guard header.count == MemoryLayout<UInt32>.size else { throw ToolWireError.truncated }
        let length = header.withUnsafeBytes { raw in
            raw.load(as: UInt32.self).bigEndian
        }
        guard length > 0, Int(length) <= maxBytes else { throw ToolWireError.tooLarge }
        return Int(length)
    }

    public static func write(_ message: ToolEnvelope, to handle: FileHandle, lock: NSLock) throws {
        let packet = try encodePacket(message)
        lock.lock()
        defer { lock.unlock() }
        try handle.write(contentsOf: packet)
    }

    public static func read(from handle: FileHandle) throws -> ToolEnvelope? {
        let header = try handle.read(upToCount: MemoryLayout<UInt32>.size) ?? Data()
        if header.isEmpty { return nil }
        let length = try decodeLengthPrefix(header)
        var body = Data()
        while body.count < length {
            let chunk = try handle.read(upToCount: length - body.count) ?? Data()
            if chunk.isEmpty { throw ToolWireError.truncated }
            body.append(chunk)
        }
        return try JSONDecoder().decode(ToolEnvelope.self, from: body)
    }
}

/// 工具进程共用的读写端。标准输出只写帧，日志走标准错误。
public final class ToolPeer: @unchecked Sendable {
    private let input: FileHandle
    private let output: FileHandle
    private let writeLock = NSLock()

    public init(input: FileHandle, output: FileHandle) {
        self.input = input
        self.output = output
    }

    public static func stdio() -> ToolPeer {
        ToolPeer(input: .standardInput, output: .standardOutput)
    }

    @discardableResult
    public func send(_ message: ToolEnvelope) -> Bool {
        do {
            try ToolFraming.write(message, to: output, lock: writeLock)
            return true
        } catch {
            FileHandle.standardError.write(Data("[CanopyTool] send failed: \(error)\n".utf8))
            return false
        }
    }

    public func next() -> ToolEnvelope? {
        do {
            return try ToolFraming.read(from: input)
        } catch {
            FileHandle.standardError.write(Data("[CanopyTool] read failed: \(error)\n".utf8))
            return nil
        }
    }
}

/// 应用支持目录。宿主、CLI 与 MCP 共用同一控制套接字与各模块数据路径。
public enum CanopySupportPaths {
    public static func root() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("CanopyDeck", isDirectory: true)
    }

    public static func controlSocketFile() -> URL {
        root().appendingPathComponent("canopy.sock")
    }

    public static func servicesDirectory() -> URL {
        root().appendingPathComponent("Services", isDirectory: true)
    }

    public static func servicesLogsDirectory() -> URL {
        servicesDirectory().appendingPathComponent("logs", isDirectory: true)
    }

    public static func clipboardDirectory() -> URL {
        root().appendingPathComponent("Clipboard", isDirectory: true)
    }

    public static func clipboardImagesDirectory() -> URL {
        clipboardDirectory().appendingPathComponent("Images", isDirectory: true)
    }

    public static func clipboardCacheDirectory() -> URL {
        clipboardDirectory().appendingPathComponent("cache", isDirectory: true)
    }

    public static func shelfDirectory() -> URL {
        root().appendingPathComponent("Shelf", isDirectory: true)
    }

    public static func shelfTemporaryDirectory() -> URL {
        shelfDirectory().appendingPathComponent("Temporary", isDirectory: true)
    }

    /// 返回指定插件的数据目录（规范化非法路径字符，拒绝空串与路径穿越；改写字符或超长时追加 SHA-256 短摘要防碰撞）。
    public static func pluginDataDirectory(id: String) throws -> URL {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SafeFileStoreError.invalidPath(path: id, reason: "插件 ID 不能为空")
        }
        guard trimmed != ".",
              trimmed != "..",
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0") else {
            throw SafeFileStoreError.invalidPath(path: id, reason: "插件 ID 包含非法路径字符或穿越段")
        }
        var modified = false
        let normalized = String(trimmed.map { character -> Character in
            if character.isASCII && (character.isLetter || character.isNumber || character == "." || character == "_" || character == "-") {
                return character
            }
            modified = true
            return "_"
        })
        guard !normalized.isEmpty, normalized != ".", normalized != ".." else {
            throw SafeFileStoreError.invalidPath(path: id, reason: "插件 ID 规范化后无效")
        }
        let safeID: String
        if modified || trimmed.utf8.count > 120 || normalized.utf8.count > 120 {
            let digest = SHA256.hash(data: Data(trimmed.utf8))
            let hashHex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
            let prefix = String(decoding: Array(normalized.utf8.prefix(120)), as: UTF8.self)
            safeID = "\(prefix)-\(hashHex)"
        } else {
            safeID = normalized
        }
        return root()
            .appendingPathComponent("Plugins", isDirectory: true)
            .appendingPathComponent(safeID, isDirectory: true)
    }
}
