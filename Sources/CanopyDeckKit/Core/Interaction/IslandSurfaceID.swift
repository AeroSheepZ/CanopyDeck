import Foundation

/// 灵动岛插槽填充者标识
///
/// 支持层只按标识取用填充者，绝不识别具体面板身份。具体面板的标识常量必须由该面板自身所在模块声明，
/// 严禁在支持层内出现任何具体面板的字面量——否则新增面板又要回来改负责呈现灵动岛的代码。
public struct IslandSurfaceID: Hashable, Sendable, RawRepresentable {
    public let rawValue: String
    
    public init(rawValue: String) {
        self.rawValue = rawValue
    }
    
    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public extension IslandSurfaceID {
    /// 插件实况通道：由 PluginRegistry 按激活仲裁规则填充
    /// 属宿主内建通道而非具体面板，故标识由支持层自身声明
    static let pluginLive = IslandSurfaceID("com.canopydeck.surface.plugin-live")

    /// 旧命令面板标识前缀。注销时仍按插件 ID 成批移除。
    func isPluginCommand(forPluginID pluginID: String) -> Bool {
        rawValue.hasPrefix("com.canopydeck.surface.command.\(pluginID).")
    }
}
