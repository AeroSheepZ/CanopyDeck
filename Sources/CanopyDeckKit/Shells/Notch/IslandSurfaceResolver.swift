import SwiftUI

/// 灵动岛插槽填充者注册与解析中心
///
/// 唯一职责：把「当前该由谁填充三个槽位」解析成 `IslandSurface`。宿主呈现层与命中测试层都经此取用，
/// 二者因而无需识别任何具体面板身份。插件实况通道由本中心内建，内置面板一律经 `registerBuiltin` 登记。
@MainActor
public final class IslandSurfaceResolver {
    public static let shared = IslandSurfaceResolver()
    
    private let pluginLive: PluginLiveSurface
    private var builtins: [IslandSurfaceID: any IslandSurface] = [:]
    /// 登记顺序（切换入口的稳定排序依据）
    private var registrationOrder: [IslandSurfaceID] = []
    
    /// 依赖注入构造器：nil 时取全局单例，测试可注入隔离替身
    init(pluginLive: PluginLiveSurface? = nil) {
        self.pluginLive = pluginLive ?? PluginLiveSurface()
    }
    
    /// 登记内置面板（重复标识属集成错误，原地阻断）
    public func registerBuiltin(_ surface: any IslandSurface, for id: IslandSurfaceID) {
        precondition(
            builtins[id] == nil,
            "IslandSurfaceResolver: 重复登记面板标识 - \(id.rawValue)"
        )
        builtins[id] = surface
        registrationOrder.append(id)
    }
    
    /// 动态注销面板（Fail-Fast：未登记的标识属逻辑错误，原地阻断）
    public func unregister(id: IslandSurfaceID) {
        precondition(
            builtins[id] != nil,
            "IslandSurfaceResolver: 尝试注销未注册的面板 - \(id.rawValue)"
        )
        builtins.removeValue(forKey: id)
        registrationOrder.removeAll { $0 == id }
    }
    
    /// 按插件 ID 批量注销其动态命令面板（用于插件崩溃、断开或停用时的资源清理）
    public func unregisterCommands(forPluginID pluginID: String) {
        let targetIDs = registrationOrder.filter { $0.isPluginCommand(forPluginID: pluginID) }
        for targetID in targetIDs {
            builtins.removeValue(forKey: targetID)
        }
        registrationOrder.removeAll { $0.isPluginCommand(forPluginID: pluginID) }
    }
    
    /// 解析指定标识对应的插槽填充者（未登记一律 Fail-Fast 返回 nil，绝不回退到其他面板）
    public func surface(for id: IslandSurfaceID) -> (any IslandSurface)? {
        if id == .pluginLive {
            return pluginLive
        }
        return builtins[id]
    }
    
    /// 可从指定面板跳转过去的面板列表（排除自身，按登记顺序稳定排列）
    public func switchableSurfaces(excluding id: IslandSurfaceID) -> [IslandSwitchDescriptor] {
        return registrationOrder.compactMap { candidate in
            guard candidate != id,
                  let switchable = builtins[candidate] as? any IslandSwitchableSurface else {
                return nil
            }
            return IslandSwitchDescriptor(
                id: candidate,
                iconSystemName: switchable.switchIconSystemName,
                name: switchable.displayName
            )
        }
    }
}
