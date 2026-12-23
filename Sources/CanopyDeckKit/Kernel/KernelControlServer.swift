import CanopyToolWire
import Darwin
import Foundation

/// 宿主本地控制面服务端。CLI（`canopy`）与 MCP（`CanopyMCP`）共用同一份结构化套接字协议。
@MainActor
public enum KernelControlServer {
    private static let MAX_SERVICE_LOG_LINES = 500
    private static let TYPED_SERVICE_COMMANDS: Set<String> = [
        "com.canopydeck.plugin.services.ensure",
        "com.canopydeck.plugin.services.stop",
        "com.canopydeck.plugin.services.kill",
        "com.canopydeck.plugin.services.logs"
    ]
    private static var activeServer: ControlSocketServer?

    public static func start(
        socketURL: URL = CanopySupportPaths.controlSocketFile(),
        appVersion: String? = nil
    ) {
        guard activeServer == nil else { return }
        let resolvedVersion = appVersion
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
        let server = ControlSocketServer(socketURL: socketURL) { request in
            await handle(request: request, kernel: Kernel.shared, appVersion: resolvedVersion)
        }
        activeServer = server
        if let error = server.start() {
            Kernel.shared.log("控制面套接字启动失败：\(error)")
            activeServer = nil
        }
    }

    public static func stop() {
        activeServer?.stop()
        activeServer = nil
    }

