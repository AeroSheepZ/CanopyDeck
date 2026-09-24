import Foundation

/// 常驻指示层优先级或重要性档位
public enum PluginIndicatorLevel: String, Codable, Sendable {
    case normal
    case prominent
    case critical
}

/// 插件常驻指示层静态描述（握手时声明于 PluginDescriptor）
public struct PluginIndicatorSpec: Codable, Sendable, Equatable {
    public let defaultIconSystemName: String
    public let level: PluginIndicatorLevel
    
    public init(
        defaultIconSystemName: String = "circle.fill",
        level: PluginIndicatorLevel = .normal
    ) {
        self.defaultIconSystemName = defaultIconSystemName
        self.level = level
    }
}

/// 插件指示器当前动态内容（经快照下发于 PluginSnapshot，nil 表示隐藏）
public struct PluginIndicatorContent: Codable, Sendable, Equatable {
    public let text: String?
    public let iconSystemName: String?
    public let value: Double?
    
    public init(
        text: String? = nil,
        iconSystemName: String? = nil,
        value: Double? = nil
    ) {
        self.text = text
        self.iconSystemName = iconSystemName
        self.value = value
    }
}
