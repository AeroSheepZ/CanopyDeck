import Foundation

/// 插件静态描述：握手时返回的唯一事实（全部为静态声明，动态内容一律走快照）
public struct PluginDescriptor: Codable, Sendable, Equatable {
    public let manifest: PluginManifest
    public let preferenceSchema: PreferenceSchema
    public let commands: [PluginCommand]
    public let indicator: PluginIndicatorSpec?
    public let preferredExpandedSize: PluginSize
    public let apiVersion: Int
    
    public init(
        manifest: PluginManifest,
        preferenceSchema: PreferenceSchema = PreferenceSchema(),
        commands: [PluginCommand] = [],
        indicator: PluginIndicatorSpec? = nil,
        preferredExpandedSize: PluginSize,
        apiVersion: Int
    ) {
        self.manifest = manifest
        self.preferenceSchema = preferenceSchema
        self.commands = commands
        self.indicator = indicator
        self.preferredExpandedSize = preferredExpandedSize
        self.apiVersion = apiVersion
    }
}