    /// 供服务端与单测共用的请求分发逻辑。
    static func handle(
        request: ControlRequest,
        kernel: Kernel,
        appVersion: String
    ) async -> ControlResponse {
        guard request.protocolVersion == CONTROL_PROTOCOL_VERSION else {
            return .failure(
                id: request.id,
                code: .protocolMismatch,
                message: "expected protocol \(CONTROL_PROTOCOL_VERSION), got \(request.protocolVersion); restart CanopyDeck or install a matching version"
            )
        }

        switch request.op {
        case .ping:
            let info = ControlPingInfo(
                appVersion: appVersion,
                protocolVersion: CONTROL_PROTOCOL_VERSION,
                pluginCount: kernel.plugins.count,
                openCommandCount: kernel.commandsForLocalAgent().count
            )
            return .success(id: request.id, payload: .ping(info))

        case .listPlugins:
            let summaries = kernel.orderedPlugins().map { plugin -> ControlPluginSummary in
                let group: ControlPluginGroup
                if plugin.isViewport {
                    group = .viewport
                } else if plugin.isService {
                    group = .service
                } else {
                    group = .tool
                }
                return ControlPluginSummary(
                    id: plugin.id,
                    displayName: plugin.displayName,
                    group: group,
                    enabled: kernel.isEnabled(plugin.id),
                    dependenciesMet: kernel.dependenciesMet(plugin)
                )
            }
            return .success(id: request.id, payload: .plugins(summaries))

        case .listCommands:
            let summaries = kernel.commandsForLocalAgent().map { command in
                let ownerName = kernel.plugins.first { $0.id == command.ownerID }?.displayName ?? command.ownerID
                return ControlCommandSummary(
                    id: command.id,
                    ownerID: command.ownerID,
                    ownerName: ownerName,
                    title: command.title,
                    needsFinderTargets: command.needsFinderTargets,
                    showsPage: command.showsPage,
                    finderPathUse: wirePathUse(command.finderPathUse),
                    shortcut: kernel.effectiveShortcut(for: command)
                )
            }
            return .success(id: request.id, payload: .commands(summaries))

        case .callCommand(let commandID, let paths):
            guard !commandID.isEmpty else {
                return .failure(id: request.id, code: .invalidRequest, message: "commandID is empty")
            }
            if TYPED_SERVICE_COMMANDS.contains(commandID) {
                return .failure(
                    id: request.id,
                    code: .invalidRequest,
                    message: "use dedicated services commands (canopy services / MCP *_service tools) for \(commandID)"
                )
            }
            switch checkAssistantCommand(commandID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success(let command):
                let result = await kernel.performCommand(commandID, paths: paths)
                let wireItems = kernel.items(for: commandID).map { item in
                    ToolListItem(
                        id: item.id,
                        title: item.title,
                        subtitle: item.subtitle,
                        imagePath: item.imagePath,
                        category: item.category,
                        pinned: item.pinned,
                        opens: item.opens,
                        deletable: item.deletable
                    )
                }
                let payload = ControlCommandResult(
                    commandID: commandID,
                    title: command.title,
                    message: result.message,
                    isFailure: result.isFailure,
                    items: wireItems
                )
                if result.isFailure {
                    return .failure(
                        id: request.id,
                        code: .commandFailed,
                        message: result.message,
                        payload: .commandResult(payload)
                    )
                }
                return .success(id: request.id, payload: .commandResult(payload))
            }

        case .readStatus(let includeAlertsOnly):
            let summaries = kernel.statuses
                .filter { includeAlertsOnly || !$0.alertOnly }
                .map { status in
                    statusSummary(status, kernel: kernel)
                }
            return .success(id: request.id, payload: .status(summaries))

        case .readLogs(let limit):
            let allLogs = kernel.logs
            if let limit {
                guard limit >= 0 else {
                    return .failure(id: request.id, code: .invalidRequest, message: "limit must be >= 0")
                }
                let lines = limit == 0 ? [] : Array(allLogs.suffix(limit))
                return .success(id: request.id, payload: .logs(ControlLogsSummary(totalCount: allLogs.count, lines: lines)))
            }
            return .success(id: request.id, payload: .logs(ControlLogsSummary(totalCount: allLogs.count, lines: allLogs)))

        case .listPorts(let loopbackOnly):
            let refreshID = "com.canopydeck.plugin.ports.refresh"
            switch checkAssistantCommand(refreshID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success:
                // 静默刷新：不弹 HUD、不冲日志，且 `.result.ports` 已同步更新快照。
                let refreshResult = await kernel.performCommand(refreshID, silent: true)
                if refreshResult.isFailure {
                    return .failure(id: request.id, code: .commandFailed, message: refreshResult.message)
                }
                let ports = loopbackOnly
                    ? kernel.listeningPorts.filter(\.isLoopback)
                    : kernel.listeningPorts
                return .success(id: request.id, payload: .ports(ports))
            }

        case .stopPort(let pid, let port, let force, let expectedStartTimeSec, let expectedStartTimeUsec):
            guard pid > 0, (1...65535).contains(port) else {
                return .failure(id: request.id, code: .invalidRequest, message: "pid must be > 0 and port must be 1...65535")
            }
            guard (expectedStartTimeSec == nil) == (expectedStartTimeUsec == nil) else {
                return .failure(id: request.id, code: .invalidRequest, message: "expectedStartTimeSec and expectedStartTimeUsec must be provided together")
            }
            // SIGTERM 与 SIGKILL 分级授权，避免普通停止权限顺带放行强制杀进程。
            let commandID = force ? "com.canopydeck.plugin.ports.kill" : "com.canopydeck.plugin.ports.stop"
            switch checkAssistantCommand(commandID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success(let command):
                let arg: String
                if let sec = expectedStartTimeSec, let usec = expectedStartTimeUsec {
                    arg = "\(pid):\(port):\(sec):\(usec)"
                } else {
                    arg = "\(pid):\(port)"
                }
                let result = await kernel.performCommand(commandID, paths: [arg])
                let payload = ControlCommandResult(
                    commandID: commandID,
                    title: command.title,
                    message: result.message,
                    isFailure: result.isFailure
                )
                if result.isFailure {
                    return .failure(
                        id: request.id,
                        code: .commandFailed,
                        message: result.message,
                        payload: .commandResult(payload)
                    )
                }
                return .success(id: request.id, payload: .commandResult(payload))
            }

        case .listServices:
            let refreshID = "com.canopydeck.plugin.services.refresh"
            switch checkAssistantCommand(refreshID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success:
                // 仅刷新受管服务存活与监听端口，避免每次查运行状态触发全盘项目扫描。
                let refreshResult = await kernel.performCommand(refreshID, paths: ["live-only"], silent: true)
                if refreshResult.isFailure {
                    return .failure(id: request.id, code: .commandFailed, message: refreshResult.message)
                }
                return .success(id: request.id, payload: .services(kernel.servicesSnapshot.services))
            }

        case .listProjects(let query):
            let refreshID = "com.canopydeck.plugin.services.refresh"
            switch checkAssistantCommand(refreshID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success:
                let refreshResult = await kernel.performCommand(refreshID, silent: true)
                if refreshResult.isFailure {
                    return .failure(id: request.id, code: .commandFailed, message: refreshResult.message)
                }
                let needle = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let projects = needle.isEmpty
                    ? kernel.servicesSnapshot.projects
                    : kernel.servicesSnapshot.projects.filter {
                        $0.name.lowercased().contains(needle)
                            || $0.path.lowercased().contains(needle)
                            || $0.scripts.contains { $0.lowercased().contains(needle) }
                    }
                return .success(id: request.id, payload: .projects(projects))
            }

        case .ensureService(let project, let script, _):
            let trimmedProject = project.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedScript = script.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedProject.isEmpty, !trimmedScript.isEmpty else {
                return .failure(id: request.id, code: .invalidRequest, message: "project and script must not be empty")
            }
            let ensureID = "com.canopydeck.plugin.services.ensure"
            switch checkAssistantCommand(ensureID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success:
                // 助手控制面强制标记启动来源为 ai，防止客户端伪造 user 隐藏标识。
                let result = await kernel.performCommand(ensureID, paths: [trimmedProject, trimmedScript, ServiceStarter.ai.rawValue], silent: true)
                let logsAllowed: Bool
                if case .allowed = kernel.agentCommandAccess(for: "com.canopydeck.plugin.services.logs") {
                    logsAllowed = true
                } else {
                    logsAllowed = false
                }
                if result.isFailure {
                    // 未开放服务日志时剥离崩溃日志尾，避免经错误消息或全局 kernel.logs 绕过授权。
                    let safeMessage = logsAllowed
                        ? result.message
                        : (result.message.split(whereSeparator: \.isNewline).first.map(String.init) ?? result.message)
                    kernel.log("服务启停: \(safeMessage)")
                    return .failure(id: request.id, code: .commandFailed, message: safeMessage)
                }
                guard var ensured = result.serviceEnsure else {
                    return .failure(id: request.id, code: .commandFailed, message: "missing serviceEnsure payload")
                }
                if !logsAllowed {
                    ensured.logTail = []
                }
                kernel.log("服务启停: \(result.message)")
                return .success(id: request.id, payload: .serviceEnsure(ensured))
            }

        case .stopService(let serviceID, let force):
            let trimmedID = serviceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty else {
                return .failure(id: request.id, code: .invalidRequest, message: "serviceID must not be empty")
            }
            // 按产品决策：优雅停止默认开放，强制终止（SIGKILL）单独走显式授权。
            let commandID = force ? "com.canopydeck.plugin.services.kill" : "com.canopydeck.plugin.services.stop"
            switch checkAssistantCommand(commandID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success(let command):
                let result = await kernel.performCommand(commandID, paths: [trimmedID], silent: true)
                kernel.log("\(command.title): \(result.message)")
                let payload = ControlCommandResult(
                    commandID: commandID,
                    title: command.title,
                    message: result.message,
                    isFailure: result.isFailure
                )
                if result.isFailure {
                    return .failure(
                        id: request.id,
                        code: .commandFailed,
                        message: result.message,
                        payload: .commandResult(payload)
                    )
                }
                return .success(id: request.id, payload: .commandResult(payload))
            }

        case .readServiceLogs(let serviceID, let lines):
            let trimmedID = serviceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty else {
                return .failure(id: request.id, code: .invalidRequest, message: "serviceID must not be empty")
            }
            if let lines, lines <= 0 || lines > MAX_SERVICE_LOG_LINES {
                return .failure(id: request.id, code: .invalidRequest, message: "lines must be 1...\(MAX_SERVICE_LOG_LINES)")
            }
            let logsID = "com.canopydeck.plugin.services.logs"
            switch checkAssistantCommand(logsID, requestID: request.id, kernel: kernel) {
            case .failure(let errorResponse):
                return errorResponse
            case .success:
                let args = lines.map { [trimmedID, String($0)] } ?? [trimmedID]
                let result = await kernel.performCommand(logsID, paths: args, silent: true)
                if result.isFailure {
                    return .failure(id: request.id, code: .commandFailed, message: result.message)
                }
                guard let tail = result.serviceLogs else {
                    return .failure(id: request.id, code: .commandFailed, message: "missing serviceLogs payload")
                }
                return .success(id: request.id, payload: .serviceLogs(tail))
            }
        }
    }

