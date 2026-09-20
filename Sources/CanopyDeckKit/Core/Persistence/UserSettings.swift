import Foundation

/// CanopyDeck 核心用户偏好设置模型
public struct UserSettings: Codable, Sendable, Equatable {
    /// 鼠标移入热区防抖展开延迟（毫秒）
    public var hoverExpandDelayMs: Int
    /// 鼠标离开灵动岛收起宽限缓冲（毫秒）
    public var collapseDelayMs: Int
    /// 是否在登录时启动
    public var launchAtLogin: Bool
    /// 外接平直屏是否启用顶部热区唤出
    public var enableExternalHotZone: Bool
    
    public init(
        hoverExpandDelayMs: Int = Int(FluidTheme.Timing.HOVER_EXPAND_DELAY * 1000),
        collapseDelayMs: Int = Int(FluidTheme.Timing.COLLAPSE_DELAY * 1000),
        launchAtLogin: Bool = false,
        enableExternalHotZone: Bool = true
    ) {
        self.hoverExpandDelayMs = hoverExpandDelayMs
        self.collapseDelayMs = collapseDelayMs
        self.launchAtLogin = launchAtLogin
        self.enableExternalHotZone = enableExternalHotZone
    }
}
