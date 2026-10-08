import Foundation

/// JSON 编解码工具（严格遵循 Fail-Fast，零静默容错）
public enum PluginJSONCoding {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    
    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }
    
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }
}

// MARK: - 宿主端 XPC 传输桥接器与客户端

/// 宿主端服务端适配器（运行于宿主进程：将底层 @objc XPC 消息反序列化并派发给类型安全的 PluginHost）
public final class PluginHostXPCBridge: NSObject, CanopyPluginHostXPCProtocol, @unchecked Sendable {
    private weak var target: PluginHost?
    
    public init(target: PluginHost) {
        self.target = target
        super.init()
    }
    
    public func publishSnapshotData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        do {
            let snapshot = try PluginJSONCoding.decode(PluginSnapshot.self, from: data)
            target?.publish(snapshot: snapshot)
            reply(nil)
        } catch {
            reply(NSError(domain: CanopyPluginXPCConstants.errorDomain, code: CanopyPluginXPCError.decodingFailed.rawValue, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]))
        }
    }
    
    public func requestSurfaceActionData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        do {
            let action = try PluginJSONCoding.decode(PluginSurfaceAction.self, from: data)
            target?.request(surfaceAction: action)
            reply(nil)
        } catch {
            reply(NSError(domain: CanopyPluginXPCConstants.errorDomain, code: CanopyPluginXPCError.decodingFailed.rawValue, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]))
        }
    }
    
    public func updateEngaged(_ engaged: Bool, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        target?.update(engaged: engaged)
        reply(nil)
    }
    
    public func logEntryData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        do {
            let entry = try PluginJSONCoding.decode(PluginLogEntry.self, from: data)
            target?.log(entry: entry)
            reply(nil)
        } catch {
            reply(NSError(domain: CanopyPluginXPCConstants.errorDomain, code: CanopyPluginXPCError.decodingFailed.rawValue, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]))
        }
    }
}

/// 宿主端客户端代理（运行于插件进程：将类型安全 PluginHost 调用序列化后投递给底层 XPC 远端对象）
public final class PluginHostXPCClient: PluginHost, @unchecked Sendable {
    private let remote: CanopyPluginHostXPCProtocol
    
    public init(remote: CanopyPluginHostXPCProtocol) {
        self.remote = remote
    }
    
    public func publish(snapshot: PluginSnapshot) {
        guard let data = try? PluginJSONCoding.encode(snapshot) else { return }
        remote.publishSnapshotData(data) { _ in }
    }
    
    public func request(surfaceAction: PluginSurfaceAction) {
        guard let data = try? PluginJSONCoding.encode(surfaceAction) else { return }
        remote.requestSurfaceActionData(data) { _ in }
    }
    
    public func update(engaged: Bool) {
        remote.updateEngaged(engaged) { _ in }
    }
    
    public func log(entry: PluginLogEntry) {
        guard let data = try? PluginJSONCoding.encode(entry) else { return }
        remote.logEntryData(data) { _ in }
    }
}

// MARK: - 插件服务端 XPC 传输桥接器与客户端

/// 插件服务端适配器（运行于插件进程：将底层 @objc XPC 消息反序列化并派发给类型安全的 CanopyPluginService）
public final class CanopyPluginServiceXPCBridge: NSObject, CanopyPluginServiceXPCProtocol, @unchecked Sendable {
    private weak var target: CanopyPluginService?
    
    public init(target: CanopyPluginService) {
        self.target = target
        super.init()
    }
    
    public func descriptorData(forApiVersion apiVersion: Int, withReply reply: @escaping @Sendable (Data?, NSError?) -> Void) {
        guard let target else {
            reply(nil, NSError(domain: CanopyPluginXPCConstants.errorDomain, code: CanopyPluginXPCError.remoteError.rawValue, userInfo: [NSLocalizedDescriptionKey: "插件服务实例已释放"]))
            return
        }
        
        Task {
            do {
                let descriptor = try await target.descriptor(apiVersion: apiVersion)
                let data = try PluginJSONCoding.encode(descriptor)
                reply(data, nil)
            } catch {
                reply(nil, error as NSError)
            }
        }
    }
    
    public func executeCommand(id: String, parametersData: Data, withReply reply: @escaping @Sendable (Data?, NSError?) -> Void) {
        guard let target else {
            reply(nil, NSError(domain: CanopyPluginXPCConstants.errorDomain, code: CanopyPluginXPCError.remoteError.rawValue, userInfo: [NSLocalizedDescriptionKey: "插件服务实例已释放"]))
            return
        }
        
        Task {
            do {
                let parameters = try PluginJSONCoding.decode([String: String].self, from: parametersData)
                let result = try await target.execute(commandID: id, parameters: parameters)
                let data = try PluginJSONCoding.encode(result)
                reply(data, nil)
            } catch {
                reply(nil, error as NSError)
            }
        }
    }
    
    public func performActionData(_ data: Data, withReply reply: @escaping @Sendable (Data?, NSError?) -> Void) {
        guard let target else {
            reply(nil, NSError(domain: CanopyPluginXPCConstants.errorDomain, code: CanopyPluginXPCError.remoteError.rawValue, userInfo: [NSLocalizedDescriptionKey: "插件服务实例已释放"]))
            return
        }
        
        Task {
            do {
                let action = try PluginJSONCoding.decode(PluginAction.self, from: data)
                let result = try await target.perform(action: action)
                let data = try PluginJSONCoding.encode(result)
                reply(data, nil)
            } catch {
                reply(nil, error as NSError)
            }
        }
    }
    
