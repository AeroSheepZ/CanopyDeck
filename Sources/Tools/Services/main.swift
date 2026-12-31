import AppKit
import CanopyToolWire
import Darwin
import Foundation
import ServicesCore

/// 独立开发服务启动器工具进程。扫描用户配置目录并托管开发服务进程组（含自定义前台命令）。
enum ServicesToolMain {
    static let pluginID = "com.canopydeck.plugin.services"
    static let panelID = "com.canopydeck.plugin.services.panel"
    static let statusID = "com.canopydeck.plugin.services.status"
    static let refreshCommandID = "com.canopydeck.plugin.services.refresh"
    static let ensureCommandID = "com.canopydeck.plugin.services.ensure"
    static let restartCommandID = "com.canopydeck.plugin.services.restart"
    static let stopCommandID = "com.canopydeck.plugin.services.stop"
    static let killCommandID = "com.canopydeck.plugin.services.kill"
    static let logsCommandID = "com.canopydeck.plugin.services.logs"
    static let exitDismissCommandID = AssistantCommandPolicy.servicesExitDismiss
    static let openCommandID = "com.canopydeck.plugin.services.open"

    /// 后台轮询服务存活与监听端口的间隔（秒）。
    static let SERVICE_POLL_INTERVAL: TimeInterval = 3.0
    static let SHUTDOWN_WAIT_SECONDS: TimeInterval = 2.0
    static let SHUTDOWN_FAST_WAIT_SECONDS: TimeInterval = 0.5

