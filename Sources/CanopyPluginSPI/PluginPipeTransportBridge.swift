import Foundation

/// 管道传输层应答载荷
public enum PluginPipeResponse: Codable, Sendable {
    case descriptor(PluginDescriptor)
    case commandResult(PluginCommandResult)
}

/// 管道传输层消息协议（全双工帧消息）
public enum PluginPipeMessage: Codable, Sendable {
    // 宿主 -> 插件请求（双向 RPC，带 requestId）
    case getDescriptor(requestId: String, apiVersion: Int)
    case executeCommand(requestId: String, commandID: PluginCommandID, parameters: [String: String])
    case performAction(requestId: String, action: PluginAction)
    
    // 宿主 -> 插件单向通知
    case onExpand(displayID: UInt32)
    case onCollapse(displayID: UInt32)
    case shutdownRequest
    case applyPreferences(values: PluginPreferenceValues)
    case applyLauncherContext(parameters: [String: String])
    
    // 插件 -> 宿主应答
    case responseSuccess(requestId: String, response: PluginPipeResponse)
    case responseError(requestId: String, message: String)
    
    // 插件 -> 宿主单向通知
    case publishSnapshot(snapshot: PluginSnapshot)
    case requestSurfaceAction(action: PluginSurfaceAction)
    case updateEngaged(engaged: Bool)
    case logEntry(entry: PluginLogEntry)
}

/// 管道帧编码器与解码器（长度前缀 + JSON 负载）
public enum PluginPipeFraming {
    public static let LENGTH_PREFIX_BYTES = MemoryLayout<UInt32>.size

    public static func write(message: PluginPipeMessage, to handle: FileHandle) throws {
        let payload = try PluginJSONCoding.encode(message)
        try writeFrame(payload: payload, to: handle)
    }

    public static func writeFrame(payload: Data, to handle: FileHandle) throws {
        guard payload.count > 0, payload.count <= Int(CanopyPluginXPCConstants.ENDPOINT_FRAME_MAX_BYTES) else {
            throw CanopyPluginXPCError.invalidResponse
        }
        var length = UInt32(payload.count).bigEndian
        var packet = Data(bytes: &length, count: LENGTH_PREFIX_BYTES)
        packet.append(payload)
        try handle.write(contentsOf: packet)
    }

    public static func readMessage(from handle: FileHandle) throws -> PluginPipeMessage? {
        guard let payload = try readFramePayload(from: handle) else { return nil }
        return try PluginJSONCoding.decode(PluginPipeMessage.self, from: payload)
    }

    /// 读满一帧负载。对端关闭时返回 nil。长度越界直接拒绝，不按声明分配。
    public static func readFramePayload(from handle: FileHandle) throws -> Data? {
        guard let lengthData = try handle.read(upToCount: LENGTH_PREFIX_BYTES),
              lengthData.count == LENGTH_PREFIX_BYTES else {
            return nil
        }
        let length = lengthData.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        guard length > 0, length <= CanopyPluginXPCConstants.ENDPOINT_FRAME_MAX_BYTES else {
            throw CanopyPluginXPCError.invalidResponse
        }
        var buffer = Data()
        buffer.reserveCapacity(Int(length))
        while buffer.count < Int(length) {
            let needed = Int(length) - buffer.count
            guard let chunk = try handle.read(upToCount: needed), !chunk.isEmpty else {
                return nil
            }
            buffer.append(chunk)
        }
        return buffer
    }
}

// MARK: - 宿主端管道传输代理

actor PipeHostChannel {
    private let writeHandle: FileHandle
    private var pendingContinuations: [String: CheckedContinuation<PluginPipeResponse, any Error>] = [:]
    
    init(writeHandle: FileHandle) {
        self.writeHandle = writeHandle
    }
    
    func send(message: PluginPipeMessage) throws {
        try PluginPipeFraming.write(message: message, to: writeHandle)
    }
    
    func registerContinuation(_ continuation: CheckedContinuation<PluginPipeResponse, any Error>, for requestId: String) {
        pendingContinuations[requestId] = continuation
    }
    
    func complete(requestId: String, with result: Result<PluginPipeResponse, any Error>) {
        if let continuation = pendingContinuations.removeValue(forKey: requestId) {
            continuation.resume(with: result)
        }
    }
    
    func cancelContinuation(for requestId: String) {
        if let continuation = pendingContinuations.removeValue(forKey: requestId) {
            continuation.resume(throwing: CanopyPluginXPCError.timeout)
        }
    }
    
    func failAll(error: any Error) {
        for (_, continuation) in pendingContinuations {
            continuation.resume(throwing: error)
        }
        pendingContinuations.removeAll()
    }
}

