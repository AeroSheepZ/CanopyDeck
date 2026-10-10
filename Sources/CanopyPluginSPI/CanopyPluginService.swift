import Foundation

/// 插件进程实现的类型安全服务协议（插件作为服务端，宿主进程经客户端代理调用）
public protocol CanopyPluginService: AnyObject, Sendable {
    /// 握手：返回插件描述（manifest + 偏好 schema + 命令清单 + 常驻指示静态描述）
    func descriptor(apiVersion: Int) async throws -> PluginDescriptor
    
    /// 执行指定命令
    func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult
    
    /// 处理用户动作（表单提交、按钮点击、开关切换等）
    func perform(action: PluginAction) async throws -> PluginCommandResult
    
    /// 生命周期通知：平台灵动岛展开（引用计数 0->1，带 displayID 通道 docs 4.2）
    func onExpand(displayID: UInt32)
    
    /// 生命周期通知：平台灵动岛收起（引用计数 1->0，带 displayID 通道 docs 4.2）
    func onCollapse(displayID: UInt32)
    
    /// 闲置退出请求（docs 3.2 闲置退出机制，插件收到后主动释放资源并退出）
    func shutdownRequest()
    
    /// 偏好值下发（握手后全量下发 + 设置面板变更增量推送）
    func applyPreferences(values: PluginPreferenceValues)

    /// 启动器或本插件页面可见时，宿主把代取的上下文推过来。插件用它刷新常驻摘要。
    func applyLauncherContext(_ parameters: [String: String])
}

public extension CanopyPluginService {
    func shutdownRequest() {}

    func applyLauncherContext(_ parameters: [String: String]) {}
}