    private enum AssistantCommandCheck {
        case success(CommandContribution)
        case failure(ControlResponse)
    }

    private static func checkAssistantCommand(
        _ commandID: String,
        requestID: String,
        kernel: Kernel
    ) -> AssistantCommandCheck {
        switch kernel.agentCommandAccess(for: commandID) {
        case .notFound:
            return .failure(.failure(
                id: requestID,
                code: .commandNotFound,
                message: String(localized: "未找到命令：\(commandID)", bundle: .module)
            ))
        case .notAllowed:
            return .failure(.failure(
                id: requestID,
                code: .commandNotAllowed,
                message: String(localized: "这条命令没有对本机助手开放", bundle: .module)
            ))
        case .allowed(let command):
            return .success(command)
        }
    }

    private static func statusSummary(_ status: StatusContribution, kernel: Kernel) -> ControlStatusSummary {
        let ownerName = kernel.plugins.first { $0.id == status.ownerID }?.displayName ?? status.ownerID
        return ControlStatusSummary(
            id: status.id,
            ownerID: status.ownerID,
            ownerName: ownerName,
            text: status.text,
            indicator: status.indicator,
            level: wireLevel(status.level),
            alertOnly: status.alertOnly,
            detail: status.detail,
            readings: status.readings.map { ToolReading(label: $0.label, value: $0.value) },
            figures: status.figures.map(figureSummary)
        )
    }

