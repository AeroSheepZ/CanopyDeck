import SwiftUI
import CanopyPluginSPI

/// 插件命令执行结果展示通道的插槽填充适配器（docs 5.3）
@Observable
@MainActor
final class PluginCommandSurface: IslandSurface {
    let pluginID: String
    let command: PluginCommand
    private weak var pluginRegistry: PluginRegistry?
    
    /// 最新执行结果（受 @Observable 追踪驱动 SwiftUI 界面重绘）
    var latestResult: PluginCommandResult?
    
    init(pluginID: String, command: PluginCommand, pluginRegistry: PluginRegistry = .shared) {
        self.pluginID = pluginID
        self.command = command
        self.pluginRegistry = pluginRegistry
    }
    
    var displayName: String { command.name }
    
    var preferredExpandedSize: CGSize {
        CGSize(
            width: FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH,
            height: FluidTheme.Dimension.DEFAULT_EXTENDED_HEIGHT
        )
    }
    
    func expandedLeadingView(context: IslandSurfaceContext) -> AnyView? {
        AnyView(
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: command.iconSystemName)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundColor(.white.opacity(FluidTheme.Chrome.PLUGIN_ICON_OPACITY))
                Text(command.name)
                    .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
        )
    }
    
    func expandedTrailingView(context: IslandSurfaceContext) -> AnyView? {
        nil
    }
    
    func expandedMainView(context: IslandSurfaceContext) -> AnyView {
        if let result = latestResult {
            if let snapshot = result.snapshot {
                return AnyView(
                    PluginContentView(content: snapshot.mainContent) { [weak self] actionID in
                        guard let self, let plugin = self.pluginRegistry?.plugin(forID: self.pluginID) else { return }
                        Task { @MainActor [weak self] in
                            if let newResult = try? await plugin.service.perform(action: PluginAction(actionID: actionID)) {
                                self?.latestResult = newResult
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                )
            } else if let message = result.message {
                return AnyView(
                    Text(message)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                        .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                )
            } else {
                return AnyView(
                    Text("命令执行完毕")
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                        .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                )
            }
        } else {
            return AnyView(
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
        }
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
