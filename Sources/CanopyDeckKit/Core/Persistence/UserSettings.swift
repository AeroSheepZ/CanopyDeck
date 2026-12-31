import CanopyToolWire
import CoreGraphics
import Foundation

/// 用户偏好设置模型（集中持久化唯一事实源）
public struct UserSettings: Codable, Sendable, Equatable {
    /// 登录时自动启动
    public var launchAtLogin: Bool
    /// 是否隐藏 Dock 图标。设置窗口打开期间仍会暂时显示，以便顶部菜单属于本应用。
    public var hideDockIcon: Bool
    /// 菜单栏状态项显示样式：默认同时展示品牌图标与短指标，空闲时自动退回仅图标。
    public var menuBarDisplayStyle: MenuBarDisplayStyle
    /// 已被用户停用的工具或服务 ID 集合
    public var disabledPluginIDs: Set<String>
    /// 菜单栏图标旁要显示的状态标识。nil 表示按工具顺序取第一条可作指标的状态。
    public var leadingStatusID: String?
    /// 工具显示顺序。空数组表示按安装顺序。名单里没有的工具按安装顺序接在后面。
    public var pluginOrder: [String]
    /// 工具私有偏好设置（以工具 ID 为一级键的二级命名空间）
    public var pluginPreferences: [String: PluginPreferenceValues]
    /// 命令快捷键覆盖。键为 `commandShortcutKey(pluginID:commandID:)`。
    /// 缺席表示沿用工具声明；空字符串表示用户明确关掉这条快捷键。
    public var commandShortcutOverrides: [String: String]
    /// 每个工具的打开快捷键。键是工具标识。缺席表示没有。空字符串表示用户关掉了。
    public var pluginOpenShortcuts: [String: String]
    /// 不对本机助手（CLI / MCP）开放的命令。空集合表示普通命令全部开放。
    public var assistantHiddenCommandIDs: Set<String>
    /// 需显式授权的高危命令集合（如停止监听进程）。空集合表示全部默认关闭。
    public var assistantAllowedCommandIDs: Set<String>
    /// 开发服务扫描目录。默认为空，由用户主动添加后才扫描。
    public var serviceScanDirectories: [String]
    /// 用户显式登记的自定义前台开发服务条目。默认为空。
    public var customServices: [CustomServiceSpec]
    /// 在开发服务面板中置顶的项目标识集合（`ProjectSummary.id`）。保持用户置顶顺序。
    public var pinnedProjectIDs: [String]
    /// 每个项目上次由用户启动或设为默认的脚本名（不被 AI `ensure_service` 改写）。
    public var lastScriptByProject: [String: String]
    /// 权限引导是否已经走完或跳过。
    public var hasFinishedPermissionOnboarding: Bool
    /// 界面语言。默认跟随系统。
    public var appLanguage: AppLanguagePreference
    /// 菜单栏面板与设置窗口外观。默认跟随系统。
    public var appAppearance: AppAppearancePreference

    /// 平时不占 Dock。关掉这项后图标常驻。
    public static let DEFAULT_HIDE_DOCK_ICON = true

    /// 命令快捷键覆盖的存储键。工具 ID 与命令 ID 都不含斜杠
    public static func commandShortcutKey(pluginID: String, commandID: String) -> String {
        "\(pluginID)/\(commandID)"
    }

