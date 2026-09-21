import Foundation

/// 插件注册表与激活仲裁中心：多插件注册、优先级仲裁与生命周期派发的唯一事实来源
@Observable
@MainActor
public final class PluginRegistry {
    public static let shared = PluginRegistry()
    
    /// 全部已注册插件（始终按优先级升序排列）
    public private(set) var allPlugins: [any CanopyPlugin] = []
    
    /// 当前处于展开态的屏幕计数（生命周期引用计数）
    private var expandedScreenCount = 0
    /// 持有生命周期的插件（收起时向同一插件闭环派发 onCollapse，杜绝派发对象漂移）
    private var lifecycleOwner: (any CanopyPlugin)?
    
    /// 集中式偏好仓储（插件启用状态唯一事实来源）
    private let settingsStore: SettingsStore
    
    /// 内部可见构造器：生产环境使用 shared 单例，测试通过 @testable 注入独立实例与隔离仓储
    init(settingsStore: SettingsStore? = nil) {
        self.settingsStore = settingsStore ?? .shared
    }
    
    /// 注册插件（Fail-Fast：重复插件 ID 属集成错误，原地阻断）
    public func register(_ plugin: any CanopyPlugin) {
        precondition(
            !allPlugins.contains(where: { $0.manifest.id == plugin.manifest.id }),
            "PluginRegistry: 插件 ID 重复注册 - \(plugin.manifest.id)"
        )
        allPlugins.append(plugin)
        allPlugins.sort { $0.manifest.priority < $1.manifest.priority }
    }
    
    /// 按插件 ID 注销
    public func unregister(pluginID: String) {
        allPlugins.removeAll { $0.manifest.id == pluginID }
    }
    
    /// 按插件 ID 查询（未命中 Fail-Fast 返回 nil）
    public func plugin(forID pluginID: String) -> (any CanopyPlugin)? {
        return allPlugins.first { $0.manifest.id == pluginID }
    }
    
    /// 插件是否处于启用状态（读取集中式偏好仓储的唯一事实）
    public func isEnabled(pluginID: String) -> Bool {
        return !settingsStore.settings.disabledPluginIDs.contains(pluginID)
    }
    
    /// 切换插件启用状态（Fail-Fast：未注册的插件 ID 属集成错误，原地阻断）
    public func setEnabled(_ isEnabled: Bool, forPluginID pluginID: String) {
        precondition(
            plugin(forID: pluginID) != nil,
            "PluginRegistry: 尝试切换未注册插件的启用状态 - \(pluginID)"
        )
        settingsStore.update { settings in
            if isEnabled {
                settings.disabledPluginIDs.remove(pluginID)
            } else {
                settings.disabledPluginIDs.insert(pluginID)
            }
        }
    }
    
    /// 当前处于启用状态的插件（始终按优先级升序）
    public var enabledPlugins: [any CanopyPlugin] {
        return allPlugins.filter { isEnabled(pluginID: $0.manifest.id) }
    }
    
    /// 当前激活插件（仲裁唯一规则）：
    /// 在启用中的插件里，持有实况内容（isEngaged）且优先级最高者胜出；
    /// 全部无实况时回落至优先级最低的常驻插件；全部被用户停用时 Fail-Fast 返回 nil
    public var activePlugin: (any CanopyPlugin)? {
        let candidates = enabledPlugins
        let engaged = candidates.filter { $0.isEngaged }
        if let top = engaged.max(by: { $0.manifest.priority < $1.manifest.priority }) {
            return top
        }
        // enabledPlugins 已按优先级升序，首元素即最低优先级常驻插件
        return candidates.first
    }
    
    /// 屏幕展开态变化上报（多屏引用计数）：
    /// 全平台展开计数 0→1 派发 onExpand()，1→0 向同一插件闭环派发 onCollapse()，
    /// 插件 SPI 无需感知 displayID，坚守收起态 0 CPU 铁律
    public func noteIslandExpansionDidChange(isExpanded: Bool) {
        if isExpanded {
            expandedScreenCount += 1
            if expandedScreenCount == 1 {
                lifecycleOwner = activePlugin
                lifecycleOwner?.onExpand()
            }
        } else {
            guard expandedScreenCount > 0 else { return }
            expandedScreenCount -= 1
            if expandedScreenCount == 0 {
                lifecycleOwner?.onCollapse()
                lifecycleOwner = nil
            }
        }
    }
}
