import Foundation

/// 插件状态快照：动态内容的唯一通道（插件 → 宿主，经 PluginHost.publish）
///
/// 遵循单一事实纪律：
/// - 严禁包含 `isEngaged`（仅限经由 `update(engaged:)` 专用通道上报，决策 Q4）
/// - 严禁包含画幅尺寸（仅限经由 `descriptor.preferredExpandedSize` 静态声明，v1）
public struct PluginSnapshot: Codable, Sendable, Equatable {
    public let indicatorContent: PluginIndicatorContent?
    public let mainContent: PluginContent
    /// 启动器搜索框下方的摘要。没有声明常驻、或用户没把它选进常驻名单时，宿主不画。
    public let launcherContent: PluginContent?
    
    public init(
        indicatorContent: PluginIndicatorContent? = nil,
        mainContent: PluginContent,
        launcherContent: PluginContent? = nil
    ) {
        self.indicatorContent = indicatorContent
        self.mainContent = mainContent
        self.launcherContent = launcherContent
    }
}