/// 宿主端管道客户端代理（运行于宿主进程：封装子进程标准输入输出为类型安全 CanopyPluginService）
public final class PluginPipeHostTransport: CanopyPluginService, @unchecked Sendable {
    private let channel: PipeHostChannel
    private let readHandle: FileHandle
    private let timeoutInterval: TimeInterval
    private var listenTask: Task<Void, Never>?
    
    public var onPublishSnapshot: (@Sendable (PluginSnapshot) -> Void)?
    public var onRequestSurfaceAction: (@Sendable (PluginSurfaceAction) -> Void)?
    public var onUpdateEngaged: (@Sendable (Bool) -> Void)?
    public var onLogEntry: (@Sendable (PluginLogEntry) -> Void)?
    public var onDisconnect: (@Sendable () -> Void)?
    
    public init(readHandle: FileHandle, writeHandle: FileHandle, timeoutInterval: TimeInterval = CanopyPluginXPCConstants.CALL_TIMEOUT) {
        self.readHandle = readHandle
        self.channel = PipeHostChannel(writeHandle: writeHandle)
        self.timeoutInterval = timeoutInterval
        startListening()
    }
    
    deinit {
        listenTask?.cancel()
    }
    
    private func startListening() {
        listenTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                do {
                    guard let message = try PluginPipeFraming.readMessage(from: self.readHandle) else {
                        await self.channel.failAll(error: CanopyPluginXPCError.remoteError)
                        self.onDisconnect?()
                        break
                    }
                    await self.handleIncomingMessage(message)
                } catch {
                    await self.channel.failAll(error: error)
                    self.onDisconnect?()
                    break
                }
            }
        }
    }
    
    private func handleIncomingMessage(_ message: PluginPipeMessage) async {
        switch message {
        case .responseSuccess(let requestId, let response):
            await channel.complete(requestId: requestId, with: .success(response))
        case .responseError(let requestId, let msg):
            let err = NSError(
                domain: CanopyPluginXPCConstants.errorDomain,
                code: CanopyPluginXPCError.remoteError.rawValue,
                userInfo: [NSLocalizedDescriptionKey: msg]
            )
            await channel.complete(requestId: requestId, with: .failure(err))
        case .publishSnapshot(let snapshot):
            onPublishSnapshot?(snapshot)
        case .requestSurfaceAction(let action):
            onRequestSurfaceAction?(action)
        case .updateEngaged(let engaged):
            onUpdateEngaged?(engaged)
        case .logEntry(let entry):
            onLogEntry?(entry)
        default:
            break
        }
    }
    
    private func sendRPC(makeMessage: @Sendable (String) -> PluginPipeMessage) async throws -> PluginPipeResponse {
        let requestId = UUID().uuidString
        let message = makeMessage(requestId)
        
        return try await withThrowingTaskGroup(of: PluginPipeResponse.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { continuation in
                    Task {
                        await self.channel.registerContinuation(continuation, for: requestId)
                        do {
                            try await self.channel.send(message: message)
                        } catch {
                            await self.channel.complete(requestId: requestId, with: .failure(error))
                        }
                    }
                }
            }
            
            group.addTask { [timeout = self.timeoutInterval] in
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw CanopyPluginXPCError.timeout
            }
            
            do {
                guard let result = try await group.next() else {
                    throw CanopyPluginXPCError.timeout
                }
                group.cancelAll()
                return result
            } catch {
                await self.channel.cancelContinuation(for: requestId)
                group.cancelAll()
                throw error
            }
        }
    }
    
    public func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
        let response = try await sendRPC { .getDescriptor(requestId: $0, apiVersion: apiVersion) }
        guard case .descriptor(let descriptor) = response else {
            throw CanopyPluginXPCError.invalidResponse
        }
        return descriptor
    }
    
    public func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        let response = try await sendRPC { .executeCommand(requestId: $0, commandID: commandID, parameters: parameters) }
        guard case .commandResult(let result) = response else {
            throw CanopyPluginXPCError.invalidResponse
        }
        return result
    }
    
    public func perform(action: PluginAction) async throws -> PluginCommandResult {
        let response = try await sendRPC { .performAction(requestId: $0, action: action) }
        guard case .commandResult(let result) = response else {
            throw CanopyPluginXPCError.invalidResponse
        }
        return result
    }
    
    public func onExpand(displayID: UInt32) {
        Task {
            try? await channel.send(message: .onExpand(displayID: displayID))
        }
    }
    
    public func onCollapse(displayID: UInt32) {
        Task {
            try? await channel.send(message: .onCollapse(displayID: displayID))
        }
    }
    
    public func shutdownRequest() {
        Task {
            try? await channel.send(message: .shutdownRequest)
        }
    }
    
    public func applyPreferences(values: PluginPreferenceValues) {
        Task {
            try? await channel.send(message: .applyPreferences(values: values))
        }
    }

    /// 把偏好帧写完再返回。插件按帧顺序处理，下一条 `execute` 才能读到这份值。
    public func sendPreferences(_ values: PluginPreferenceValues) async {
        try? await channel.send(message: .applyPreferences(values: values))
    }

    public func applyLauncherContext(_ parameters: [String: String]) {
        Task {
            try? await channel.send(message: .applyLauncherContext(parameters: parameters))
        }
    }

    /// 把上下文帧写完再返回，插件按帧顺序刷新常驻摘要。
    public func sendLauncherContext(_ parameters: [String: String]) async {
        try? await channel.send(message: .applyLauncherContext(parameters: parameters))
    }
}