    public init(
        launchAtLogin: Bool = false,
        hideDockIcon: Bool = DEFAULT_HIDE_DOCK_ICON,
        menuBarDisplayStyle: MenuBarDisplayStyle = .iconAndMetric,
        disabledPluginIDs: Set<String> = [],
        leadingStatusID: String? = nil,
        pluginOrder: [String] = [],
        pluginPreferences: [String: PluginPreferenceValues] = [:],
        commandShortcutOverrides: [String: String] = [:],
        pluginOpenShortcuts: [String: String] = [:],
        assistantHiddenCommandIDs: Set<String> = [],
        assistantAllowedCommandIDs: Set<String> = [],
        serviceScanDirectories: [String] = [],
        customServices: [CustomServiceSpec] = [],
        pinnedProjectIDs: [String] = [],
        lastScriptByProject: [String: String] = [:],
        hasFinishedPermissionOnboarding: Bool = false,
        appLanguage: AppLanguagePreference = .system,
        appAppearance: AppAppearancePreference = .system
    ) {
        self.launchAtLogin = launchAtLogin
        self.hideDockIcon = hideDockIcon
        self.menuBarDisplayStyle = menuBarDisplayStyle
        self.disabledPluginIDs = disabledPluginIDs
        self.leadingStatusID = leadingStatusID
        self.pluginOrder = pluginOrder
        self.pluginPreferences = pluginPreferences
        self.commandShortcutOverrides = commandShortcutOverrides
        self.pluginOpenShortcuts = pluginOpenShortcuts
        self.assistantHiddenCommandIDs = assistantHiddenCommandIDs
        self.assistantAllowedCommandIDs = assistantAllowedCommandIDs
        self.serviceScanDirectories = serviceScanDirectories
        self.customServices = customServices
        self.pinnedProjectIDs = pinnedProjectIDs
        self.lastScriptByProject = lastScriptByProject
        self.hasFinishedPermissionOnboarding = hasFinishedPermissionOnboarding
        self.appLanguage = appLanguage
        self.appAppearance = appAppearance
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin
        case hideDockIcon
        case menuBarDisplayStyle
        case disabledPluginIDs
        case leadingStatusID
        case pluginOrder
        case pluginPreferences
        case commandShortcutOverrides
        case pluginOpenShortcuts
        case assistantHiddenCommandIDs
        case assistantAllowedCommandIDs
        case serviceScanDirectories
        case customServices
        case pinnedProjectIDs
        case lastScriptByProject
        case hasFinishedPermissionOnboarding
        case appLanguage
        case appAppearance
    }

    /// 已废弃字段登记：仅供历史持久化载荷识别。
    /// 收敛为单一菜单栏壳后，刘海耳翼、热区、时序、命令面板召唤与外部工具安装记录解码后直接丢弃；
    /// `mcpHiddenCommandIDs` 仅用于版本迁移，新键 `assistantHiddenCommandIDs` 缺席时继承其值，写回时不再写出旧键。
    private enum DeprecatedCodingKeys: String, CodingKey {
        case enableHoverToExpand
        case isMotionReduced
        case launcherResidentPluginIDs
        case enableExternalHotZone
        case externalHotZoneSpan
        case externalHotZoneDepth
        case trailingStatusID
        case hoverExpandDelayMs
        case collapseDelayMs
        case enableClickOutsideToCollapse
        case enableEscapeToCollapse
        case showWingContent
        case showLeadingWingContent
        case showTrailingWingContent
        case disabledShellIDs
        case launcherShortcut
        case installedExternalTools
        case mcpHiddenCommandIDs
        case showMenuBarMetric
    }

