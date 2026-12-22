import CanopyToolWire
import Darwin
import Foundation

/// 宿主本地控制面服务端。CLI（`canopy`）与 MCP（`CanopyMCP`）共用同一份结构化套接字协议。
@MainActor
public enum KernelControlServer {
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
                message: "expected protocol \(CONTROL_PROTOCOL_VERSION), got \(request.protocolVersion)"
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
            switch kernel.agentCommandAccess(for: commandID) {
            case .notFound:
                return .failure(
                    id: request.id,
                    code: .commandNotFound,
                    message: String(localized: "未找到命令：\(commandID)", bundle: .module)
                )
            case .notAllowed:
                return .failure(
                    id: request.id,
                    code: .commandNotAllowed,
                    message: String(localized: "这条命令没有对本机助手开放", bundle: .module)
                )
            case .allowed(let command):
                let result = await kernel.performCommand(commandID, paths: paths)
                let wireItems = kernel.items(for: commandID).map { item in
                    ToolListItem(
                        id: item.id,
                        title: item.title,
                        subtitle: item.subtitle,
                        imagePath: item.imagePath,
                        category: item.category,
                        pinned: item.pinned,
                        opens: item.opens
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
    private let clientQueue = DispatchQueue(label: "com.canopydeck.control.client", qos: .utility, attributes: .concurrent)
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
            clientQueue.async { [weak self] in
                self?.handleClient(clientFD)
            }
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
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
        semaphore.wait()

        if let response = box.response {
            try? ControlFraming.writeJSON(response, to: fd)
        }
    }
}

private final class ControlResponseBox: @unchecked Sendable {
    var response: ControlResponse?
}
