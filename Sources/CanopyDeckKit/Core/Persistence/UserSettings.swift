import Foundation
import CoreGraphics

/// 用户偏好设置模型（集中持久化唯一事实源）
///
/// 遵循单一真实来源（SSOT）铁律：
/// 1. 所有字段均有具名常量或明确初值作为唯一默认值，严禁散落声明；
/// 2. 外接平直屏参数（如受限唤出区水平跨度）单一来源自 `NotchGeometry`，不断链、不内联魔数；
/// 3. 新增可配置项必须在此集中声明，并在 `SettingsLimits` 中配套界限约束。
public struct UserSettings: Codable, Sendable, Equatable {
    /// 碰顶悬停展开延迟（毫秒）
    public var hoverExpandDelayMs: Int
    /// 光标离开收起延迟（毫秒）
    public var collapseDelayMs: Int
    /// 登录时自动启动
    public var launchAtLogin: Bool
    /// 是否隐藏 Dock 图标。设置窗口打开期间仍会暂时显示，以便顶部菜单属于本应用。
    public var hideDockIcon: Bool
    /// 外接平直屏是否启用中央受限唤出区
    public var enableExternalHotZone: Bool
    /// 是否允许点击外部区域收起展开态灵动岛
    public var enableClickOutsideToCollapse: Bool
    /// 是否允许按下 Escape 键收起展开态灵动岛
    public var enableEscapeToCollapse: Bool
    /// 外接平直屏中央受限唤出区的水平跨度（默认值派生自 NotchGeometry 常量，单一来源不断链）
    public var externalHotZoneSpan: CGFloat
    /// 外接平直屏中央受限唤出区的垂直深度，即「热区高度」
    ///
    /// 平直屏无物理刘海，默认值对标**内建屏估算物理刘海高**（派生自
    /// `NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_HEIGHT`，单一来源不断链），
    /// 而非菜单栏默认高度——热区高度须与紧凑态胶囊的「刘海高」语义一致。
    public var externalHotZoneDepth: CGFloat
    /// 紧凑态是否允许左右耳翼展示内容（总开关）
    ///
    /// 展示判定仍是总开关 && 该侧子开关 && 该侧存在紧凑内容（`IslandSurface.compactWingVisibility(settings:)`）。
    public var showWingContent: Bool
    /// 紧凑态左侧耳翼是否允许展示内容（子开关）
    ///
    /// 总开关关闭时一并失效；开启时仅当左侧存在紧凑内容才延伸耳翼，无内容自动收拢。
    public var showLeadingWingContent: Bool
    /// 紧凑态右侧耳翼是否允许展示内容（子开关）
    ///
    /// 总开关关闭时一并失效；开启时仅当右侧存在紧凑内容才延伸耳翼，无内容自动收拢。
    public var showTrailingWingContent: Bool
    /// 已被用户停用的插件 ID 集合
    public var disabledPluginIDs: Set<String>
    /// 被关掉的外壳。空集合表示刘海、菜单栏、命令面板都开着。
    public var disabledShellIDs: Set<String>
    /// 左耳翼要显示的状态标识。nil 表示按登记顺序取第一条。
    public var leadingStatusID: String?
    /// 右耳翼要显示的状态标识。nil 表示按登记顺序取第二条。
    public var trailingStatusID: String?
    /// 插件私有偏好设置（以插件 ID 为一级键的二级命名空间，对齐 docs 6.2）
    public var pluginPreferences: [String: PluginPreferenceValues]
    /// 启动器全局快捷键。默认值是 `DEFAULT_LAUNCHER_SHORTCUT`，设置页可以改
    public var launcherShortcut: String
    /// 命令快捷键覆盖。键为 `commandShortcutKey(pluginID:commandID:)`，缺席表示沿用插件声明
    public var commandShortcutOverrides: [String: String]
    /// 不对本地助手开放的命令。空集合表示全部开放。
    public var mcpHiddenCommandIDs: Set<String>
    /// 命令面板快捷键的默认声明。设置页清空覆盖后回到这个值
    public static let DEFAULT_LAUNCHER_SHORTCUT = "ctrl+opt+space"
    /// 平时不占 Dock。关掉这项后图标常驻。
    public static let DEFAULT_HIDE_DOCK_ICON = true

