import Foundation
import CoreGraphics

/// 用户偏好设置模型（集中持久化唯一事实源）
///
/// 遵循单一真实来源（SSOT）铁律：
/// 1. 所有字段均有具名常量或明确初值作为唯一默认值，严禁散落声明；
/// 2. 可调量的默认值派生自既有具名常量，不断链、不内联魔数；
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
    /// 是否允许点击外部区域收起展开态灵动岛
    public var enableClickOutsideToCollapse: Bool
    /// 是否允许按下 Escape 键收起展开态灵动岛
    public var enableEscapeToCollapse: Bool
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
    /// 被关掉的外壳。缺省关掉刘海。已经写入的空集合仍表示都开着，解码不会把刘海补进去。
    public var disabledShellIDs: Set<String>
    /// 左耳翼和菜单栏图标要显示的状态标识。nil 表示按插件显示顺序取第一条。
    public var leadingStatusID: String?
    /// 插件显示顺序。空数组表示按安装顺序。名单里没有的插件按安装顺序接在后面。
    public var pluginOrder: [String]
    /// 插件私有偏好设置（以插件 ID 为一级键的二级命名空间，对齐 docs 6.2）
    public var pluginPreferences: [String: PluginPreferenceValues]
    /// 召唤快捷键。打开命令面板的搜索，不展开刘海。
    public var launcherShortcut: String
    /// 命令快捷键覆盖。键为 `commandShortcutKey(pluginID:commandID:)`。
    /// 缺席表示沿用插件声明；空字符串表示用户明确关掉这条快捷键。
    public var commandShortcutOverrides: [String: String]
    /// 每个插件的打开快捷键。键是插件标识。缺席表示没有。空字符串表示用户关掉了。
    public var pluginOpenShortcuts: [String: String]
    /// 不对本地助手开放的命令。空集合表示全部开放。
    public var mcpHiddenCommandIDs: Set<String>
    /// 从外部仓库装上的工具。空数组表示没有。启动时按这份记录再拉起，不重新下载。
    public var installedExternalTools: [InstalledExternalTool]
    /// 权限引导是否已经走完或跳过。缺省为假，下次打开设置仍会先进入引导。
    public var hasFinishedPermissionOnboarding: Bool
    /// 界面语言。默认跟随系统。
    public var appLanguage: AppLanguagePreference
    /// 刘海、设置窗与命令面板外观。默认跟随系统。岛中心仍用黑盖硬件，外沿跟此项。
    public var appAppearance: AppAppearancePreference
    /// 召唤快捷键的默认声明。设置页恢复默认后回到这个值
    public static let DEFAULT_LAUNCHER_SHORTCUT = "ctrl+opt+space"
    /// 平时不占 Dock。关掉这项后图标常驻。
    public static let DEFAULT_HIDE_DOCK_ICON = true
    /// 新安装和缺失该字段的旧档关掉刘海。命令面板和菜单栏仍开着。
    public static let DEFAULT_DISABLED_SHELL_IDS: Set<String> = [ShellID.notch]

    /// 命令快捷键覆盖的存储键。插件 ID 与命令 ID 都不含斜杠
    public static func commandShortcutKey(pluginID: String, commandID: String) -> String {
        "\(pluginID)/\(commandID)"
    }
    
    public init(
        hoverExpandDelayMs: Int = Int(FluidTheme.Timing.HOVER_EXPAND_DELAY * 1000),
        collapseDelayMs: Int = Int(FluidTheme.Timing.COLLAPSE_DELAY * 1000),
        launchAtLogin: Bool = false,
        hideDockIcon: Bool = DEFAULT_HIDE_DOCK_ICON,
        enableClickOutsideToCollapse: Bool = true,
        enableEscapeToCollapse: Bool = true,
        showWingContent: Bool = true,
        showLeadingWingContent: Bool = true,
        showTrailingWingContent: Bool = true,
        disabledPluginIDs: Set<String> = [],
        disabledShellIDs: Set<String> = DEFAULT_DISABLED_SHELL_IDS,
        leadingStatusID: String? = nil,
        pluginOrder: [String] = [],
        pluginPreferences: [String: PluginPreferenceValues] = [:],
        launcherShortcut: String = DEFAULT_LAUNCHER_SHORTCUT,
        commandShortcutOverrides: [String: String] = [:],
        pluginOpenShortcuts: [String: String] = [:],
        mcpHiddenCommandIDs: Set<String> = [],
        installedExternalTools: [InstalledExternalTool] = [],
        hasFinishedPermissionOnboarding: Bool = false,
        appLanguage: AppLanguagePreference = .system,
        appAppearance: AppAppearancePreference = .system
    ) {
        self.hoverExpandDelayMs = hoverExpandDelayMs
        self.collapseDelayMs = collapseDelayMs
        self.launchAtLogin = launchAtLogin
        self.hideDockIcon = hideDockIcon
        self.enableClickOutsideToCollapse = enableClickOutsideToCollapse
        self.enableEscapeToCollapse = enableEscapeToCollapse
        self.showWingContent = showWingContent
        self.showLeadingWingContent = showLeadingWingContent
        self.showTrailingWingContent = showTrailingWingContent
        self.disabledPluginIDs = disabledPluginIDs
        self.disabledShellIDs = disabledShellIDs
        self.leadingStatusID = leadingStatusID
        self.pluginOrder = pluginOrder
        self.pluginPreferences = pluginPreferences
        self.launcherShortcut = launcherShortcut
        self.commandShortcutOverrides = commandShortcutOverrides
        self.pluginOpenShortcuts = pluginOpenShortcuts
        self.mcpHiddenCommandIDs = mcpHiddenCommandIDs
        self.installedExternalTools = installedExternalTools
        self.hasFinishedPermissionOnboarding = hasFinishedPermissionOnboarding
        self.appLanguage = appLanguage
        self.appAppearance = appAppearance
    }
    
    private enum CodingKeys: String, CodingKey {
        case hoverExpandDelayMs
        case collapseDelayMs
        case launchAtLogin
        case hideDockIcon
        case enableClickOutsideToCollapse
        case enableEscapeToCollapse
        case showWingContent
        case showLeadingWingContent
        case showTrailingWingContent
        case disabledPluginIDs
        case disabledShellIDs
        case leadingStatusID
        case pluginOrder
        case pluginPreferences
        case launcherShortcut
        case commandShortcutOverrides
        case pluginOpenShortcuts
        case mcpHiddenCommandIDs
        case installedExternalTools
        case hasFinishedPermissionOnboarding
        case appLanguage
        case appAppearance
    }
    
    /// 已废弃字段登记：仅供历史持久化载荷识别，解码时显式读取并丢弃，不参与任何运行时语义
    ///
    /// - `enableHoverToExpand`（碰顶自动展开）于唤出/收起交互模型改造中移除。
    /// - `isMotionReduced`（降低动效）于动画治理中移除——宿主动画曲线本就收敛于具名常量且足够轻，
    ///   单一开关造成「开则全瞬切、关则全弹簧」的粗暴二分，删去后动画语义更简单确定。
    /// - `enableExternalHotZone`、`externalHotZoneSpan`、`externalHotZoneDepth` 于岛只保留物理刘海屏时移除。
    ///   平直屏不再建岛，这三项不再参与运行时判定。
    /// - `trailingStatusID` 于右耳翼改为按 `StatusLevel` 提醒时移除。右耳翼不再由用户指定一条状态。
    ///
    /// 旧载荷中的上述字段在此**显式登记为已废弃并忽略**：既不留无出处的字段，
    /// 也不因它们影响其余偏好的解码。
    private enum DeprecatedCodingKeys: String, CodingKey {
        case enableHoverToExpand
        case isMotionReduced
        case launcherResidentPluginIDs
        case enableExternalHotZone
        case externalHotZoneSpan
        case externalHotZoneDepth
        case trailingStatusID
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
        self.enableClickOutsideToCollapse = try container.decodeIfPresent(Bool.self, forKey: .enableClickOutsideToCollapse) ?? defaults.enableClickOutsideToCollapse
        self.enableEscapeToCollapse = try container.decodeIfPresent(Bool.self, forKey: .enableEscapeToCollapse) ?? defaults.enableEscapeToCollapse
        self.showWingContent = try container.decodeIfPresent(Bool.self, forKey: .showWingContent) ?? defaults.showWingContent
        self.showLeadingWingContent = try container.decodeIfPresent(Bool.self, forKey: .showLeadingWingContent) ?? defaults.showLeadingWingContent
        self.showTrailingWingContent = try container.decodeIfPresent(Bool.self, forKey: .showTrailingWingContent) ?? defaults.showTrailingWingContent
        self.disabledPluginIDs = try container.decodeIfPresent(Set<String>.self, forKey: .disabledPluginIDs) ?? defaults.disabledPluginIDs
        self.disabledShellIDs = try container.decodeIfPresent(Set<String>.self, forKey: .disabledShellIDs) ?? defaults.disabledShellIDs
        self.leadingStatusID = try container.decodeIfPresent(String.self, forKey: .leadingStatusID)
        self.pluginOrder = try container.decodeIfPresent([String].self, forKey: .pluginOrder) ?? defaults.pluginOrder
        self.pluginPreferences = try container.decodeIfPresent([String: PluginPreferenceValues].self, forKey: .pluginPreferences) ?? defaults.pluginPreferences
        self.launcherShortcut = try container.decodeIfPresent(String.self, forKey: .launcherShortcut) ?? defaults.launcherShortcut
        self.commandShortcutOverrides = try container.decodeIfPresent([String: String].self, forKey: .commandShortcutOverrides) ?? defaults.commandShortcutOverrides
        self.pluginOpenShortcuts = try container.decodeIfPresent([String: String].self, forKey: .pluginOpenShortcuts) ?? defaults.pluginOpenShortcuts
        self.mcpHiddenCommandIDs = try container.decodeIfPresent(Set<String>.self, forKey: .mcpHiddenCommandIDs) ?? defaults.mcpHiddenCommandIDs
        self.installedExternalTools = try container.decodeIfPresent([InstalledExternalTool].self, forKey: .installedExternalTools) ?? defaults.installedExternalTools
        self.hasFinishedPermissionOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasFinishedPermissionOnboarding) ?? defaults.hasFinishedPermissionOnboarding
        self.appLanguage = try container.decodeIfPresent(AppLanguagePreference.self, forKey: .appLanguage) ?? defaults.appLanguage
        self.appAppearance = try container.decodeIfPresent(AppAppearancePreference.self, forKey: .appAppearance) ?? defaults.appAppearance

        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableHoverToExpand)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .isMotionReduced)
        _ = try deprecated.decodeIfPresent(Set<String>.self, forKey: .launcherResidentPluginIDs)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableExternalHotZone)
        _ = try deprecated.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneSpan)
        _ = try deprecated.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneDepth)
        _ = try deprecated.decodeIfPresent(String.self, forKey: .trailingStatusID)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hoverExpandDelayMs, forKey: .hoverExpandDelayMs)
        try container.encode(collapseDelayMs, forKey: .collapseDelayMs)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(hideDockIcon, forKey: .hideDockIcon)
        try container.encode(enableClickOutsideToCollapse, forKey: .enableClickOutsideToCollapse)
        try container.encode(enableEscapeToCollapse, forKey: .enableEscapeToCollapse)
        try container.encode(showWingContent, forKey: .showWingContent)
        try container.encode(showLeadingWingContent, forKey: .showLeadingWingContent)
        try container.encode(showTrailingWingContent, forKey: .showTrailingWingContent)
        try container.encode(disabledPluginIDs, forKey: .disabledPluginIDs)
        try container.encode(disabledShellIDs, forKey: .disabledShellIDs)
        try container.encodeIfPresent(leadingStatusID, forKey: .leadingStatusID)
        try container.encode(pluginOrder, forKey: .pluginOrder)
        try container.encode(pluginPreferences, forKey: .pluginPreferences)
        try container.encode(launcherShortcut, forKey: .launcherShortcut)
        try container.encode(commandShortcutOverrides, forKey: .commandShortcutOverrides)
        try container.encode(pluginOpenShortcuts, forKey: .pluginOpenShortcuts)
        try container.encode(mcpHiddenCommandIDs, forKey: .mcpHiddenCommandIDs)
        try container.encode(installedExternalTools, forKey: .installedExternalTools)
        try container.encode(hasFinishedPermissionOnboarding, forKey: .hasFinishedPermissionOnboarding)
        try container.encode(appLanguage, forKey: .appLanguage)
        try container.encode(appAppearance, forKey: .appAppearance)
    }
}
