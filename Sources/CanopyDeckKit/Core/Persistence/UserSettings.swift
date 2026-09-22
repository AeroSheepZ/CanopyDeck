import Foundation

/// CanopyDeck 核心用户偏好设置模型
public struct UserSettings: Codable, Sendable, Equatable {
    /// 鼠标移入热区防抖展开延迟（毫秒）
    public var hoverExpandDelayMs: Int
    /// 鼠标离开灵动岛收起宽限缓冲（毫秒）
    public var collapseDelayMs: Int
    /// 是否在登录时启动
    public var launchAtLogin: Bool
    /// 外接平直屏是否启用顶部唤出区
    ///
    /// 平直屏唤出区的唯一开关。剪切掉「碰顶自动展开」总开关后，本项即该屏**全部**唤出通路的总闸：
    /// 开启时把鼠标移到该屏顶部中央即可唤出（见 AGENTS.md 3.2 I1），关闭时该屏不响应顶部唤出。
    /// 严禁再拆出一个「只关悬停不关区域」的独立开关——那正是「区域开着却毫无反应」的砖化组合。
    public var enableExternalHotZone: Bool
    /// 展开态是否允许点击岛体外任意位置收起（D3；只收起、不吞事件，点击照常下达给底层应用）
    public var enableClickOutsideToCollapse: Bool
    /// 展开态是否允许按 Esc 收起（D4）
    public var enableEscapeToCollapse: Bool
    /// 外接平直屏中央受限唤出区的水平跨度（默认值派生自 NotchGeometry 常量，单一来源不断链）
    public var externalHotZoneSpan: CGFloat
    /// 外接平直屏中央受限唤出区的垂直深度，即「热区高度」
    ///
    /// 平直屏无物理刘海，默认值对标**内建屏估算物理刘海高**（派生自
    /// `NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_HEIGHT`，单一来源不断链），
    /// 而非菜单栏默认高度——热区高度须与紧凑态胶囊的「刘海高」语义一致。
    public var externalHotZoneDepth: CGFloat
    /// 紧凑态是否在左右耳翼展示插件内容
    ///
    /// 耳翼是紧凑态插件内容的**唯一**落点：关闭后耳翼没有任何存在理由，紧凑胶囊须整体收拢至物理刘海宽度
    /// （与物理刘海全等宽，而非仅隐藏内容、把空耳翼留在屏上）。几何后果统一由 `IslandLayoutEngine.layout`
    /// 的 `showsWingContent` 入参裁决，本字段只是其唯一来源。
    public var showWingContent: Bool
    /// 已被用户停用的插件 ID 集合（参与插件激活仲裁过滤）
    public var disabledPluginIDs: Set<String>
    
    public init(
        hoverExpandDelayMs: Int = Int(FluidTheme.Timing.HOVER_EXPAND_DELAY * 1000),
        collapseDelayMs: Int = Int(FluidTheme.Timing.COLLAPSE_DELAY * 1000),
        launchAtLogin: Bool = false,
        enableExternalHotZone: Bool = true,
        enableClickOutsideToCollapse: Bool = true,
        enableEscapeToCollapse: Bool = true,
        externalHotZoneSpan: CGFloat = NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN,
        externalHotZoneDepth: CGFloat = NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_HEIGHT,
        showWingContent: Bool = true,
        disabledPluginIDs: Set<String> = []
    ) {
        self.hoverExpandDelayMs = hoverExpandDelayMs
        self.collapseDelayMs = collapseDelayMs
        self.launchAtLogin = launchAtLogin
        self.enableExternalHotZone = enableExternalHotZone
        self.enableClickOutsideToCollapse = enableClickOutsideToCollapse
        self.enableEscapeToCollapse = enableEscapeToCollapse
        self.externalHotZoneSpan = externalHotZoneSpan
        self.externalHotZoneDepth = externalHotZoneDepth
        self.showWingContent = showWingContent
        self.disabledPluginIDs = disabledPluginIDs
    }
    
    private enum CodingKeys: String, CodingKey {
        case hoverExpandDelayMs
        case collapseDelayMs
        case launchAtLogin
        case enableExternalHotZone
        case enableClickOutsideToCollapse
        case enableEscapeToCollapse
        case externalHotZoneSpan
        case externalHotZoneDepth
        case showWingContent
        case disabledPluginIDs
    }
    
    /// 已废弃字段登记：仅供历史持久化载荷识别，解码时显式读取并丢弃，不参与任何运行时语义
    ///
    /// - `enableHoverToExpand`（碰顶自动展开）于唤出/收起交互模型改造中移除——它既不是必要通路，
    ///   关闭后还会让「悬停唤出」这条唯一常规通路失效（见 AGENTS.md 3.2 I1）。
    /// - `isMotionReduced`（降低动效）于动画治理中移除——宿主动画曲线本就收敛于具名常量且足够轻，
    ///   单一开关造成「开则全瞬切、关则全弹簧」的粗暴二分，删去后动画语义更简单确定。
    ///
    /// 旧载荷中的上述字段在此**显式登记为已废弃并忽略**：既不留无出处的字段，
    /// 也不因它们影响其余偏好的解码。
    private enum DeprecatedCodingKeys: String, CodingKey {
        case enableHoverToExpand
        case isMotionReduced
    }
    
    /// 逐字段容错解码：设置 schema 演进后，旧版本持久化 JSON 中缺失的新字段回落至各自默认值，
    /// 避免整份偏好因单个字段缺失而解码失败被静默清空
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let deprecated = try decoder.container(keyedBy: DeprecatedCodingKeys.self)
        let defaults = UserSettings()
        
        self.hoverExpandDelayMs = try container.decodeIfPresent(Int.self, forKey: .hoverExpandDelayMs) ?? defaults.hoverExpandDelayMs
        self.collapseDelayMs = try container.decodeIfPresent(Int.self, forKey: .collapseDelayMs) ?? defaults.collapseDelayMs
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        self.enableExternalHotZone = try container.decodeIfPresent(Bool.self, forKey: .enableExternalHotZone) ?? defaults.enableExternalHotZone
        self.enableClickOutsideToCollapse = try container.decodeIfPresent(Bool.self, forKey: .enableClickOutsideToCollapse) ?? defaults.enableClickOutsideToCollapse
        self.enableEscapeToCollapse = try container.decodeIfPresent(Bool.self, forKey: .enableEscapeToCollapse) ?? defaults.enableEscapeToCollapse
        self.externalHotZoneSpan = try container.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneSpan) ?? defaults.externalHotZoneSpan
        self.externalHotZoneDepth = try container.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneDepth) ?? defaults.externalHotZoneDepth
        self.showWingContent = try container.decodeIfPresent(Bool.self, forKey: .showWingContent) ?? defaults.showWingContent
        self.disabledPluginIDs = try container.decodeIfPresent(Set<String>.self, forKey: .disabledPluginIDs) ?? defaults.disabledPluginIDs
        
        // 已废弃字段的唯一消费者：显式声明「历史上存在该字段且此处有意忽略」
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableHoverToExpand)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .isMotionReduced)
    }
}
