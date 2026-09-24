import Foundation

/// 插件命令唯一标识符
public typealias PluginCommandID = String

/// 插件命令描述
public struct PluginCommand: Codable, Sendable, Equatable, Identifiable {
    public let id: PluginCommandID
    public let name: String
    public let iconSystemName: String
    public let description: String
    public let shortcut: String?
    
    public init(
        id: PluginCommandID,
        name: String,
        iconSystemName: String = "command",
        description: String = "",
        shortcut: String? = nil
    ) {
        self.id = id
        self.name = name
        self.iconSystemName = iconSystemName
        self.description = description
        self.shortcut = shortcut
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
