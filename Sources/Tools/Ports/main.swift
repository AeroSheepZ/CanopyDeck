import AppKit
import CanopyProcessKit
import CanopyToolWire
import Foundation

/// 独立监听端口工具进程。周期性通过 Darwin `libproc` 扫描当前用户监听 TCP 端口。
enum PortsToolMain {
    static let pluginID = "com.canopydeck.plugin.ports"
    static let panelID = "com.canopydeck.plugin.ports.panel"
    static let refreshCommandID = "com.canopydeck.plugin.ports.refresh"
    static let openCommandID = "com.canopydeck.plugin.ports.open"
    static let stopCommandID = "com.canopydeck.plugin.ports.stop"
    static let killCommandID = "com.canopydeck.plugin.ports.kill"

    /// 后台轮询间隔（秒）。仅在快照变更时向宿主推送面板条目。
    static let PORT_SCAN_INTERVAL: TimeInterval = 5.0
    /// 发送信号后等待内核回收套接字与行内提示展示后再重扫的延时（秒）。
    static let POST_STOP_RESCAN_DELAY: TimeInterval = 0.35

    static let categoryManaged = ProcessLocalization.string("受管", bundle: .module)
    static let categoryDev = ProcessLocalization.string("开发", bundle: .module)
    static let categoryApp = ProcessLocalization.string("应用", bundle: .module)
    static let categorySystem = ProcessLocalization.string("系统", bundle: .module)
    static let lanBadge = ProcessLocalization.string("局域网", bundle: .module)