    /// 命令快捷键覆盖的存储键。插件 ID 与命令 ID 都不含斜杠
    public static func commandShortcutKey(pluginID: String, commandID: String) -> String {
        "\(pluginID)/\(commandID)"
    }
    
    public init(
        hoverExpandDelayMs: Int = Int(FluidTheme.Timing.HOVER_EXPAND_DELAY * 1000),
        collapseDelayMs: Int = Int(FluidTheme.Timing.COLLAPSE_DELAY * 1000),
        launchAtLogin: Bool = false,
        hideDockIcon: Bool = DEFAULT_HIDE_DOCK_ICON,
        enableExternalHotZone: Bool = true,
        enableClickOutsideToCollapse: Bool = true,
        enableEscapeToCollapse: Bool = true,
        externalHotZoneSpan: CGFloat = NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN,
        externalHotZoneDepth: CGFloat = NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_HEIGHT,
        showWingContent: Bool = true,
        showLeadingWingContent: Bool = true,
        showTrailingWingContent: Bool = true,
        disabledPluginIDs: Set<String> = [],
        disabledShellIDs: Set<String> = [],
        leadingStatusID: String? = nil,
        trailingStatusID: String? = nil,
        pluginPreferences: [String: PluginPreferenceValues] = [:],
        launcherShortcut: String = DEFAULT_LAUNCHER_SHORTCUT,
        commandShortcutOverrides: [String: String] = [:],
        mcpHiddenCommandIDs: Set<String> = []
    ) {
        self.hoverExpandDelayMs = hoverExpandDelayMs
        self.collapseDelayMs = collapseDelayMs
        self.launchAtLogin = launchAtLogin
        self.hideDockIcon = hideDockIcon
        self.enableExternalHotZone = enableExternalHotZone
        self.enableClickOutsideToCollapse = enableClickOutsideToCollapse
        self.enableEscapeToCollapse = enableEscapeToCollapse
        self.externalHotZoneSpan = externalHotZoneSpan
        self.externalHotZoneDepth = externalHotZoneDepth
        self.showWingContent = showWingContent
        self.showLeadingWingContent = showLeadingWingContent
        self.showTrailingWingContent = showTrailingWingContent
        self.disabledPluginIDs = disabledPluginIDs
        self.disabledShellIDs = disabledShellIDs
        self.leadingStatusID = leadingStatusID
        self.trailingStatusID = trailingStatusID
        self.pluginPreferences = pluginPreferences
        self.launcherShortcut = launcherShortcut
        self.commandShortcutOverrides = commandShortcutOverrides
        self.mcpHiddenCommandIDs = mcpHiddenCommandIDs
    }
    
