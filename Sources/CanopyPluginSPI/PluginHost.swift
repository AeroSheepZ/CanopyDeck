import Foundation

/// 宿主侧能力类型安全接口（由宿主进程提供实现，插件进程经客户端代理调用）
public protocol PluginHost: AnyObject, Sendable {
    /// 推送最新状态快照（宿主经合并窗口吸收，驱动 120Hz 渲染）
    func publish(snapshot: PluginSnapshot)
    
    /// 请求宿主执行界面级动作（展开/收起/切换命令，宿主仲裁后执行）
    func request(surfaceAction: PluginSurfaceAction)
    
    /// 上报 engaged 变化（专用通道，不混入普通快照流；宿主去抖窗口仲裁）
    func update(engaged: Bool)
    
    /// 日志上报（宿主统一收敛至统一日志系统）
    func log(entry: PluginLogEntry)
}
