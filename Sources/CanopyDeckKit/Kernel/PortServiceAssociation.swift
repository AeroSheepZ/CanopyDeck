import CanopyToolWire
import Foundation

/// 负责在宿主层按进程启动时间指纹对齐 `CanopyPorts` 与 `CanopyServices` 快照，保持内核与工具进程互不耦合。
public enum PortServiceAssociation {
    private static let MAX_PROJECT_LABEL_LENGTH = 20
    private static let MAX_SCRIPT_LABEL_LENGTH = 16

    /// 安装到内核面板装饰器，仅在端口或受管服务列表变化时重算副标题标注。
    @MainActor
    public static func install(on kernel: Kernel) {
        kernel.setPanelDecorator(panelID: BuiltInPluginIDs.portsPanel) { [weak kernel] items in
            guard let kernel else { return items }
            let services = kernel.servicesSnapshot.services
            guard !services.isEmpty else { return items }
            // 外部 IPC 或并发枚举出现重复 ID 时保首条，严禁因 duplicate key 击溃宿主。
            let portsByID = Dictionary(kernel.listeningPorts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let servicesByKey = indexServices(services)
            guard !servicesByKey.isEmpty else { return items }
            return items.map { item in
                guard let port = portsByID[item.id],
                      let service = matchService(for: port, in: servicesByKey) else {
                    return item
                }
                var updated = item
                updated.subtitle = subtitle(for: service, pid: port.pid)
                updated.category = managedCategory
                return updated
            }
        }
    }

    public static var managedCategory: String {
        String(localized: "受管", bundle: .module)
    }

    /// 严格按 `(pid, port, startTimeSec, startTimeUsec)` 匹配；任一侧缺少指纹时拒绝猜测归属。
    public static func annotatePorts(_ ports: [ListeningPort], with services: [ManagedService]) -> [ListeningPort] {
        let servicesByKey = indexServices(services)
        guard !servicesByKey.isEmpty else { return ports }
        return ports.map { entry in
            guard let service = matchService(for: entry, in: servicesByKey) else { return entry }
            var enriched = entry
            enriched.managedServiceID = service.id
            enriched.managedServiceLabel = displayLabel(for: service)
            return enriched
        }
    }

    private struct FingerprintKey: Hashable {
        let pid: Int32
        let port: Int
        let startTimeSec: UInt64
        let startTimeUsec: UInt64
    }

    private static func indexServices(_ services: [ManagedService]) -> [FingerprintKey: ManagedService] {
        // 先按 startedAt 降序保证多条撞键时最新实例稳定胜出。
        let ordered = services.sorted { $0.startedAt > $1.startedAt }
        var map: [FingerprintKey: ManagedService] = [:]
        for service in ordered {
            for port in service.ports where port.startTimeSec > 0 {
                let key = FingerprintKey(
                    pid: port.pid,
                    port: port.port,
                    startTimeSec: port.startTimeSec,
                    startTimeUsec: port.startTimeUsec
                )
                if map[key] == nil {
                    map[key] = service
                }
            }
        }
        return map
    }

    private static func matchService(for port: ListeningPort, in index: [FingerprintKey: ManagedService]) -> ManagedService? {
        guard port.startTimeSec > 0 else { return nil }
        let key = FingerprintKey(
            pid: port.pid,
            port: port.port,
            startTimeSec: port.startTimeSec,
            startTimeUsec: port.startTimeUsec
        )
        return index[key]
    }

    private static func truncate(_ text: String, maxLength: Int) -> String {
        let clean = TerminalTextSanitizer.sanitizeTSVField(text)
        guard clean.count > maxLength else { return clean }
        return String(clean.prefix(maxLength - 1)) + "…"
    }

    public static func displayLabel(for service: ManagedService) -> String {
        "\(truncate(service.projectName, maxLength: MAX_PROJECT_LABEL_LENGTH)) (\(truncate(service.script, maxLength: MAX_SCRIPT_LABEL_LENGTH)))"
    }

    public static func subtitle(for service: ManagedService, pid: Int32) -> String {
        let label = displayLabel(for: service)
        return String(localized: "受管 · \(label) · PID \(String(pid))", bundle: .module)
    }
}