    public func onExpand(displayID: UInt32, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        target?.onExpand(displayID: displayID)
        reply(nil)
    }
    
    public func onCollapse(displayID: UInt32, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        target?.onCollapse(displayID: displayID)
        reply(nil)
    }
    
    public func shutdownRequest(withReply reply: @escaping @Sendable (NSError?) -> Void) {
        target?.shutdownRequest()
        reply(nil)
    }
    
    public func applyPreferencesData(_ data: Data, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        do {
            let values = try PluginJSONCoding.decode(PluginPreferenceValues.self, from: data)
            target?.applyPreferences(values: values)
            reply(nil)
        } catch {
            reply(NSError(domain: CanopyPluginXPCConstants.errorDomain, code: CanopyPluginXPCError.decodingFailed.rawValue, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]))
        }
    }
}

/// 插件端客户端代理（运行于宿主进程：封装底层 XPC 远端对象为类型安全的 CanopyPluginService，内置超时降级保护）
public final class CanopyPluginServiceXPCClient: CanopyPluginService, @unchecked Sendable {
    private let remote: CanopyPluginServiceXPCProtocol
    private let timeoutInterval: TimeInterval
    
    public init(remote: CanopyPluginServiceXPCProtocol, timeoutInterval: TimeInterval = CanopyPluginXPCConstants.CALL_TIMEOUT) {
        self.remote = remote
        self.timeoutInterval = timeoutInterval
    }
    
    private func withTimeout<T: Sendable>(operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            
            group.addTask { [timeout = self.timeoutInterval] in
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw CanopyPluginXPCError.timeout
            }
            
            guard let result = try await group.next() else {
                throw CanopyPluginXPCError.timeout
            }
            group.cancelAll()
            return result
        }
    }
    
    public func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
        try await withTimeout {
            try await withCheckedThrowingContinuation { continuation in
                self.remote.descriptorData(forApiVersion: apiVersion) { data, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let data else {
                        continuation.resume(throwing: CanopyPluginXPCError.invalidResponse)
                        return
                    }
                    do {
                        let descriptor = try PluginJSONCoding.decode(PluginDescriptor.self, from: data)
                        continuation.resume(returning: descriptor)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
    
    public func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        let paramsData = try PluginJSONCoding.encode(parameters)
        return try await withTimeout {
            try await withCheckedThrowingContinuation { continuation in
                self.remote.executeCommand(id: commandID, parametersData: paramsData) { data, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let data else {
                        continuation.resume(throwing: CanopyPluginXPCError.invalidResponse)
                        return
                    }
                    do {
                        let result = try PluginJSONCoding.decode(PluginCommandResult.self, from: data)
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
    
    public func perform(action: PluginAction) async throws -> PluginCommandResult {
        let actionData = try PluginJSONCoding.encode(action)
        return try await withTimeout {
            try await withCheckedThrowingContinuation { continuation in
                self.remote.performActionData(actionData) { data, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let data else {
                        continuation.resume(throwing: CanopyPluginXPCError.invalidResponse)
                        return
                    }
                    do {
                        let result = try PluginJSONCoding.decode(PluginCommandResult.self, from: data)
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
    
    public func onExpand(displayID: UInt32) {
        remote.onExpand(displayID: displayID) { _ in }
    }
    
    public func onCollapse(displayID: UInt32) {
        remote.onCollapse(displayID: displayID) { _ in }
    }
    
    public func shutdownRequest() {
        remote.shutdownRequest { _ in }
    }
    
    public func applyPreferences(values: PluginPreferenceValues) {
        guard let data = try? PluginJSONCoding.encode(values) else { return }
        remote.applyPreferencesData(data) { _ in }
    }
}

/// 插件进程侧匿名 listener：把 endpoint 交出去之后，只接受宿主连入的那一条 NSXPC。
public final class PluginAnonymousServiceListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let bridge: CanopyPluginServiceXPCBridge
    private let listener = NSXPCListener.anonymous()
    private let onHostConnected: @Sendable (any PluginHost) -> Void
    private var acceptedConnection: NSXPCConnection?
    
    public init(service: CanopyPluginService, onHostConnected: @escaping @Sendable (any PluginHost) -> Void) {
        self.bridge = CanopyPluginServiceXPCBridge(target: service)
        self.onHostConnected = onHostConnected
        super.init()
        listener.delegate = self
    }
    
    /// 开始监听，并把归档后的 endpoint 写入给定句柄。调用方此后不得再往该句柄写业务数据。
    public func resumeAndSendEndpoint(to handle: FileHandle) throws {
        listener.resume()
        try PluginEndpointHandoff.write(endpoint: listener.endpoint, to: handle)
    }
    
    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        guard acceptedConnection == nil else { return false }
        newConnection.exportedInterface = NSXPCInterface(with: CanopyPluginServiceXPCProtocol.self)
        newConnection.exportedObject = bridge
        newConnection.remoteObjectInterface = NSXPCInterface(with: CanopyPluginHostXPCProtocol.self)
        newConnection.resume()
        guard let remote = newConnection.remoteObjectProxy as? CanopyPluginHostXPCProtocol else {
            newConnection.invalidate()
            return false
        }
        acceptedConnection = newConnection
        onHostConnected(PluginHostXPCClient(remote: remote))
        return true
    }
}
