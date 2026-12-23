import AppKit
import CanopyToolWire
import Darwin
import Foundation

/// 独立前端服务启动器工具进程。扫描用户配置目录并托管开发服务进程组。
enum ServicesToolMain {
    static let pluginID = "com.canopydeck.plugin.services"
    static let panelID = "com.canopydeck.plugin.services.panel"
    static let refreshCommandID = "com.canopydeck.plugin.services.refresh"
    static let ensureCommandID = "com.canopydeck.plugin.services.ensure"
    static let stopCommandID = "com.canopydeck.plugin.services.stop"
    static let killCommandID = "com.canopydeck.plugin.services.kill"
    static let logsCommandID = "com.canopydeck.plugin.services.logs"
    static let openCommandID = "com.canopydeck.plugin.services.open"

    /// 后台轮询服务存活与监听端口的间隔（秒）。
    static let SERVICE_POLL_INTERVAL: TimeInterval = 3.0

    static func main() {
        ProcessLocalization.bootstrapFromEnvironment()
        let rootURL = parseStateDirArgument(CommandLine.arguments)
            ?? CanopySupportPaths.root().appendingPathComponent("Services", isDirectory: true)

        let peer = ToolPeer.stdio()
        // 快慢分离：元信息读取/日志/打开与 3s 定时器走 fastQueue，启停阻塞等待走并发 actionQueue（由 ServiceSupervisor 按 serviceID 细粒度互斥）。
        let fastQueue = DispatchQueue(label: "com.canopydeck.services.fast", qos: .utility)
        let actionQueue = DispatchQueue(label: "com.canopydeck.services.action", qos: .userInitiated, attributes: .concurrent)
        let actionGroup = DispatchGroup()
        let stopFlag = AtomicStopFlag()
        let supervisor = ServiceSupervisor(rootURL: rootURL)
        let state = PublishedState()

        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("前端服务", bundle: .module),
            commands: [
                ToolCommandSpec(
                    id: refreshCommandID,
                    title: ProcessLocalization.string("刷新服务", bundle: .module),
                    systemImage: "arrow.clockwise"
                ),
                ToolCommandSpec(
                    id: ensureCommandID,
                    title: ProcessLocalization.string("启动或复用服务", bundle: .module),
                    systemImage: "play.circle",
                    requiresParameters: true
                ),
                // 按产品决策：优雅停止（SIGTERM，超时升级 SIGKILL）默认对本机助手开放。
                ToolCommandSpec(
                    id: stopCommandID,
                    title: ProcessLocalization.string("停止服务", bundle: .module),
                    systemImage: "stop.circle",
                    requiresParameters: true
                ),
                // 立即强制终止（SIGKILL）仍需在设置窗显式开启。
                ToolCommandSpec(
                    id: killCommandID,
                    title: ProcessLocalization.string("强制终止服务", bundle: .module),
                    systemImage: "xmark.octagon",
                    requiresExplicitAssistantOptIn: true,
                    requiresParameters: true
                ),
                ToolCommandSpec(
                    id: logsCommandID,
                    title: ProcessLocalization.string("读取服务日志", bundle: .module),
                    systemImage: "doc.text",
                    requiresParameters: true
                ),
                ToolCommandSpec(
                    id: openCommandID,
                    title: ProcessLocalization.string("在浏览器打开", bundle: .module),
                    systemImage: "safari",
                    listed: false
                )
            ],
            panels: [
                ToolPanelSpec(
                    id: panelID,
                    title: ProcessLocalization.string("前端服务", bundle: .module),
                    systemImage: "play.rectangle.on.rectangle",
                    services: true
                )
            ]
        )))

        // 启动时先推送已重接管的运行中服务快照。
        fastQueue.async {
            guard !stopFlag.isStopping else { return }
            let versioned = supervisor.refreshSnapshotVersioned(forceProjectRescan: true, liveOnly: false)
            _ = state.emitSnapshot(versioned, onlyIfChanged: false, peer: peer)
        }

        let timer = DispatchSource.makeTimerSource(queue: fastQueue)
        timer.schedule(deadline: .now() + SERVICE_POLL_INTERVAL, repeating: SERVICE_POLL_INTERVAL)
        timer.setEventHandler {
            guard !stopFlag.isStopping else { return }
            let versioned = supervisor.currentSnapshotVersioned()
            _ = state.emitSnapshot(versioned, onlyIfChanged: true, peer: peer)
        }
        timer.resume()

        while let message = peer.next() {
            switch message {
            case .scanDirectories(let directories):
                fastQueue.async {
                    guard !stopFlag.isStopping else { return }
                    let versioned = supervisor.updateScanDirectories(directories)
                    _ = state.emitSnapshot(versioned, onlyIfChanged: false, peer: peer)
                }
            case .perform(let requestID, let commandID, let paths):
                let isSlow = (commandID == ensureCommandID || commandID == stopCommandID || commandID == killCommandID)
                if isSlow {
                    actionGroup.enter()
                    actionQueue.async {
                        defer { actionGroup.leave() }
                        handlePerform(
                            requestID: requestID,
                            commandID: commandID,
                            paths: paths,
                            peer: peer,
                            supervisor: supervisor,
                            state: state,
                            stopFlag: stopFlag
                        )
                    }
                } else {
                    fastQueue.async {
                        handlePerform(
                            requestID: requestID,
                            commandID: commandID,
                            paths: paths,
                            peer: peer,
                            supervisor: supervisor,
                            state: state,
                            stopFlag: stopFlag
                        )
                    }
                }
            case .shutdown:
                // 退出工具进程时绝不终止受管开发服务；预留 2s 让在途 ensure 完成落盘后再退出。
                stopFlag.markStopping()
                timer.cancel()
                _ = actionGroup.wait(timeout: .now() + 2.0)
                fastQueue.sync {}
                exit(0)
            default:
                break
            }
        }
    }

    private static func parseStateDirArgument(_ arguments: [String]) -> URL? {
        guard let index = arguments.firstIndex(of: "--state-dir") else { return nil }
        let valueIndex = index + 1
        guard valueIndex < arguments.count, !arguments[valueIndex].isEmpty else {
            FileHandle.standardError.write(Data("[CanopyServices] --state-dir requires a directory path\n".utf8))
            exit(2)
        }
        var path = arguments[valueIndex]
        guard path.hasPrefix("/") else {
            FileHandle.standardError.write(Data("[CanopyServices] --state-dir must be an absolute path\n".utf8))
            exit(2)
        }
        // 剥离尾随 `/` 再调用 lstat，避免 POSIX lstat 跟随符号链接目标绕过检查。
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        var statBuf = stat()
        if lstat(path, &statBuf) == 0 && (statBuf.st_mode & S_IFMT) != S_IFDIR {
            FileHandle.standardError.write(Data("[CanopyServices] --state-dir must be a real directory (not a symlink)\n".utf8))
            exit(2)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func handlePerform(
        requestID: String,
        commandID: String,
        paths: [String],
        peer: ToolPeer,
        supervisor: ServiceSupervisor,
        state: PublishedState,
        stopFlag: AtomicStopFlag
    ) {
        if stopFlag.isStopping {
            peer.send(.result(
                requestID: requestID,
                message: ProcessLocalization.string("工具正在退出", bundle: .module),
                items: [],
                isFailure: true
            ))
            return
        }

        switch commandID {
        case refreshCommandID:
            let liveOnly = (paths == ["live-only"])
            let versioned = liveOnly
                ? supervisor.liveOnlySnapshotVersioned()
                : supervisor.refreshSnapshotVersioned(forceProjectRescan: true, liveOnly: false)
            let sent = state.emitResult(
                requestID: requestID,
                message: ProcessLocalization.string("共 %lld 个项目，%lld 个运行中", bundle: .module, versioned.snapshot.projects.count, versioned.snapshot.services.count),
                versionedSnapshot: versioned,
                serviceEnsure: nil,
                peer: peer
            )
            if !sent {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("服务快照超出传输上限，无法同步", bundle: .module),
                    items: [],
                    isFailure: true
                ))
            }

        case ensureCommandID:
            guard paths.count == 2 || paths.count == 3 else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("参数格式应为 project、script 及可选来源", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            let source: ServiceStarter
            if paths.count == 3 {
                guard let parsed = ServiceStarter(rawValue: paths[2]) else {
                    peer.send(.result(
                        requestID: requestID,
                        message: ProcessLocalization.string("无效的启动来源 %@", bundle: .module, paths[2]),
                        items: [],
                        isFailure: true
                    ))
                    return
                }
                source = parsed
            } else {
                source = .user
            }
            switch supervisor.ensure(projectQuery: paths[0], script: paths[1], source: source, isStopping: { stopFlag.isStopping }) {
            case .ok(let ensured, let versioned):
                let message = ensured.reused
                    ? ProcessLocalization.string("已复用 %@（%@）", bundle: .module, ensured.service.projectName, ensured.service.script)
                    : ProcessLocalization.string("已启动 %@（%@）", bundle: .module, ensured.service.projectName, ensured.service.script)
                let sent = state.emitResult(
                    requestID: requestID,
                    message: message,
                    versionedSnapshot: versioned,
                    serviceEnsure: ensured,
                    peer: peer
                )
                if !sent {
                    peer.send(.result(
                        requestID: requestID,
                        message: ProcessLocalization.string("服务结果超出传输上限，无法同步", bundle: .module),
                        items: [],
                        isFailure: true
                    ))
                }
            case .failure(let errorMessage):
                peer.send(.result(
                    requestID: requestID,
                    message: errorMessage,
                    items: [],
                    isFailure: true
                ))
            }

        case stopCommandID, killCommandID:
            guard paths.count == 1, let serviceID = paths.first, !serviceID.isEmpty else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("请提供服务标识", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            let force = (commandID == killCommandID)
            switch supervisor.stop(serviceID: serviceID, force: force, isStopping: { stopFlag.isStopping }) {
            case .ok(let message, let versioned):
                let sent = state.emitResult(
                    requestID: requestID,
                    message: message,
                    versionedSnapshot: versioned,
                    serviceEnsure: nil,
                    peer: peer
                )
                if !sent {
                    peer.send(.result(
                        requestID: requestID,
                        message: ProcessLocalization.string("服务快照超出传输上限，无法同步", bundle: .module),
                        items: [],
                        isFailure: true
                    ))
                }
            case .failure(let errorMessage):
                peer.send(.result(
                    requestID: requestID,
                    message: errorMessage,
                    items: [],
                    isFailure: true
                ))
            }

        case logsCommandID:
            guard paths.count == 1 || paths.count == 2,
                  let serviceID = paths.first,
                  !serviceID.isEmpty else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("参数格式应为 serviceID 及可选行数", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            var requestedLines: Int?
            if paths.count == 2 {
                guard let parsed = Int(paths[1]), parsed > 0, parsed <= ServiceSupervisor.MAX_LOG_TAIL_LINES else {
                    peer.send(.result(
                        requestID: requestID,
                        message: ProcessLocalization.string("日志行数必须为 1 到 %lld 的整数", bundle: .module, ServiceSupervisor.MAX_LOG_TAIL_LINES),
                        items: [],
                        isFailure: true
                    ))
                    return
                }
                requestedLines = parsed
            }
            switch supervisor.readLogs(serviceID: serviceID, requestedLines: requestedLines) {
            case .ok(let tail):
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("共 %lld 行日志", bundle: .module, tail.lines.count),
                    items: [],
                    isFailure: false,
                    serviceLogs: tail
                ))
            case .failure(let errorMessage):
                peer.send(.result(
                    requestID: requestID,
                    message: errorMessage,
                    items: [],
                    isFailure: true
                ))
            }

        case openCommandID:
            guard paths.count == 1,
                  let target = paths.first,
                  let url = supervisor.resolveOpenURL(for: target) else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("未找到可打开的服务地址", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            let urlText = url.absoluteString
            DispatchQueue.global(qos: .userInitiated).async {
                let opened = NSWorkspace.shared.open(url)
                peer.send(.result(
                    requestID: requestID,
                    message: opened
                        ? ProcessLocalization.string("已打开 %@", bundle: .module, urlText)
                        : ProcessLocalization.string("无法打开 %@", bundle: .module, urlText),
                    items: [],
                    isFailure: !opened
                ))
            }

        default:
            peer.send(.result(
                requestID: requestID,
                message: ProcessLocalization.string("未知命令", bundle: .module),
                items: [],
                isFailure: true
            ))
        }
    }
}

private final class AtomicStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopping = false

    var isStopping: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopping
    }

    func markStopping() {
        lock.lock()
        stopping = true
        lock.unlock()
    }
}

