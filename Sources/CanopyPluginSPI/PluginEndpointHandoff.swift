import Foundation

/// 匿名 `NSXPCListener` endpoint 的一次性带外交接。
///
/// 这条通道只送一帧归档后的 endpoint，送完即止。业务 SPI 不走这里，插件之后的标准输出也不再承载协议帧。
public enum PluginEndpointHandoff {
    public static func write(endpoint: NSXPCListenerEndpoint, to handle: FileHandle) throws {
        let payload = try NSKeyedArchiver.archivedData(withRootObject: endpoint, requiringSecureCoding: true)
        try PluginPipeFraming.writeFrame(payload: payload, to: handle)
    }
    
    /// 阻塞读满一帧。调用方必须放在主线程之外，避免卡住宿主。
    public static func read(from handle: FileHandle, timeout: TimeInterval) throws -> NSXPCListenerEndpoint {
        let group = DispatchGroup()
        let box = ResultBox()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                box.result = .success(try readFrame(from: handle))
            } catch {
                box.result = .failure(error)
            }
            group.leave()
        }
        guard group.wait(timeout: .now() + timeout) == .success else {
            throw CanopyPluginXPCError.timeout
        }
        switch box.result {
        case .success(let endpoint):
            return endpoint
        case .failure(let error):
            throw error
        case nil:
            throw CanopyPluginXPCError.invalidResponse
        }
    }
    
    private static func readFrame(from handle: FileHandle) throws -> NSXPCListenerEndpoint {
        guard let payload = try PluginPipeFraming.readFramePayload(from: handle) else {
            throw CanopyPluginXPCError.invalidResponse
        }
        guard let endpoint = try NSKeyedUnarchiver.unarchivedObject(ofClass: NSXPCListenerEndpoint.self, from: payload) else {
            throw CanopyPluginXPCError.invalidResponse
        }
        return endpoint
    }
}

private final class ResultBox: @unchecked Sendable {
    var result: Result<NSXPCListenerEndpoint, Error>?
}
