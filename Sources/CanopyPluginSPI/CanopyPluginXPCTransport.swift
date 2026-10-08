import Foundation

/// 宿主端 XPC 传输层契约（Objective-C 跨进程边界，插件进程调用，宿主进程实现）
@objc(CanopyPluginHostXPCProtocol)
public protocol CanopyPluginHostXPCProtocol: AnyObject {
    /// 插件 -> 宿主：推送状态快照（序列化为 Data）
    func publishSnapshotData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void)
    
    /// 插件 -> 宿主：请求执行界面级动作（序列化为 Data）
    func requestSurfaceActionData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void)
    
    /// 插件 -> 宿主：上报 engaged 变化（专用通道标量）
    func updateEngaged(_ engaged: Bool, withReply reply: @escaping @Sendable (NSError?) -> Void)
    
    /// 插件 -> 宿主：上报日志（序列化为 Data）
    func logEntryData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void)
}

/// 插件端 XPC 传输层契约（Objective-C 跨进程边界，宿主进程调用，插件进程实现）
@objc(CanopyPluginServiceXPCProtocol)
public protocol CanopyPluginServiceXPCProtocol: AnyObject {
    /// 握手：请求插件描述（返回序列化的 PluginDescriptor）
    func descriptorData(forApiVersion apiVersion: Int, withReply reply: @escaping @Sendable (Data?, NSError?) -> Void)
    
    /// 执行命令（返回序列化的 PluginCommandResult）
    func executeCommand(id: String, parametersData: Data, withReply reply: @escaping @Sendable (Data?, NSError?) -> Void)
    
    /// 处理用户交互动作（返回序列化的 PluginCommandResult）
    func performActionData(_ data: Data, withReply reply: @escaping @Sendable (Data?, NSError?) -> Void)
    
    /// 生命周期通知：平台灵动岛展开（带 displayID 标量传输，docs 4.1/4.2）
    func onExpand(displayID: UInt32, withReply reply: @escaping @Sendable (NSError?) -> Void)
    
    /// 生命周期通知：平台灵动岛收起（带 displayID 标量传输，docs 4.1/4.2）
    func onCollapse(displayID: UInt32, withReply reply: @escaping @Sendable (NSError?) -> Void)
    
    /// 闲置退出请求（docs 3.2 闲置退出机制）
    func shutdownRequest(withReply reply: @escaping @Sendable (NSError?) -> Void)
    
    /// 偏好值下发（序列化为 Data 的 PluginPreferenceValues）
    func applyPreferencesData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void)
}

/// XPC 传输层常量与错误域
public enum CanopyPluginXPCConstants {
    /// 当前 SPI API 版本号
    public static let currentAPIVersion: Int = 1
    /// 错误域标识
    public static let errorDomain = "com.canopydeck.plugin.xpc"
    /// 当前 SPI 调用的等待上限。管道与 XPC 客户端共用。
    public static let CALL_TIMEOUT: TimeInterval = 5
    /// 匿名 endpoint 一次性交接的等待上限。与调用超时同一时长。
    public static let ENDPOINT_HANDOFF_TIMEOUT: TimeInterval = CALL_TIMEOUT
    /// endpoint 归档帧的最大字节数。超过即视为非法帧。
    public static let ENDPOINT_FRAME_MAX_BYTES: UInt32 = 65_536
}

/// XPC 协议错误枚举（遵循 Fail-Fast 原则，明确错误源头）
public enum CanopyPluginXPCError: Int, Error, CustomStringConvertible, Sendable {
    case encodingFailed = 1001
    case decodingFailed = 1002
    case timeout = 1003
    case invalidResponse = 1004
    case versionMismatch = 1005
    case remoteError = 1006

    public var description: String {
        switch self {
        case .encodingFailed: return "XPC 数据编码失败"
        case .decodingFailed: return "XPC 数据解码失败"
        case .timeout: return "XPC 调用超时"
        case .invalidResponse: return "XPC 响应数据非法或为空"
        case .versionMismatch: return "插件 API 版本不匹配"
        case .remoteError: return "远端执行异常"
        }
    }
}