/// 串行化快照序号校验、发送与 `lastSnapshot` 记录，防止并发队列让旧快照拿到更大 `servicesVersion` 覆盖新快照。
private final class PublishedState: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSequence: UInt64 = 0
    private var lastSnapshot: ServicesSnapshot?

    @discardableResult
    func emitSnapshot(
        _ versioned: ServiceSupervisor.VersionedSnapshot,
        onlyIfChanged: Bool,
        peer: ToolPeer
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard versioned.sequence > lastSequence else { return true }
        if onlyIfChanged, lastSnapshot == versioned.snapshot {
            lastSequence = versioned.sequence
            return true
        }
        guard peer.send(.servicesSnapshot(versioned.snapshot)) else { return false }
        lastSequence = versioned.sequence
        lastSnapshot = versioned.snapshot
        return true
    }

    func emitResult(
        requestID: String,
        message: String,
        versionedSnapshot: ServiceSupervisor.VersionedSnapshot,
        serviceEnsure: ServiceEnsureResult?,
        peer: ToolPeer
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let isNewer = versionedSnapshot.sequence > lastSequence
        let attachedSnapshot: ServicesSnapshot? = isNewer ? versionedSnapshot.snapshot : nil
        guard peer.send(.result(
            requestID: requestID,
            message: message,
            items: [],
            isFailure: false,
            servicesSnapshot: attachedSnapshot,
            serviceEnsure: serviceEnsure
        )) else {
            return false
        }
        if isNewer {
            lastSequence = versionedSnapshot.sequence
            lastSnapshot = versionedSnapshot.snapshot
        }
        return true
    }
}

ServicesToolMain.main()