    static func main() {
        let peer = ToolPeer.stdio()
        let scanQueue = DispatchQueue(label: "com.canopydeck.ports.scan", qos: .utility)
        let stopFlag = AtomicStopFlag()
        let state = PortsState()

        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("端口", bundle: .module),
            commands: [
                ToolCommandSpec(
                    id: refreshCommandID,
                    title: ProcessLocalization.string("刷新端口", bundle: .module),
                    systemImage: "arrow.clockwise"
                ),
                ToolCommandSpec(
                    id: openCommandID,
                    title: ProcessLocalization.string("在浏览器打开", bundle: .module),
                    systemImage: "safari",
                    listed: false
                ),
                ToolCommandSpec(
                    id: stopCommandID,
                    title: ProcessLocalization.string("停止监听进程", bundle: .module),
                    systemImage: "stop.circle",
                    requiresExplicitAssistantOptIn: true,
                    requiresParameters: true
                ),
                ToolCommandSpec(
                    id: killCommandID,
                    title: ProcessLocalization.string("强制终止进程", bundle: .module),
                    systemImage: "xmark.octagon",
                    requiresExplicitAssistantOptIn: true,
                    requiresParameters: true
                )
            ],
            panels: [
                ToolPanelSpec(
                    id: panelID,
                    title: ProcessLocalization.string("端口", bundle: .module),
                    systemImage: "network",
                    searchable: true,
                    categories: [categoryManaged, categoryDev, categoryApp, categorySystem],
                    deleteCommandID: stopCommandID,
                    toolbarCommandID: refreshCommandID,
                    openCommandID: openCommandID,
                    emptyHint: ProcessLocalization.string("没有正在监听的 TCP 端口", bundle: .module),
                    deleteIcon: "stop.circle",
                    deleteHelp: ProcessLocalization.string("停止进程", bundle: .module),
                    showToolbarWhenEmpty: true,
                    confirmsDelete: true
                )
            ]
        )))

        scanQueue.async {
            guard !stopFlag.isStopping else { return }
            _ = publishScan(peer: peer, state: state, forcePush: true, emitPortsFrame: true)
        }

        let timer = DispatchSource.makeTimerSource(queue: scanQueue)
        timer.schedule(deadline: .now() + PORT_SCAN_INTERVAL, repeating: PORT_SCAN_INTERVAL)
        timer.setEventHandler {
            guard !stopFlag.isStopping else { return }
            _ = publishScan(peer: peer, state: state, forcePush: false, emitPortsFrame: true)
        }
        timer.resume()

        while let message = peer.next() {
            switch message {
            case .perform(let requestID, let commandID, let paths):
                scanQueue.async {
                    handlePerform(
                        requestID: requestID,
                        commandID: commandID,
                        paths: paths,
                        peer: peer,
                        state: state,
                        stopFlag: stopFlag,
                        scanQueue: scanQueue
                    )
                }
            case .shutdown:
                // 先置原子停机标志，阻止队列中尚未执行的 stop/kill/refresh 继续运行。
                stopFlag.markStopping()
                timer.cancel()
                scanQueue.sync {}
                exit(0)
            default:
                break
            }
        }
    }

    @discardableResult
    private static func publishScan(
        peer: ToolPeer,
        state: PortsState,
        forcePush: Bool,
        emitPortsFrame: Bool
    ) -> (ports: [ListeningPort], sentOK: Bool) {
        let ports = PortScanner.scanListeningPorts()
        let changed = state.lastPublishedPorts != ports
        state.update(ports)

        if !forcePush && !changed {
            return (ports, true)
        }
        let portsSent = emitPortsFrame ? peer.send(.ports(ports)) : true
        let itemsSent = peer.send(.panelItems(panelID: panelID, items: ports.map(listItem)))
        if portsSent && itemsSent && emitPortsFrame {
            state.lastPublishedPorts = ports
        }
        return (ports, portsSent && itemsSent)
    }

    private static func handlePerform(
        requestID: String,
        commandID: String,
        paths: [String],
        peer: ToolPeer,
        state: PortsState,
        stopFlag: AtomicStopFlag,
        scanQueue: DispatchQueue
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
            // ports 仅随 .result 带回一次，避免同时发 .ports 与 .result 造成双倍序列化与超限风险。
            let scan = publishScan(peer: peer, state: state, forcePush: true, emitPortsFrame: false)
            let userCount = scan.ports.filter { !$0.isSystemProcess }.count
            let sent = peer.send(.result(
                requestID: requestID,
                message: ProcessLocalization.string("共 %lld 个监听端口（%lld 个应用）", bundle: .module, scan.ports.count, userCount),
                items: [],
                isFailure: false,
                ports: scan.ports
            ))
            if sent && scan.sentOK {
                state.lastPublishedPorts = scan.ports
            } else if !sent {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("端口列表超出传输上限，无法同步", bundle: .module),
                    items: [],
                    isFailure: true
                ))
            }

        case openCommandID:
            guard paths.count == 1,
                  let itemID = paths.first,
                  let port = state.entriesByID[itemID],
                  let url = URL(string: port.openURL) else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("未找到对应端口地址", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            // 不在串行扫描队列上阻塞等待外部浏览器启动。
            let openURLText = port.openURL
            DispatchQueue.global(qos: .userInitiated).async {
                let opened = NSWorkspace.shared.open(url)
                peer.send(.result(
                    requestID: requestID,
                    message: opened
                        ? ProcessLocalization.string("已打开 %@", bundle: .module, openURLText)
                        : ProcessLocalization.string("无法打开 %@", bundle: .module, openURLText),
                    items: [],
                    isFailure: !opened
                ))
            }

        case stopCommandID, killCommandID:
            guard paths.count == 1, let raw = paths.first, let target = parseStopTarget(raw) else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("参数格式应为 pid:port", bundle: .module),
                    items: [],
                    isFailure: true
                ))
                return
            }
            let force = (commandID == killCommandID)
            let cachedEntry = state.entriesByID["\(target.pid):\(target.port)"]
            let expectedSec = target.expectedStartTimeSec ?? cachedEntry?.startTimeSec
            let expectedUsec = target.expectedStartTimeUsec ?? cachedEntry?.startTimeUsec
            let outcome = PortProcessKiller.stop(
                pid: target.pid,
                port: target.port,
                force: force,
                expectedStartTimeSec: expectedSec,
                expectedStartTimeUsec: expectedUsec
            )
            let formatted = formatStopOutcome(outcome)
            peer.send(.result(
                requestID: requestID,
                message: formatted.message,
                items: [],
                isFailure: formatted.isFailure
            ))
            if !formatted.isFailure {
                scanQueue.asyncAfter(deadline: .now() + POST_STOP_RESCAN_DELAY) {
                    guard !stopFlag.isStopping else { return }
                    _ = publishScan(peer: peer, state: state, forcePush: false, emitPortsFrame: true)
                }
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

    private static func formatStopOutcome(_ outcome: PortProcessKiller.Outcome) -> (message: String, isFailure: Bool) {
        switch outcome {
        case .sent(let pid, let port, let signalName):
            return (ProcessLocalization.string("已向 %@（:%@）发送 %@", bundle: .module, String(pid), String(port), signalName), false)
        case .invalidTarget:
            return (ProcessLocalization.string("无效的 PID 或端口", bundle: .module), true)
        case .protectedSelfOrAncestor:
            return (ProcessLocalization.string("不能停止 CanopyDeck 自身或祖先进程", bundle: .module), true)
        case .protectedCompanion:
            return (ProcessLocalization.string("不能停止 CanopyDeck 同组进程", bundle: .module), true)
        case .protectedSystem(let pid):
            return (ProcessLocalization.string("已阻止停止系统或受保护进程 %@", bundle: .module, String(pid)), true)
        case .exited(let pid):
            return (ProcessLocalization.string("进程 %@ 已退出", bundle: .module, String(pid)), true)
        case .infoFailed(let pid):
            return (ProcessLocalization.string("无法读取进程 %@ 信息", bundle: .module, String(pid)), true)
        case .permissionDenied(let pid):
            return (ProcessLocalization.string("无权停止其他用户的进程 %@", bundle: .module, String(pid)), true)
        case .identityChanged(let pid):
            return (ProcessLocalization.string("进程 %@ 身份已变化，已取消", bundle: .module, String(pid)), true)
        case .notListening(let pid, let port):
            return (ProcessLocalization.string("进程 %@ 当前未监听端口 %@，已取消", bundle: .module, String(pid), String(port)), true)
        case .killFailed(let pid, let reason):
            return (ProcessLocalization.string("停止进程 %@ 失败：%@", bundle: .module, String(pid), reason), true)
        }
    }

    private struct StopTarget {
        let pid: Int32
        let port: Int
        let expectedStartTimeSec: UInt64?
        let expectedStartTimeUsec: UInt64?
    }

    private static func isPureDigits(_ slice: Substring) -> Bool {
        !slice.isEmpty && slice.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// 严格解析纯数字 `pid:port` 或 `pid:port:startSec:startUsec`，拒绝 `+` 前缀与多余后缀。
    private static func parseStopTarget(_ raw: String) -> StopTarget? {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 4 else { return nil }
        guard isPureDigits(parts[0]), isPureDigits(parts[1]),
              let pid = Int32(parts[0]), pid > 0,
              let port = Int(parts[1]), (1...65535).contains(port) else {
            return nil
        }
        if parts.count == 4 {
            guard isPureDigits(parts[2]), isPureDigits(parts[3]),
                  let sec = UInt64(parts[2]),
                  let usec = UInt64(parts[3]) else {
                return nil
            }
            return StopTarget(pid: pid, port: port, expectedStartTimeSec: sec, expectedStartTimeUsec: usec)
        }
        return StopTarget(pid: pid, port: port, expectedStartTimeSec: nil, expectedStartTimeUsec: nil)
    }

    private static func listItem(_ entry: ListeningPort) -> ToolListItem {
        let bindText = entry.bindAddresses.joined(separator: ",")
        let shortCwd = compactDirectory(entry.workingDirectory)
        var parts = ["PID \(entry.pid)"]
        if !entry.isLoopback {
            parts.append("\(lanBadge) \(bindText)")
        } else {
            parts.append(bindText)
        }
        if !shortCwd.isEmpty {
            parts.append(shortCwd)
        }
        let category: String
        switch entry.category {
        case .managed:
            category = categoryManaged
        case .dev:
            category = categoryDev
        case .app:
            category = categoryApp
        case .system:
            category = categorySystem
        }
        return ToolListItem(
            id: entry.id,
            title: ":\(entry.port) · \(entry.processName)",
            subtitle: parts.joined(separator: " · "),
            category: category,
            opens: true,
            deletable: !entry.isSystemProcess
        )
    }

    /// 工作目录仅保留末两级，避免在紧凑列表中撑宽副标题。
    private static func compactDirectory(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let components = URL(fileURLWithPath: path).pathComponents.filter { $0 != "/" }
        guard !components.isEmpty else { return "" }
        return components.suffix(2).joined(separator: "/")
    }
}

/// 仅保护停机标志位，使主循环收到 `.shutdown` 时能立刻阻断排队中的任务。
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

/// 仅在串行 `scanQueue` 上访问，无需额外锁抽象。
private final class PortsState: @unchecked Sendable {
    var entriesByID: [String: ListeningPort] = [:]
    var lastPublishedPorts: [ListeningPort]?

    func update(_ ports: [ListeningPort]) {
        entriesByID = Dictionary(uniqueKeysWithValues: ports.map { ($0.id, $0) })
    }
}

PortsToolMain.main()