    private enum CodingKeys: String, CodingKey {
        case hoverExpandDelayMs
        case collapseDelayMs
        case launchAtLogin
        case hideDockIcon
        case enableExternalHotZone
        case enableClickOutsideToCollapse
        case enableEscapeToCollapse
        case externalHotZoneSpan
        case externalHotZoneDepth
        case showWingContent
        case showLeadingWingContent
        case showTrailingWingContent
        case disabledPluginIDs
        case disabledShellIDs
        case leadingStatusID
        case trailingStatusID
        case pluginPreferences
        case launcherShortcut
        case commandShortcutOverrides
        case mcpHiddenCommandIDs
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
        case launcherResidentPluginIDs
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
        self.hideDockIcon = try container.decodeIfPresent(Bool.self, forKey: .hideDockIcon) ?? defaults.hideDockIcon
        self.enableExternalHotZone = try container.decodeIfPresent(Bool.self, forKey: .enableExternalHotZone) ?? defaults.enableExternalHotZone
        self.enableClickOutsideToCollapse = try container.decodeIfPresent(Bool.self, forKey: .enableClickOutsideToCollapse) ?? defaults.enableClickOutsideToCollapse
        self.enableEscapeToCollapse = try container.decodeIfPresent(Bool.self, forKey: .enableEscapeToCollapse) ?? defaults.enableEscapeToCollapse
        self.externalHotZoneSpan = try container.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneSpan) ?? defaults.externalHotZoneSpan
        self.externalHotZoneDepth = try container.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneDepth) ?? defaults.externalHotZoneDepth
        self.showWingContent = try container.decodeIfPresent(Bool.self, forKey: .showWingContent) ?? defaults.showWingContent
        self.showLeadingWingContent = try container.decodeIfPresent(Bool.self, forKey: .showLeadingWingContent) ?? defaults.showLeadingWingContent
        self.showTrailingWingContent = try container.decodeIfPresent(Bool.self, forKey: .showTrailingWingContent) ?? defaults.showTrailingWingContent
        self.disabledPluginIDs = try container.decodeIfPresent(Set<String>.self, forKey: .disabledPluginIDs) ?? defaults.disabledPluginIDs
        self.disabledShellIDs = try container.decodeIfPresent(Set<String>.self, forKey: .disabledShellIDs) ?? defaults.disabledShellIDs
        self.leadingStatusID = try container.decodeIfPresent(String.self, forKey: .leadingStatusID)
        self.trailingStatusID = try container.decodeIfPresent(String.self, forKey: .trailingStatusID)
        self.pluginPreferences = try container.decodeIfPresent([String: PluginPreferenceValues].self, forKey: .pluginPreferences) ?? defaults.pluginPreferences
        self.launcherShortcut = try container.decodeIfPresent(String.self, forKey: .launcherShortcut) ?? defaults.launcherShortcut
        self.commandShortcutOverrides = try container.decodeIfPresent([String: String].self, forKey: .commandShortcutOverrides) ?? defaults.commandShortcutOverrides
        self.mcpHiddenCommandIDs = try container.decodeIfPresent(Set<String>.self, forKey: .mcpHiddenCommandIDs) ?? defaults.mcpHiddenCommandIDs

        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableHoverToExpand)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .isMotionReduced)
        _ = try deprecated.decodeIfPresent(Set<String>.self, forKey: .launcherResidentPluginIDs)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hoverExpandDelayMs, forKey: .hoverExpandDelayMs)
        try container.encode(collapseDelayMs, forKey: .collapseDelayMs)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(hideDockIcon, forKey: .hideDockIcon)
        try container.encode(enableExternalHotZone, forKey: .enableExternalHotZone)
        try container.encode(enableClickOutsideToCollapse, forKey: .enableClickOutsideToCollapse)
        try container.encode(enableEscapeToCollapse, forKey: .enableEscapeToCollapse)
        try container.encode(externalHotZoneSpan, forKey: .externalHotZoneSpan)
        try container.encode(externalHotZoneDepth, forKey: .externalHotZoneDepth)
        try container.encode(showWingContent, forKey: .showWingContent)
        try container.encode(showLeadingWingContent, forKey: .showLeadingWingContent)
        try container.encode(showTrailingWingContent, forKey: .showTrailingWingContent)
        try container.encode(disabledPluginIDs, forKey: .disabledPluginIDs)
        try container.encode(disabledShellIDs, forKey: .disabledShellIDs)
        try container.encodeIfPresent(leadingStatusID, forKey: .leadingStatusID)
        try container.encodeIfPresent(trailingStatusID, forKey: .trailingStatusID)
        try container.encode(pluginPreferences, forKey: .pluginPreferences)
        try container.encode(launcherShortcut, forKey: .launcherShortcut)
        try container.encode(commandShortcutOverrides, forKey: .commandShortcutOverrides)
        try container.encode(mcpHiddenCommandIDs, forKey: .mcpHiddenCommandIDs)
    }
}