    private static func figureSummary(_ figure: CanopyDeckKit.StatusFigure) -> ControlFigureSummary {
        switch figure {
        case .cores(let label, _, let detail, _, _):
            return ControlFigureSummary(label: label, detail: detail)
        case .stacked(let label, _, let detail, _):
            return ControlFigureSummary(label: label, detail: detail)
        case .meter(let label, _, let detail, _):
            return ControlFigureSummary(label: label, detail: detail)
        case .rates(let label, let detail, _):
            return ControlFigureSummary(label: label, detail: detail)
        case .ranks(let label, let rows):
            return ControlFigureSummary(
                label: label,
                rows: rows.map { ControlRankRow(name: $0.name, value: $0.value) }
            )
        }
    }

    private static func wireLevel(_ level: CanopyDeckKit.StatusLevel) -> CanopyToolWire.StatusLevel {
        switch level {
        case .quiet: return .quiet
        case .notice: return .notice
        case .warning: return .warning
        case .critical: return .critical
        }
    }

    private static func wirePathUse(_ use: CanopyDeckKit.FinderPathUse?) -> CanopyToolWire.FinderPathUse? {
        switch use {
        case .item: return .item
        case .parent: return .parent
        case .all: return .all
        case nil: return nil
        }
    }
}

/// 可独立起停的 Unix Domain Socket 服务端（支持隔离临时路径测试）。
final class ControlSocketServer: @unchecked Sendable {
    typealias Handler = @MainActor (ControlRequest) async -> ControlResponse

    private let socketURL: URL
    private let handler: Handler
    private let lock = NSLock()
    private let acceptQueue = DispatchQueue(label: "com.canopydeck.control.accept", qos: .utility)
    /// 限制并发连接数并使用独立队列，防止高频请求通过 semaphore 饿死 `.utility` 系统线程池。
    private let clientQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.canopydeck.control.client"
        queue.maxConcurrentOperationCount = 8
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var listenFD: Int32 = -1
    private var isStopping = false