// MARK: - 插件服务端管道传输代理

actor PipeServiceChannel {
    private let writeHandle: FileHandle
    
    init(writeHandle: FileHandle) {
        self.writeHandle = writeHandle
    }
    
    func send(message: PluginPipeMessage) throws {
        try PluginPipeFraming.write(message: message, to: writeHandle)
    }
}

/// 插件服务端管道服务代理（运行于插件子进程：监听标准输入并将请求分发至插件服务实现）
public final class PluginPipeServiceTransport: @unchecked Sendable {
    private let service: any CanopyPluginService
    private let readHandle: FileHandle
    private let channel: PipeServiceChannel
    
    public lazy var hostClient: any PluginHost = PipeHostClient(channel: channel)
    
    public init(
        service: any CanopyPluginService,
        readHandle: FileHandle = .standardInput,
        writeHandle: FileHandle = .standardOutput
    ) {
        self.service = service
        self.readHandle = readHandle
        self.channel = PipeServiceChannel(writeHandle: writeHandle)
    }
    
    public func run() {
        while true {
            do {
                guard let message = try PluginPipeFraming.readMessage(from: readHandle) else {
                    // 宿主关闭管道，插件自律退出
                    break
                }
                handleMessage(message)
            } catch {
                break
            }
        }
    }
    
    private func handleMessage(_ message: PluginPipeMessage) {
        switch message {
        case .getDescriptor(let requestId, let apiVersion):
            Task {
                do {
                    let desc = try await service.descriptor(apiVersion: apiVersion)
                    try await channel.send(message: .responseSuccess(requestId: requestId, response: .descriptor(desc)))
                } catch {
                    try? await channel.send(message: .responseError(requestId: requestId, message: error.localizedDescription))
                }
            }
            
        case .executeCommand(let requestId, let commandID, let parameters):
            Task {
                do {
                    let result = try await service.execute(commandID: commandID, parameters: parameters)
                    try await channel.send(message: .responseSuccess(requestId: requestId, response: .commandResult(result)))
                } catch {
                    try? await channel.send(message: .responseError(requestId: requestId, message: error.localizedDescription))
                }
            }
            
        case .performAction(let requestId, let action):
            Task {
                do {
                    let result = try await service.perform(action: action)
                    try await channel.send(message: .responseSuccess(requestId: requestId, response: .commandResult(result)))
                } catch {
                    try? await channel.send(message: .responseError(requestId: requestId, message: error.localizedDescription))
                }
            }
            
        case .onExpand(let displayID):
            service.onExpand(displayID: displayID)
            
        case .onCollapse(let displayID):
            service.onCollapse(displayID: displayID)
            
        case .shutdownRequest:
            service.shutdownRequest()
            exit(0)
            
        case .applyPreferences(let values):
            service.applyPreferences(values: values)

        case .applyLauncherContext(let parameters):
            service.applyLauncherContext(parameters)
            
        default:
            break
        }
    }
}

private final class PipeHostClient: PluginHost, @unchecked Sendable {
    private let channel: PipeServiceChannel
    
    init(channel: PipeServiceChannel) {
        self.channel = channel
    }
    
    func publish(snapshot: PluginSnapshot) {
        Task {
            try? await channel.send(message: .publishSnapshot(snapshot: snapshot))
        }
    }
    
    func request(surfaceAction: PluginSurfaceAction) {
        Task {
            try? await channel.send(message: .requestSurfaceAction(action: surfaceAction))
        }
    }
    
    func update(engaged: Bool) {
        Task {
            try? await channel.send(message: .updateEngaged(engaged: engaged))
        }
    }
    
    func log(entry: PluginLogEntry) {
        Task {
            try? await channel.send(message: .logEntry(entry: entry))
        }
    }
}
