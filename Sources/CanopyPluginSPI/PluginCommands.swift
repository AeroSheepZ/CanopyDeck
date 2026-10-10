import Foundation

/// 插件命令唯一标识符
public typealias PluginCommandID = String

/// 命令结果怎么呈现。缺字段时按 `.page` 解码，与旧插件载荷兼容。
public enum PluginCommandPresentation: String, Codable, Sendable {
    /// 先展开实况，结果进入主槽返回栈
    case page
    /// 不预先展开，用一行轻提示呈现
    case toast
    /// 成功不画界面。失败仍用轻提示
    case silent
}

/// 命令执行前要宿主代取的上下文。参数键就是本枚举的 raw value。
public enum PluginCommandContext: String, Codable, Sendable {
    /// 当前 Finder 窗口的目标路径，多项以换行分隔。有选中项时是选中的文件或目录，否则是窗口正在显示的目录
    case finderTargets

    /// 访达目标读失败时，失败说明用的参数键。和路径键分开，空路径不会被当成成功。
    public static let finderTargetsMessageKey = "finderTargetsMessage"
}

/// 插件命令描述
public struct PluginCommand: Codable, Sendable, Equatable, Identifiable {
    public let id: PluginCommandID
    public let name: String
    public let iconSystemName: String
    public let description: String
    public let shortcut: String?
    public let presentation: PluginCommandPresentation
    public let contexts: [PluginCommandContext]
    
    public init(
        id: PluginCommandID,
        name: String,
        iconSystemName: String = "command",
        description: String = "",
        shortcut: String? = nil,
        presentation: PluginCommandPresentation = .page,
        contexts: [PluginCommandContext] = []
    ) {
        self.id = id
        self.name = name
        self.iconSystemName = iconSystemName
        self.description = description
        self.shortcut = shortcut
        self.presentation = presentation
        self.contexts = contexts
    }
    
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case iconSystemName
        case description
        case shortcut
        case presentation
        case contexts
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(PluginCommandID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        iconSystemName = try container.decodeIfPresent(String.self, forKey: .iconSystemName) ?? "command"
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        shortcut = try container.decodeIfPresent(String.self, forKey: .shortcut)
        // 旧载荷没有这两个键。缺键等于「当时还没这个声明」，用声明默认值，不升 API 版本。
        presentation = try container.decodeIfPresent(PluginCommandPresentation.self, forKey: .presentation) ?? .page
        contexts = try container.decodeIfPresent([PluginCommandContext].self, forKey: .contexts) ?? []
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(iconSystemName, forKey: .iconSystemName)
        try container.encode(description, forKey: .description)
        try container.encodeIfPresent(shortcut, forKey: .shortcut)
        try container.encode(presentation, forKey: .presentation)
        try container.encode(contexts, forKey: .contexts)
    }
}

/// 插件命令执行或动作交互的返回结果
public struct PluginCommandResult: Codable, Sendable, Equatable {
    public let snapshot: PluginSnapshot?
    public let message: String?
    
    public init(
        snapshot: PluginSnapshot? = nil,
        message: String? = nil
    ) {
        self.snapshot = snapshot
        self.message = message
    }
}

/// 插件交互动作事件（如表单提交、按钮点击等）
public struct PluginAction: Codable, Sendable, Equatable {
    public let actionID: String
    public let parameters: [String: String]
    
    public init(
        actionID: String,
        parameters: [String: String] = [:]
    ) {
        self.actionID = actionID
        self.parameters = parameters
    }
}

/// 插件请求宿主执行的界面级动作
public enum PluginSurfaceAction: Codable, Sendable, Equatable {
    case expand
    case collapse
    case switchCommand(PluginCommandID)
}

/// 插件日志级别
public enum PluginLogLevel: String, Codable, Sendable {
    case debug
    case info
    case warning
    case error
}

/// 插件上报给宿主的日志条目
public struct PluginLogEntry: Codable, Sendable, Equatable {
    public let level: PluginLogLevel
    public let message: String
    public let timestamp: Date
    
    public init(
        level: PluginLogLevel = .info,
        message: String,
        timestamp: Date = Date()
    ) {
        self.level = level
        self.message = message
        self.timestamp = timestamp
    }
}
