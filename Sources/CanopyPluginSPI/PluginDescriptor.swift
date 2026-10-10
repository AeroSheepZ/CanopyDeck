import Foundation

/// 插件静态描述：握手时返回的唯一事实（全部为静态声明，动态内容一律走快照）
public struct PluginDescriptor: Codable, Sendable, Equatable {
    public let manifest: PluginManifest
    public let preferenceSchema: PreferenceSchema
    public let commands: [PluginCommand]
    public let indicator: PluginIndicatorSpec?
    /// 这个插件有一张启动器摘要。用户还要在设置里把它选进常驻名单，宿主才会画。
    public let showsLauncherCard: Bool
    public let preferredExpandedSize: PluginSize
    public let apiVersion: Int
    
    public init(
        manifest: PluginManifest,
        preferenceSchema: PreferenceSchema = PreferenceSchema(),
        commands: [PluginCommand] = [],
        indicator: PluginIndicatorSpec? = nil,
        showsLauncherCard: Bool = false,
        preferredExpandedSize: PluginSize,
        apiVersion: Int
    ) {
        self.manifest = manifest
        self.preferenceSchema = preferenceSchema
        self.commands = commands
        self.indicator = indicator
        self.showsLauncherCard = showsLauncherCard
        self.preferredExpandedSize = preferredExpandedSize
        self.apiVersion = apiVersion
    }

    private enum CodingKeys: String, CodingKey {
        case manifest
        case preferenceSchema
        case commands
        case indicator
        case showsLauncherCard
        case preferredExpandedSize
        case apiVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.manifest = try container.decode(PluginManifest.self, forKey: .manifest)
        self.preferenceSchema = try container.decodeIfPresent(PreferenceSchema.self, forKey: .preferenceSchema) ?? PreferenceSchema()
        self.commands = try container.decodeIfPresent([PluginCommand].self, forKey: .commands) ?? []
        self.indicator = try container.decodeIfPresent(PluginIndicatorSpec.self, forKey: .indicator)
        self.showsLauncherCard = try container.decodeIfPresent(Bool.self, forKey: .showsLauncherCard) ?? false
        self.preferredExpandedSize = try container.decode(PluginSize.self, forKey: .preferredExpandedSize)
        self.apiVersion = try container.decode(Int.self, forKey: .apiVersion)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(manifest, forKey: .manifest)
        try container.encode(preferenceSchema, forKey: .preferenceSchema)
        try container.encode(commands, forKey: .commands)
        try container.encodeIfPresent(indicator, forKey: .indicator)
        try container.encode(showsLauncherCard, forKey: .showsLauncherCard)
        try container.encode(preferredExpandedSize, forKey: .preferredExpandedSize)
        try container.encode(apiVersion, forKey: .apiVersion)
    }
}
