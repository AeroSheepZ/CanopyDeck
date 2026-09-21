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
    /// 光标碰触屏幕顶边缘时是否自动展开（关闭后仅保留点击胶囊与托盘菜单唤出通路）
    public var enableHoverToExpand: Bool
    /// 外接平直屏中央受限热区的水平跨度（默认值派生自 NotchGeometry 常量，单一来源不断链）
    public var externalHotZoneSpan: CGFloat
    /// 是否降低动效（跳过弹簧形变过渡，尺寸切换改为瞬时生效）
    public var isMotionReduced: Bool
    /// 紧凑态是否在左右耳翼展示插件内容
    public var showWingContent: Bool
    /// 已被用户停用的插件 ID 集合（参与插件激活仲裁过滤）
    public var disabledPluginIDs: Set<String>
    
    public init(
        hoverExpandDelayMs: Int = Int(FluidTheme.Timing.HOVER_EXPAND_DELAY * 1000),
        collapseDelayMs: Int = Int(FluidTheme.Timing.COLLAPSE_DELAY * 1000),
        launchAtLogin: Bool = false,
        enableExternalHotZone: Bool = true,
        enableHoverToExpand: Bool = true,
        externalHotZoneSpan: CGFloat = NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN,
        isMotionReduced: Bool = false,
        showWingContent: Bool = true,
        disabledPluginIDs: Set<String> = []
    ) {
        self.hoverExpandDelayMs = hoverExpandDelayMs
        self.collapseDelayMs = collapseDelayMs
        self.launchAtLogin = launchAtLogin
        self.enableExternalHotZone = enableExternalHotZone
        self.enableHoverToExpand = enableHoverToExpand
        self.externalHotZoneSpan = externalHotZoneSpan
        self.isMotionReduced = isMotionReduced
        self.showWingContent = showWingContent
        self.disabledPluginIDs = disabledPluginIDs
    }
    
    private enum CodingKeys: String, CodingKey {
        case hoverExpandDelayMs
        case collapseDelayMs
        case launchAtLogin
        case enableExternalHotZone
        case enableHoverToExpand
        case externalHotZoneSpan
        case isMotionReduced
        case showWingContent
        case disabledPluginIDs
    }
    
    /// 逐字段容错解码：设置 schema 演进后，旧版本持久化 JSON 中缺失的新字段回落至各自默认值，
    /// 避免整份偏好因单个字段缺失而解码失败被静默清空
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = UserSettings()
        
        self.hoverExpandDelayMs = try container.decodeIfPresent(Int.self, forKey: .hoverExpandDelayMs) ?? defaults.hoverExpandDelayMs
        self.collapseDelayMs = try container.decodeIfPresent(Int.self, forKey: .collapseDelayMs) ?? defaults.collapseDelayMs
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        self.enableExternalHotZone = try container.decodeIfPresent(Bool.self, forKey: .enableExternalHotZone) ?? defaults.enableExternalHotZone
        self.enableHoverToExpand = try container.decodeIfPresent(Bool.self, forKey: .enableHoverToExpand) ?? defaults.enableHoverToExpand
        self.externalHotZoneSpan = try container.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneSpan) ?? defaults.externalHotZoneSpan
        self.isMotionReduced = try container.decodeIfPresent(Bool.self, forKey: .isMotionReduced) ?? defaults.isMotionReduced
        self.showWingContent = try container.decodeIfPresent(Bool.self, forKey: .showWingContent) ?? defaults.showWingContent
        self.disabledPluginIDs = try container.decodeIfPresent(Set<String>.self, forKey: .disabledPluginIDs) ?? defaults.disabledPluginIDs
    }
}