    /// 逐字段容错解码：旧版本 JSON 缺失新字段时回落默认值，废弃字段显式忽略。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let deprecated = try decoder.container(keyedBy: DeprecatedCodingKeys.self)
        let defaults = UserSettings()

        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        self.hideDockIcon = try container.decodeIfPresent(Bool.self, forKey: .hideDockIcon) ?? defaults.hideDockIcon
        if container.contains(.menuBarDisplayStyle),
           (try? container.decodeNil(forKey: .menuBarDisplayStyle)) == false {
            self.menuBarDisplayStyle = Self.decodeRawEnum(
                from: container,
                forKey: .menuBarDisplayStyle,
                default: defaults.menuBarDisplayStyle,
                label: "menuBarDisplayStyle"
            )
        } else if let legacyShowMetric = try? deprecated.decodeIfPresent(Bool.self, forKey: .showMenuBarMetric) {
            self.menuBarDisplayStyle = legacyShowMetric ? .iconAndMetric : .iconOnly
        } else {
            self.menuBarDisplayStyle = defaults.menuBarDisplayStyle
        }
        self.disabledPluginIDs = try container.decodeIfPresent(Set<String>.self, forKey: .disabledPluginIDs) ?? defaults.disabledPluginIDs
        self.leadingStatusID = try container.decodeIfPresent(String.self, forKey: .leadingStatusID)
        self.pluginOrder = try container.decodeIfPresent([String].self, forKey: .pluginOrder) ?? defaults.pluginOrder
        self.pluginPreferences = try container.decodeIfPresent([String: PluginPreferenceValues].self, forKey: .pluginPreferences) ?? defaults.pluginPreferences
        self.commandShortcutOverrides = try container.decodeIfPresent([String: String].self, forKey: .commandShortcutOverrides) ?? defaults.commandShortcutOverrides
        self.pluginOpenShortcuts = try container.decodeIfPresent([String: String].self, forKey: .pluginOpenShortcuts) ?? defaults.pluginOpenShortcuts
        let legacyAssistantHidden = try deprecated.decodeIfPresent(Set<String>.self, forKey: .mcpHiddenCommandIDs)
        self.assistantHiddenCommandIDs = try container.decodeIfPresent(Set<String>.self, forKey: .assistantHiddenCommandIDs)
            ?? legacyAssistantHidden
            ?? defaults.assistantHiddenCommandIDs
        self.assistantAllowedCommandIDs = try container.decodeIfPresent(Set<String>.self, forKey: .assistantAllowedCommandIDs)
            ?? defaults.assistantAllowedCommandIDs
        self.serviceScanDirectories = try container.decodeIfPresent([String].self, forKey: .serviceScanDirectories)
            ?? defaults.serviceScanDirectories
        self.customServices = Self.decodeLossyCustomServices(from: container) ?? defaults.customServices
        let rawPinned = try container.decodeIfPresent([String].self, forKey: .pinnedProjectIDs)
            ?? defaults.pinnedProjectIDs
        var seenPinned = Set<String>()
        self.pinnedProjectIDs = rawPinned.filter { !$0.isEmpty && seenPinned.insert($0).inserted }
        self.lastScriptByProject = try container.decodeIfPresent([String: String].self, forKey: .lastScriptByProject)
            ?? defaults.lastScriptByProject
        self.hasFinishedPermissionOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasFinishedPermissionOnboarding) ?? defaults.hasFinishedPermissionOnboarding
        self.appLanguage = Self.decodeRawEnum(
            from: container,
            forKey: .appLanguage,
            default: defaults.appLanguage,
            label: "appLanguage"
        )
        self.appAppearance = Self.decodeRawEnum(
            from: container,
            forKey: .appAppearance,
            default: defaults.appAppearance,
            label: "appAppearance"
        )

        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableHoverToExpand)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .isMotionReduced)
        _ = try deprecated.decodeIfPresent(Set<String>.self, forKey: .launcherResidentPluginIDs)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableExternalHotZone)
        _ = try deprecated.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneSpan)
        _ = try deprecated.decodeIfPresent(CGFloat.self, forKey: .externalHotZoneDepth)
        _ = try deprecated.decodeIfPresent(String.self, forKey: .trailingStatusID)
        _ = try deprecated.decodeIfPresent(Int.self, forKey: .hoverExpandDelayMs)
        _ = try deprecated.decodeIfPresent(Int.self, forKey: .collapseDelayMs)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableClickOutsideToCollapse)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .enableEscapeToCollapse)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .showWingContent)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .showLeadingWingContent)
        _ = try deprecated.decodeIfPresent(Bool.self, forKey: .showTrailingWingContent)
        _ = try deprecated.decodeIfPresent(Set<String>.self, forKey: .disabledShellIDs)
        _ = try deprecated.decodeIfPresent(String.self, forKey: .launcherShortcut)
        _ = try? deprecated.decodeIfPresent([IgnoredExternalToolRecord].self, forKey: .installedExternalTools)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(hideDockIcon, forKey: .hideDockIcon)
        try container.encode(menuBarDisplayStyle, forKey: .menuBarDisplayStyle)
        try container.encode(disabledPluginIDs, forKey: .disabledPluginIDs)
        try container.encodeIfPresent(leadingStatusID, forKey: .leadingStatusID)
        try container.encode(pluginOrder, forKey: .pluginOrder)
        try container.encode(pluginPreferences, forKey: .pluginPreferences)
        try container.encode(commandShortcutOverrides, forKey: .commandShortcutOverrides)
        try container.encode(pluginOpenShortcuts, forKey: .pluginOpenShortcuts)
        try container.encode(assistantHiddenCommandIDs, forKey: .assistantHiddenCommandIDs)
        try container.encode(assistantAllowedCommandIDs, forKey: .assistantAllowedCommandIDs)
        try container.encode(serviceScanDirectories, forKey: .serviceScanDirectories)
        try container.encode(customServices, forKey: .customServices)
        try container.encode(pinnedProjectIDs, forKey: .pinnedProjectIDs)
        try container.encode(lastScriptByProject, forKey: .lastScriptByProject)
        try container.encode(hasFinishedPermissionOnboarding, forKey: .hasFinishedPermissionOnboarding)
        try container.encode(appLanguage, forKey: .appLanguage)
        try container.encode(appAppearance, forKey: .appAppearance)
    }

    /// 单字段容错解码字符串枚举，避免版本回退遇到未知枚举值牵连整份设置重置与权限放开。
    private static func decodeRawEnum<T: RawRepresentable>(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys,
        default defaultValue: T,
        label: String
    ) -> T where T.RawValue == String {
        guard container.contains(key),
              (try? container.decodeNil(forKey: key)) == false else {
            return defaultValue
        }
        if let raw = try? container.decode(String.self, forKey: key),
           let parsed = T(rawValue: raw) {
            return parsed
        }
        SafeFileStore.logError("忽略无效 \(label) 配置值，已回落默认值", tag: "UserSettings")
        return defaultValue
    }

    /// 逐元素容错解码自定义服务，防止单条损坏配置牵连整份偏好（含助手权限开关）重置。
    private static func decodeLossyCustomServices(from container: KeyedDecodingContainer<CodingKeys>) -> [CustomServiceSpec]? {
        guard container.contains(.customServices),
              var arrayContainer = try? container.nestedUnkeyedContainer(forKey: .customServices) else {
            return nil
        }
        struct DynamicKey: CodingKey {
            var stringValue: String
            var intValue: Int?
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { self.stringValue = "\(intValue)"; self.intValue = intValue }
        }
        struct SkipAnyJSON: Decodable {
            init(from decoder: Decoder) throws {
                if let single = try? decoder.singleValueContainer() {
                    if single.decodeNil()
                        || (try? single.decode(Bool.self)) != nil
                        || (try? single.decode(Double.self)) != nil
                        || (try? single.decode(String.self)) != nil {
                        return
                    }
                }
                if var unkeyed = try? decoder.unkeyedContainer() {
                    while !unkeyed.isAtEnd {
                        _ = try unkeyed.decode(SkipAnyJSON.self)
                    }
                    return
                }
                if let keyed = try? decoder.container(keyedBy: DynamicKey.self) {
                    for key in keyed.allKeys {
                        _ = try keyed.decode(SkipAnyJSON.self, forKey: key)
                    }
                }
            }
        }
        var result: [CustomServiceSpec] = []
        while !arrayContainer.isAtEnd {
            let beforeIndex = arrayContainer.currentIndex
            if let spec = try? arrayContainer.decode(CustomServiceSpec.self) {
                result.append(spec)
            } else {
                _ = try? arrayContainer.decode(SkipAnyJSON.self)
                // 防御极端解码器未前进导致死循环。
                if arrayContainer.currentIndex == beforeIndex {
                    break
                }
            }
        }
        return result
    }
}

/// 仅用于解码并丢弃历史载荷里的 `installedExternalTools` 数组。
private struct IgnoredExternalToolRecord: Decodable {}