    static func main() {
        let rootURL = parseStateDirArgument(CommandLine.arguments)
            ?? CanopySupportPaths.servicesDirectory()

        let peer = ToolPeer.stdio()
        // 快慢分离：元信息读取/打开与 3s 定时器走 fastQueue，日志 grep/增量读走独立 logQueue，启停阻塞走 actionQueue。
        let fastQueue = DispatchQueue(label: "com.canopydeck.services.fast", qos: .utility)
        let logQueue = DispatchQueue(label: "com.canopydeck.services.logs", qos: .utility)
        let actionQueue = DispatchQueue(label: "com.canopydeck.services.action", qos: .userInitiated, attributes: .concurrent)
        let actionGroup = DispatchGroup()
        let stopFlag = AtomicStopFlag()
        let supervisor = ServiceSupervisor(rootURL: rootURL, localizationBundle: .module)
        let state = PublishedState()

        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("开发服务", bundle: .module),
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
                // 与优雅停止同级，默认对本机助手开放；需同时具备 ensure/stop 授权才允许经控制面重启。
                ToolCommandSpec(
                    id: restartCommandID,
                    title: ProcessLocalization.string("重启服务", bundle: .module),
                    systemImage: "arrow.triangle.2.circlepath",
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
                    id: exitDismissCommandID,
                    title: ProcessLocalization.string("忽略退出记录", bundle: .module),
                    systemImage: "checkmark.circle",
                    listed: false,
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
                    title: ProcessLocalization.string("开发服务", bundle: .module),
                    systemImage: "play.rectangle.on.rectangle",
                    toolbarCommandID: refreshCommandID,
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

        // 接管 SIGTERM，避免宿主在重启/停启落盘窗口强杀本进程；用一次性门控与有界等待避免双退出或永久阻塞。
        signal(SIGTERM, SIG_IGN)
        let shutdownGuard = ShutdownGuard()
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: DispatchQueue.global(qos: .userInitiated))
        let shutdownAndExit: @Sendable () -> Void = {
            guard shutdownGuard.beginShutdown() else { return }
            stopFlag.markStopping()
            timer.cancel()
            _ = actionGroup.wait(timeout: .now() + SHUTDOWN_WAIT_SECONDS)
            let drainGroup = DispatchGroup()
            drainGroup.enter()
            fastQueue.async { drainGroup.leave() }
            drainGroup.enter()
            logQueue.async { drainGroup.leave() }
            _ = drainGroup.wait(timeout: .now() + SHUTDOWN_FAST_WAIT_SECONDS)
            exit(0)
        }
        termSource.setEventHandler(handler: shutdownAndExit)
        termSource.resume()

        while let message = peer.next() {
            switch message {
            case .scanDirectories(let directories):
                fastQueue.async {
                    guard !stopFlag.isStopping else { return }
                    let versioned = supervisor.updateScanDirectories(directories)
                    _ = state.emitSnapshot(versioned, onlyIfChanged: false, peer: peer)
                }
            case .customServices(let specs):
                fastQueue.async {
                    guard !stopFlag.isStopping else { return }
                    let outcome = supervisor.updateCustomServices(specs)
                    if outcome.rejectedCount > 0 {
                        _ = peer.send(.log(ProcessLocalization.string("已忽略 %lld 条无效或重复的自定义服务配置", bundle: .module, outcome.rejectedCount)))
                    }
                    _ = state.emitSnapshot(outcome.versioned, onlyIfChanged: false, peer: peer)
                }
            case .perform(let requestID, let commandID, let paths):
                let isSlow = (commandID == ensureCommandID || commandID == restartCommandID || commandID == stopCommandID || commandID == killCommandID)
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
                } else if commandID == logsCommandID {
                    logQueue.async {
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
                // 退出工具进程时绝不终止受管开发服务；预留 2s 让在途 ensure/restart 完成落盘后再退出。
                termSource.cancel()
                shutdownAndExit()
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
                allowSnapshotDropOnOversize: false,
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
                let message: String
                if ensured.reused {
                    message = ProcessLocalization.string("已复用 %@（%@）", bundle: .module, ensured.service.projectName, ensured.service.script)
                } else if ensured.completedExit != nil {
                    message = ProcessLocalization.string("已完成 %@（%@）", bundle: .module, ensured.service.projectName, ensured.service.script)
                } else {
                    message = ProcessLocalization.string("已启动 %@（%@）", bundle: .module, ensured.service.projectName, ensured.service.script)
                }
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
                // 早退失败时可能已写入 recentExits 并移除 recordsByID，随响应同步快照避免 UI 滞留「启动中」。
                let versioned = supervisor.liveOnlySnapshotVersioned()
                _ = state.emitResult(
                    requestID: requestID,
                    message: errorMessage,
                    versionedSnapshot: versioned,
                    serviceEnsure: nil,
                    isFailure: true,
                    peer: peer
                )
            }

        case restartCommandID:
            guard paths.count == 1, let serviceID = paths.first, !serviceID.isEmpty else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("请提供服务标识", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            switch supervisor.restart(serviceID: serviceID, isStopping: { stopFlag.isStopping }) {
            case .ok(let ensured, let versioned):
                let message = ensured.completedExit != nil
                    ? ProcessLocalization.string("已完成 %@（%@）", bundle: .module, ensured.service.projectName, ensured.service.script)
                    : ProcessLocalization.string("已重启 %@（%@）", bundle: .module, ensured.service.projectName, ensured.service.script)
                _ = state.emitResult(
                    requestID: requestID,
                    message: message,
                    versionedSnapshot: versioned,
                    serviceEnsure: ensured,
                    isFailure: false,
                    peer: peer
                )
            case .failure(let errorMessage):
                // 旧实例可能已被终止而新实例失败，把实时快照与 L1 指标随 .result 同步带回避免界面残留。
                let versioned = supervisor.liveOnlySnapshotVersioned()
                _ = state.emitResult(
                    requestID: requestID,
                    message: errorMessage,
                    versionedSnapshot: versioned,
                    serviceEnsure: nil,
                    isFailure: true,
                    peer: peer
                )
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
                // 校验失败时 Supervisor 可能已清理失效记录，随 .result 同步最新快照与 L1 状态。
                let versioned = supervisor.liveOnlySnapshotVersioned()
                _ = state.emitResult(
                    requestID: requestID,
                    message: errorMessage,
                    versionedSnapshot: versioned,
                    serviceEnsure: nil,
                    isFailure: true,
                    peer: peer
                )
            }

        case logsCommandID:
            guard (1...5).contains(paths.count),
                  let serviceID = paths.first,
                  !serviceID.isEmpty else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("参数格式应为 serviceID 及可选行数、偏移、关键词、令牌", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            var requestedLines: Int?
            if paths.count >= 2 && !paths[1].isEmpty {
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
            var sinceOffset: UInt64?
            if paths.count >= 3 && !paths[2].isEmpty {
                guard let parsedOffset = UInt64(paths[2]) else {
                    peer.send(.result(
                        requestID: requestID,
                        message: ProcessLocalization.string("日志偏移必须为非负整数", bundle: .module),
                        items: [],
                        isFailure: true
                    ))
                    return
                }
                sinceOffset = parsedOffset
            }
            let grep: String? = (paths.count >= 4 && !paths[3].isEmpty) ? paths[3] : nil
            let sinceToken: String? = (paths.count >= 5 && !paths[4].isEmpty) ? paths[4] : nil
            switch supervisor.readLogs(
                serviceID: serviceID,
                requestedLines: requestedLines,
                grep: grep,
                sinceOffset: sinceOffset,
                sinceToken: sinceToken
            ) {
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

        case exitDismissCommandID:
            guard paths.count == 1, let serviceID = paths.first, !serviceID.isEmpty else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("请提供服务标识", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            switch supervisor.dismissExit(serviceID: serviceID) {
            case .ok(let message, let versioned):
                _ = state.emitResult(
                    requestID: requestID,
                    message: message,
                    versionedSnapshot: versioned,
                    serviceEnsure: nil,
                    peer: peer
                )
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

private final class ShutdownGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var started = false

    func beginShutdown() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !started else { return false }
        started = true
        return true
    }
}

/// 串行化快照序号校验、发送与 `lastSnapshot` 记录，防止并发队列让旧快照拿到更大 `servicesVersion` 覆盖新快照。
private final class PublishedState: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSequence: UInt64 = 0
    private var lastStatusSequence: UInt64 = 0
    private var lastSnapshot: ServicesSnapshot?
    private var lastStatusLine: ToolStatusLine?
    private var didLogOversizeSnapshot = false

    private static func makeStatusLine(from snapshot: ServicesSnapshot) -> ToolStatusLine {
        let services = snapshot.services
        let exits = snapshot.recentExits
        if services.isEmpty && exits.isEmpty {
            // 空闲且无退出记录时保持 indicator 为空，不制造菜单栏噪音。
            return ToolStatusLine(
                id: ServicesToolMain.statusID,
                text: ProcessLocalization.string("开发服务", bundle: .module),
                systemImage: "play.rectangle.on.rectangle",
                level: .quiet,
                readings: [],
                indicator: ""
            )
        }
        var readings = services.map { service in
            let isOneShot = ProjectScriptClassifier.isOneShotTask(service.script, packageManager: service.packageManager)
            let value = service.ports.first.map { ":\($0.port)" }
                ?? (isOneShot
                    ? ProcessLocalization.string("执行中", bundle: .module)
                    : (service.isStarting
                        ? ProcessLocalization.string("启动中", bundle: .module)
                        : ProcessLocalization.string("运行中", bundle: .module)))
            return ToolReading(
                label: "\(service.projectName) (\(service.script))",
                value: value
            )
        }
        let failures = exits.filter { $0.exitReason.isFailure }
        for exit in exits {
            let reasonText: String
            switch exit.exitReason {
            case .completed:
                reasonText = ProcessLocalization.string("已完成 %llds", bundle: .module, exit.durationSeconds)
            case .exitedNonZero:
                reasonText = "exit \(exit.exitCode ?? -1)"
            case .signaled:
                reasonText = "sig \(exit.signal ?? -1)"
            case .exitedUnknown:
                reasonText = ProcessLocalization.string("已退出", bundle: .module)
            }
            readings.append(ToolReading(
                label: "\(exit.projectName) (\(exit.script))",
                value: reasonText
            ))
        }
        let hasWarning = !failures.isEmpty
        let text: String
        if hasWarning {
            text = ProcessLocalization.string("开发服务（异常退出 %lld）", bundle: .module, failures.count)
        } else if !services.isEmpty {
            text = ProcessLocalization.string("运行中的开发服务", bundle: .module)
        } else {
            text = ProcessLocalization.string("开发服务（已完成 %lld）", bundle: .module, exits.count)
        }
        return ToolStatusLine(
            id: ServicesToolMain.statusID,
            text: text,
            systemImage: "play.rectangle.on.rectangle",
            level: hasWarning ? .warning : .quiet,
            readings: readings,
            // L1 仅显示真实运行中服务数；空闲无运行时保持安静，异常退出与已完成任务在 Popover 与 canopy status 中提示。
            indicator: services.isEmpty ? "" : "\(services.count)",
            indicatorLabel: services.isEmpty ? "" : ProcessLocalization.string("服务", bundle: .module)
        )
    }

    private func emitStatusIfNeeded(for snapshot: ServicesSnapshot, sequence: UInt64, peer: ToolPeer) {
        guard sequence > lastStatusSequence else { return }
        let next = Self.makeStatusLine(from: snapshot)
        if lastStatusLine == next {
            lastStatusSequence = sequence
            return
        }
        if peer.send(.status(next)) {
            lastStatusLine = next
            lastStatusSequence = sequence
        }
    }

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
            emitStatusIfNeeded(for: versioned.snapshot, sequence: versioned.sequence, peer: peer)
            return true
        }
        guard peer.send(.servicesSnapshot(versioned.snapshot)) else {
            // 快照超过单帧上限时仍推进序号并同步 L1 状态，防止旧并发帧倒灌覆盖。
            lastSequence = versioned.sequence
            emitStatusIfNeeded(for: versioned.snapshot, sequence: versioned.sequence, peer: peer)
            if !didLogOversizeSnapshot {
                didLogOversizeSnapshot = true
                _ = peer.send(.log(ProcessLocalization.string("服务快照超出传输上限（%lld 个项目）", bundle: .module, versioned.snapshot.projects.count)))
            }
            return false
        }
        didLogOversizeSnapshot = false
        lastSequence = versioned.sequence
        lastSnapshot = versioned.snapshot
        emitStatusIfNeeded(for: versioned.snapshot, sequence: versioned.sequence, peer: peer)
        return true
    }

    @discardableResult
    func emitResult(
        requestID: String,
        message: String,
        versionedSnapshot: ServiceSupervisor.VersionedSnapshot,
        serviceEnsure: ServiceEnsureResult?,
        isFailure: Bool = false,
        allowSnapshotDropOnOversize: Bool = true,
        peer: ToolPeer
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let isNewer = versionedSnapshot.sequence > lastSequence
        let attachedSnapshot: ServicesSnapshot? = isNewer ? versionedSnapshot.snapshot : nil
        let statusLine = (versionedSnapshot.sequence > lastStatusSequence)
            ? Self.makeStatusLine(from: versionedSnapshot.snapshot)
            : nil
        if peer.send(.result(
            requestID: requestID,
            message: message,
            items: [],
            isFailure: isFailure,
            servicesSnapshot: attachedSnapshot,
            serviceEnsure: serviceEnsure,
            status: statusLine
        )) {
            if isNewer {
                didLogOversizeSnapshot = false
                lastSequence = versionedSnapshot.sequence
                lastSnapshot = versionedSnapshot.snapshot
            }
            if let statusLine {
                lastStatusLine = statusLine
                lastStatusSequence = versionedSnapshot.sequence
            }
            return true
        }
        // refresh 等读命令必须如实失败，不得静默剥离快照返回过期数据。
        guard allowSnapshotDropOnOversize, attachedSnapshot != nil else {
            return false
        }
        if peer.send(.result(
            requestID: requestID,
            message: message,
            items: [],
            isFailure: isFailure,
            servicesSnapshot: nil,
            serviceEnsure: serviceEnsure,
            status: statusLine
        )) {
            lastSequence = versionedSnapshot.sequence
            if !didLogOversizeSnapshot {
                didLogOversizeSnapshot = true
                _ = peer.send(.log(ProcessLocalization.string("服务快照超出传输上限（%lld 个项目）", bundle: .module, versionedSnapshot.snapshot.projects.count)))
            }
            if let statusLine {
                lastStatusLine = statusLine
                lastStatusSequence = versionedSnapshot.sequence
            }
            return true
        }
        return false
    }
}

ServicesToolMain.main()
