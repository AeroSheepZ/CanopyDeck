import Foundation

/// 匿名 `NSXPCListener` endpoint 的一次性带外交接。
///
/// 这条通道只送一帧归档后的 endpoint，送完即止。业务 SPI 不走这里，插件之后的标准输出也不再承载协议帧。
public enum PluginEndpointHandoff {
    public static func write(endpoint: NSXPCListenerEndpoint, to handle: FileHandle) throws {
        let payload = try NSKeyedArchiver.archivedData(withRootObject: endpoint, requiringSecureCoding: true)
        guard payload.count <= CanopyPluginXPCConstants.ENDPOINT_FRAME_MAX_BYTES else {
            throw CanopyPluginXPCError.invalidResponse
        }
        var length = UInt32(payload.count).bigEndian
        var packet = Data(bytes: &length, count: MemoryLayout<UInt32>.size)
        packet.append(payload)
        try handle.write(contentsOf: packet)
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
        let header = try readExact(from: handle, count: MemoryLayout<UInt32>.size)
        let length = header.withUnsafeBytes { raw in
            UInt32(bigEndian: raw.load(as: UInt32.self))
        }
        guard length > 0, length <= CanopyPluginXPCConstants.ENDPOINT_FRAME_MAX_BYTES else {
            throw CanopyPluginXPCError.invalidResponse
        }
        let payload = try readExact(from: handle, count: Int(length))
        guard let endpoint = try NSKeyedUnarchiver.unarchivedObject(ofClass: NSXPCListenerEndpoint.self, from: payload) else {
            throw CanopyPluginXPCError.invalidResponse
        }
        return endpoint
    }
    
    private static func readExact(from handle: FileHandle, count: Int) throws -> Data {
        var buffer = Data()
        while buffer.count < count {
            guard let chunk = try handle.read(upToCount: count - buffer.count), !chunk.isEmpty else {
                throw CanopyPluginXPCError.invalidResponse
            }
            buffer.append(chunk)
        }
        return buffer
    }
}

private final class ResultBox: @unchecked Sendable {
    var result: Result<NSXPCListenerEndpoint, Error>?
}
