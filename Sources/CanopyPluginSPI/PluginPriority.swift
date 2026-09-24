import Foundation

/// 插件优先级枚举（数值越大优先级越高）
public enum PluginPriority: Int, Comparable, Codable, Sendable {
    /// 被动状态指示器（如系统网速、时钟）
    case passiveStatus = 100
    /// 实时上下文媒体（如正在播放的音乐/播客）
    case contextualMedia = 200
    /// 物理高频交互（如拖放暂存、来电等）
    case physicalInteraction = 300
    
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
