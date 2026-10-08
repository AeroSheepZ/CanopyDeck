import SwiftUI
import CanopyPluginSPI

/// 命令的可寻址登记。结果画在实况返回栈上，这里不另做一套展开面孔。
@Observable
@MainActor
final class PluginCommandSurface: IslandSurface {
    let pluginID: String
    let command: PluginCommand

    init(pluginID: String, command: PluginCommand) {
        self.pluginID = pluginID
        self.command = command
    }
    
    var displayName: String { command.name }

    var preferredExpandedSize: CGSize {
        CGSize(
            width: FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH,
            height: FluidTheme.Dimension.DEFAULT_EXTENDED_HEIGHT
        )
    }

    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        AnyView(Color.clear)
    }

    func compactLeadingView() -> AnyView? { nil }
    func compactTrailingView() -> AnyView? { nil }
}

public extension IslandSurfaceID {
    /// 插件命令执行结果展示通道（由插件宿主模块自身声明，遵循 §2.13 插槽通用支持层不变量）
    static func pluginCommand(pluginID: String, commandID: String) -> IslandSurfaceID {
        IslandSurfaceID("com.canopydeck.surface.command.\(pluginID).\(commandID)")
    }
    
    /// 判断当前标识是否属于特定插件的命令结果通道
    func isPluginCommand(forPluginID pluginID: String) -> Bool {
        rawValue.hasPrefix("com.canopydeck.surface.command.\(pluginID).")
    }
}