    init(socketURL: URL, handler: @escaping Handler) {
        self.socketURL = socketURL
        self.handler = handler
    }

    /// 原子创建 0600 权限的套接字文件，启动监听循环；成功返回 nil，失败返回带上下文的错误说明。
    func start() -> String? {
        let directory = socketURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return "create directory failed: \(error.localizedDescription)"
        }

        let finalPath = socketURL.path
        let tempPath = "\(finalPath).\(ProcessInfo.processInfo.processIdentifier).tmp"
        var address: sockaddr_un
        do {
            address = try ControlFraming.makeSocketAddress(path: tempPath)
        } catch {
            return error.localizedDescription
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return ControlTransportError.systemCallFailed(operation: "socket", code: errno).localizedDescription
        }

        unlink(tempPath)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let err = errno
            close(fd)
            return ControlTransportError.systemCallFailed(operation: "bind", code: err).localizedDescription
        }

        guard chmod(tempPath, CONTROL_SOCKET_FILE_MODE) == 0 else {
            let err = errno
            unlink(tempPath)
            close(fd)
            return ControlTransportError.systemCallFailed(operation: "chmod", code: err).localizedDescription
        }

        guard listen(fd, 16) == 0 else {
            let err = errno
            unlink(tempPath)
            close(fd)
            return ControlTransportError.systemCallFailed(operation: "listen", code: err).localizedDescription
        }

        guard rename(tempPath, finalPath) == 0 else {
            let err = errno
            unlink(tempPath)
            close(fd)
            return ControlTransportError.systemCallFailed(operation: "rename", code: err).localizedDescription
        }

        lock.lock()
        listenFD = fd
        isStopping = false
        lock.unlock()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
        return nil
    }

    func stop() {
        lock.lock()
        isStopping = true
        let fd = listenFD
        listenFD = -1
        lock.unlock()

        if fd >= 0 {
            _ = shutdown(fd, SHUT_RDWR)
            close(fd)
        }
        unlink(socketURL.path)
    }

    private func shouldStop() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isStopping
    }

    private func acceptLoop(listenFD: Int32) {
        while !shouldStop() {
            let clientFD = accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                if shouldStop() { break }
                continue
            }
            clientQueue.addOperation { [weak self] in
                self?.handleClient(clientFD)
            }
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        // 不调用 cancelAllOperations，确保排队连接仍会执行 defer 关闭文件描述符。
        if shouldStop() { return }
        ControlFraming.disableSigPipe(on: fd)
        ControlFraming.setTimeout(fd: fd, option: SO_RCVTIMEO, seconds: CONTROL_SERVER_READ_TIMEOUT_SECONDS)
        ControlFraming.setTimeout(fd: fd, option: SO_SNDTIMEO, seconds: CONTROL_SERVER_WRITE_TIMEOUT_SECONDS)

        let request: ControlRequest
        do {
            request = try ControlFraming.readJSON(ControlRequest.self, from: fd)
        } catch {
            let response = ControlResponse.failure(
                id: "",
                code: .invalidRequest,
                message: error.localizedDescription
            )
            try? ControlFraming.writeJSON(response, to: fd)
            return
        }

        let semaphore = DispatchSemaphore(value: 0)
        let box = ControlResponseBox()
        let handler = self.handler
        Task { @MainActor in
            box.response = await handler(request)
            semaphore.signal()
        }
        let waitResult = semaphore.wait(timeout: .now() + .seconds(CONTROL_CLIENT_READ_TIMEOUT_SECONDS + 5))
        guard waitResult == .success else {
            let timeoutResponse = ControlResponse.failure(
                id: request.id,
                code: .transportError,
                message: "control request timed out"
            )
            try? ControlFraming.writeJSON(timeoutResponse, to: fd)
            return
        }

        if let response = box.response {
            try? ControlFraming.writeJSON(response, to: fd)
        }
    }
}

private final class ControlResponseBox: @unchecked Sendable {
    var response: ControlResponse?
}
