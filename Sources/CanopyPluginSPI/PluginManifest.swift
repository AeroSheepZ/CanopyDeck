import Foundation

/// 插件元数据描述
public struct PluginManifest: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let description: String
    public let iconSystemName: String
    public let priority: PluginPriority
    
    public init(
        id: String,
        name: String,
        description: String = "",
        iconSystemName: String = "cube.fill",
        priority: PluginPriority = .passiveStatus
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.iconSystemName = iconSystemName
        self.priority = priority
    }
}
