import CanopyProcessKit
import CanopyToolWire
import CryptoKit
import Darwin
import Foundation

/// 管理开发服务进程组（`PGID = PID`）、日志文件、状态持久化与重接管。
/// 内部以短临界区 `stateLock` 保护共享状态，并通过 `serviceCondition` 仅对同一 `serviceID` 串行化启停。
public final class ServiceSupervisor: @unchecked Sendable {
    static let MAX_LOG_BYTES: UInt64 = ServiceLogReader.MAX_LOG_BYTES
    static let LOG_KEEP_TAIL_BYTES = ServiceLogReader.LOG_KEEP_TAIL_BYTES
    static let MAX_LOG_READ_BYTES: UInt64 = ServiceLogReader.MAX_LOG_READ_BYTES
    static let DEFAULT_LOG_TAIL_LINES = ServiceLogReader.DEFAULT_LOG_TAIL_LINES
    public static let MAX_LOG_TAIL_LINES = ServiceLogReader.MAX_LOG_TAIL_LINES
    static let MAX_GREP_BYTES = ServiceLogReader.MAX_GREP_BYTES
    static let MAX_PATH_PROBE_BYTES = 65_536
    static let ENSURE_PORT_WAIT_SECONDS: TimeInterval = 5.0
    static let ENSURE_PORT_POLL_INTERVAL: TimeInterval = 0.2
    static let ENSURE_EARLY_EXIT_CHECK_DELAY: TimeInterval = 0.1
    static let GRACEFUL_STOP_WAIT_SECONDS: TimeInterval = 3.0
    static let GRACEFUL_STOP_POLL_INTERVAL: TimeInterval = 0.15
    static let FORCE_STOP_WAIT_SECONDS: TimeInterval = 0.5
    static let SHELL_PATH_PROBE_TIMEOUT: TimeInterval = 2.0
    static let SHELL_PATH_RETRY_COOLDOWN: TimeInterval = 30.0
    static let PROJECT_RESCAN_INTERVAL: TimeInterval = 15.0
    static let UNKNOWN_PROJECT_RESCAN_COOLDOWN: TimeInterval = 3.0
    /// 既无活跃服务也不在退出记录里的孤立日志保留时长（秒）。
    static let ORPHAN_LOG_RETENTION_SECONDS: TimeInterval = 14 * 86_400
    private static let LOGIN_SHELL_FALLBACK = "/bin/zsh"

    struct PersistedServiceRecord: Codable, Sendable, Equatable {
        var id: String
        var projectName: String
        var projectPath: String
        var script: String
        var packageManager: PackageManagerKind
        var pid: Int32
        var pgid: Int32
        var startTimeSec: UInt64
        var startTimeUsec: UInt64
        var startedBy: ServiceStarter
        var startedAt: TimeInterval
        var logPath: String
        var customServiceID: String?
    }

    private struct PersistedState: Codable, Sendable {
        var services: [PersistedServiceRecord] = []
        var lastUsedByProject: [String: TimeInterval] = [:]
        var recentExits: [ExitedServiceRecord] = []

        init(
            services: [PersistedServiceRecord] = [],
            lastUsedByProject: [String: TimeInterval] = [:],
            recentExits: [ExitedServiceRecord] = []
        ) {
            self.services = services
            self.lastUsedByProject = lastUsedByProject
            self.recentExits = recentExits
        }

        private enum CodingKeys: String, CodingKey {
            case services
            case lastUsedByProject
            case recentExits
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            services = try container.decodeIfPresent([PersistedServiceRecord].self, forKey: .services) ?? []
            lastUsedByProject = try container.decodeIfPresent([String: TimeInterval].self, forKey: .lastUsedByProject) ?? [:]
            recentExits = try container.decodeIfPresent([ExitedServiceRecord].self, forKey: .recentExits) ?? []
        }
    }

    private struct ChildExitStatus: Sendable {
        var exitCode: Int32?
        var signal: Int32?
    }

    private struct StopInstanceKey: Hashable, Sendable {
        let id: String
        let pid: Int32
        let startedAt: TimeInterval
    }

    private static let MAX_EXIT_STATUS_CACHE = 64

    public enum EnsureOutcome {
        case ok(ServiceEnsureResult, VersionedSnapshot)
        case failure(String)
    }

    public enum StopOutcome {
        case ok(String, VersionedSnapshot)
        case failure(String)
    }

    public enum LogsOutcome {
        case ok(ServiceLogTail)
        case failure(String)
    }

    private let rootURL: URL
    private let stateURL: URL
    private let logsDirURL: URL
    private let localizationBundle: Bundle
    private let fileManager = FileManager.default
    private let logReader = ServiceLogReader()
    /// 锁序固定：reapLock -> stateLock；persistLock -> stateLock；两者不互相嵌套。
    private let reapLock = NSLock()
    private let stateLock = NSLock()
    private let persistLock = NSLock()
    private let serviceCondition = NSCondition()
    private let pathLock = NSLock()
    private let scanLock = NSLock()

    private var scanDirectories: [String] = []
    private var customServices: [CustomServiceSpec] = []
    private var lastUsedByProject: [String: TimeInterval] = [:]
    private var recordsByID: [String: PersistedServiceRecord] = [:]
    private var exitStore = ServiceExitStore()
    private var knownServicePIDs: Set<pid_t> = []
    private var exitStatusByPID: [pid_t: ChildExitStatus] = [:]
    private var intentionalStopInstances: Set<StopInstanceKey> = []
    private var launchingIDs: Set<String> = []
    private var inFlightServiceIDs: Set<String> = []
    private var cachedManifestProjects: [ProjectSummary] = []
    private var cachedProjects: [ProjectSummary] = []
    private var lastProjectScanAt: Date = .distantPast
    private var lastForcedRescanAt: Date = .distantPast
    private var snapshotSequence: UInt64 = 0
    private var cachedLoginPATH: String?
    private var lastPATHProbeFailureAt: Date?
    /// 仅在 `init` 的 `loadStateAndAdopt()` 或 `persistLock` 内读写，防止瞬时读失败后覆写既有状态文件，并支持恢复复核。
    private var stateLoadFailedReason: String?
    /// 任一启动加载失败或损坏隔离发生时置真，确保启动期不执行孤立日志清扫。
    private var skipStartupOrphanLogSweep = false

    public struct VersionedSnapshot: Sendable {
        public let sequence: UInt64
        public let snapshot: ServicesSnapshot
    }

    public init(rootURL: URL = CanopySupportPaths.servicesDirectory(), localizationBundle: Bundle = .main) {
        self.rootURL = rootURL
        self.localizationBundle = localizationBundle
        self.stateURL = rootURL.appendingPathComponent("state.json")
        self.logsDirURL = rootURL.appendingPathComponent("logs", isDirectory: true)
        if !ensureDirectories() {
            FileHandle.standardError.write(Data("[CanopyServices] fatal: state directories unavailable at \(rootURL.path)\n".utf8))
            exit(2)
        }
        loadStateAndAdopt()
        sweepOrphanLogs()
    }

    static func serviceID(canonicalProjectPath: String, script: String, customServiceID: String? = nil) -> String {
        let input = customServiceID.map { "\(CustomServiceSpec.ID_PREFIX)\($0)" }
            ?? "\(canonicalProjectPath)\n\(script)"
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func isValidServiceID(_ value: String) -> Bool {
        value.count == 16 && value.allSatisfy { $0.isASCII && ($0.isNumber || ("a"..."f").contains($0)) }
    }

    public func updateScanDirectories(_ directories: [String]) -> VersionedSnapshot {
        stateLock.lock()
        scanDirectories = directories
        stateLock.unlock()
        return refreshSnapshotVersioned(forceProjectRescan: true, liveOnly: false)
    }

    public func updateCustomServices(_ specs: [CustomServiceSpec]) -> (versioned: VersionedSnapshot, rejectedCount: Int) {
        let sanitized = CustomServiceSpec.sanitizeList(specs)
        stateLock.lock()
        customServices = sanitized.valid
        rebuildCachedProjectsLocked()
        stateLock.unlock()
        return (refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true), sanitized.rejectedCount)
    }

    /// 在持有 `stateLock` 下合并自动扫描项目与已登记自定义服务。
    private func rebuildCachedProjectsLocked() {
        var merged: [ProjectSummary] = cachedManifestProjects.map { project in
            var updated = project
            updated.lastUsedAt = max(project.lastUsedAt, lastUsedByProject[project.path] ?? 0)
            return updated
        }
        for spec in customServices {
            let key = spec.projectID
            let usedAt = lastUsedByProject[key] ?? 0
            merged.append(spec.makeProjectSummary(lastUsedAt: usedAt))
        }
        cachedProjects = merged.sorted(by: Self.projectSortOrder)
    }

    func refreshSnapshot(forceProjectRescan: Bool, liveOnly: Bool = false) -> ServicesSnapshot {
        refreshSnapshotVersioned(forceProjectRescan: forceProjectRescan, liveOnly: liveOnly).snapshot
    }

    public func refreshSnapshotVersioned(forceProjectRescan: Bool, liveOnly: Bool = false) -> VersionedSnapshot {
        reapExitedChildren()

        let dirs: [String]
        let usedMap: [String: TimeInterval]
        let shouldScan: Bool
        stateLock.lock()
        dirs = scanDirectories
        usedMap = lastUsedByProject
        shouldScan = !liveOnly && (forceProjectRescan || Date().timeIntervalSince(lastProjectScanAt) >= Self.PROJECT_RESCAN_INTERVAL)
        stateLock.unlock()

        if shouldScan {
            scanLock.lock()
            let scanned = ProjectScanner.scan(directories: dirs, lastUsedByProject: usedMap)
            scanLock.unlock()
            stateLock.lock()
            if scanDirectories == dirs {
                cachedManifestProjects = scanned
                rebuildCachedProjectsLocked()
                lastProjectScanAt = Date()
            }
            stateLock.unlock()
        }

        stateLock.lock()
        snapshotSequence += 1
        let sequence = snapshotSequence
        let currentRecords = Array(recordsByID.values)
        let launching = launchingIDs
        stateLock.unlock()

        let pgids = Set(currentRecords.map(\.pgid))
        let groupsSnapshot = PortScanner.snapshotProcessGroups(pgids)

        var liveServices: [ManagedService] = []
        var staleRecords: [PersistedServiceRecord] = []
        for record in currentRecords {
            let groupState = groupsSnapshot.groups[record.pgid]
            let isLaunching = launching.contains(record.id)
            if isRecordAlive(record, groupState: groupState, enumeratedOK: groupsSnapshot.enumeratedOK, isLaunching: isLaunching) {
                let ports = groupState?.ports ?? []
                liveServices.append(makeManagedService(record: record, ports: ports, isStarting: isLaunching))
            } else if !isLaunching {
                staleRecords.append(record)
            }
        }

        // 先在锁外读取异常退出日志尾，避免持 stateLock 做磁盘 IO。
        var preloadedTails: [String: [String]] = [:]
        for record in staleRecords {
            preloadedTails[record.id] = logReader.readTailLines(from: record.logPath, maxLines: ServiceExitStore.ERROR_TAIL_LINES)
        }

        var stateDirty = false
        stateLock.lock()
        for stale in staleRecords where !launchingIDs.contains(stale.id) {
            if let existing = recordsByID[stale.id], existing.startedAt != stale.startedAt || existing.pid != stale.pid {
                continue
            }
            if recordsByID.removeValue(forKey: stale.id) != nil {
                stateDirty = true
                let stopKey = StopInstanceKey(id: stale.id, pid: stale.pid, startedAt: stale.startedAt)
                let status = exitStatusByPID.removeValue(forKey: stale.pid)
                if !intentionalStopInstances.contains(stopKey) {
                    _ = exitStore.recordExit(
                        serviceID: stale.id,
                        projectName: stale.projectName,
                        projectPath: stale.projectPath,
                        script: stale.script,
                        packageManager: stale.packageManager,
                        startedBy: stale.startedBy,
                        startedAt: stale.startedAt,
                        exitCode: status?.exitCode,
                        signal: status?.signal,
                        logPath: stale.logPath,
                        errorTail: preloadedTails[stale.id] ?? [],
                        customServiceID: stale.customServiceID
                    )
                }
            }
        }
        let snapshotDirs = scanDirectories
        let snapshotProjects = cachedProjects
        let snapshotExits = exitStore.records
        stateLock.unlock()

        if stateDirty {
            _ = saveState()
        }

        liveServices.sort { lhs, rhs in
            if lhs.startedAt != rhs.startedAt {
                return lhs.startedAt > rhs.startedAt
            }
            return lhs.id < rhs.id
        }

        return VersionedSnapshot(
            sequence: sequence,
            snapshot: ServicesSnapshot(
                scanDirectories: snapshotDirs,
                projects: snapshotProjects,
                services: liveServices,
                recentExits: snapshotExits
            )
        )
    }

    public func currentSnapshotVersioned() -> VersionedSnapshot {
        refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: false)
    }

    public func liveOnlySnapshotVersioned() -> VersionedSnapshot {
        refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
    }

    /// 仅解析运行中受管服务的首个监听地址，禁止回退放行任意外部 URL。
    public func resolveOpenURL(for target: String) -> URL? {
        guard Self.isValidServiceID(target) else { return nil }
        reapExitedChildren()
        stateLock.lock()
        let record = recordsByID[target]
        let isLaunching = launchingIDs.contains(target)
        stateLock.unlock()
        guard let record else { return nil }
        let groupsSnapshot = PortScanner.snapshotProcessGroups([record.pgid])
        let groupState = groupsSnapshot.groups[record.pgid]
        guard isRecordAlive(record, groupState: groupState, enumeratedOK: groupsSnapshot.enumeratedOK, isLaunching: isLaunching),
              let first = groupState?.ports.first?.openURL,
              let url = URL(string: first),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    public func ensure(
        projectQuery: String,
        script: String,
        source: ServiceStarter,
        isStopping: () -> Bool = { false }
    ) -> EnsureOutcome {
        let trimmedProject = projectQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedScript = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedProject.isEmpty, !trimmedScript.isEmpty else {
            return .failure(ProcessLocalization.string("项目路径与脚本名不能为空", bundle: localizationBundle))
        }
        guard !trimmedScript.hasPrefix("-") else {
            return .failure(ProcessLocalization.string("脚本名不能以 - 开头", bundle: localizationBundle))
        }
        if isStopping() {
            return .failure(ProcessLocalization.string("工具正在退出", bundle: localizationBundle))
        }

        let project: ProjectSummary
        switch resolveProjectWithRetry(trimmedProject) {
        case .ok(let resolved):
            project = resolved
        case .failure(let message):
            return .failure(message)
        }

        guard project.scripts.contains(trimmedScript) else {
            return .failure(ProcessLocalization.string("项目 %@ 中未找到脚本 %@", bundle: localizationBundle, project.name, trimmedScript))
        }

        let id = Self.serviceID(
            canonicalProjectPath: project.path,
            script: trimmedScript,
            customServiceID: project.customServiceID
        )
        acquireServiceLock(id)
        defer { releaseServiceLock(id) }

        if isStopping() {
            return .failure(ProcessLocalization.string("工具正在退出", bundle: localizationBundle))
        }

        reapExitedChildren()
        stateLock.lock()
        let existing = recordsByID[id]
        stateLock.unlock()

        if let existing {
            let groupSnap = PortScanner.snapshotProcessGroups([existing.pgid])
            let groupState = groupSnap.groups[existing.pgid]
            if isRecordAlive(existing, groupState: groupState, enumeratedOK: groupSnap.enumeratedOK, isLaunching: false) {
                let now = Date().timeIntervalSince1970
                touchProjectLastUsed(project.id, at: now)
                if !saveState() {
                    SafeFileStore.logError("failed to persist lastUsedAt for reused service \(id): \(stateURL.path)", tag: "Services")
                }
                let managed = makeManagedService(record: existing, ports: groupState?.ports ?? [], isStarting: false)
                let tail = logReader.readTailLines(from: existing.logPath, maxLines: 30)
                let versioned = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
                return .ok(ServiceEnsureResult(service: managed, reused: true, logTail: tail), versioned)
            }
            stateLock.lock()
            recordsByID.removeValue(forKey: id)
            exitStatusByPID.removeValue(forKey: existing.pid)
            stateLock.unlock()
        }

        let launchPlan: LaunchPlan
        switch resolveLaunchPlan(for: project, script: trimmedScript, isRestart: false) {
        case .ok(let plan):
            launchPlan = plan
        case .failure(let message):
            return .failure(message)
        }

        return spawnAndWaitForService(
            id: id,
            project: launchPlan.effectiveProject,
            script: trimmedScript,
            launchPlan: launchPlan,
            source: source,
            isStopping: isStopping
        )
    }

    /// 持有同一 `serviceID` 互斥锁执行原子重启：先校验目标项目与包管理器，再优雅终止原进程组并沿用原 `startedBy` 原位拉起。
    public func restart(
        serviceID: String,
        isStopping: () -> Bool = { false }
    ) -> EnsureOutcome {
        let trimmedID = serviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidServiceID(trimmedID) else {
            return .failure(ProcessLocalization.string("无效的服务标识 %@", bundle: localizationBundle, trimmedID))
        }

        acquireServiceLock(trimmedID)
        defer { releaseServiceLock(trimmedID) }

        if isStopping() {
            return .failure(ProcessLocalization.string("工具正在退出", bundle: localizationBundle))
        }

        reapExitedChildren()
        stateLock.lock()
        let record = recordsByID[trimmedID]
        stateLock.unlock()

        guard let record else {
            return .failure(ProcessLocalization.string("未找到受管服务 %@，请使用启动或复用命令重新拉起", bundle: localizationBundle, trimmedID))
        }

        // 先校验项目目录非软链且仍位于当前扫描目录内，再实时读取脚本，避免越界重启或因缓存过期误停健康旧实例。
        guard !record.script.hasPrefix("-") else {
            return .failure(ProcessLocalization.string("脚本名不能以 - 开头", bundle: localizationBundle))
        }
        let project: ProjectSummary
        switch resolveProjectForRestart(record) {
        case .ok(let resolved):
            project = resolved
        case .failure(let message):
            return .failure(message)
        }
        guard project.scripts.contains(record.script) else {
            return .failure(ProcessLocalization.string("项目 %@ 中未找到脚本 %@，已取消重启", bundle: localizationBundle, project.name, record.script))
        }
        if case .failure(let message) = resolveLaunchPlan(for: project, script: record.script, isRestart: true) {
            return .failure(message)
        }
        if let persistenceError = ensureStateWritableBeforeSpawn() {
            return .failure(ProcessLocalization.string("启动服务失败：%@", bundle: localizationBundle, persistenceError))
        }

        let stopKey = StopInstanceKey(id: trimmedID, pid: record.pid, startedAt: record.startedAt)
        stateLock.lock()
        intentionalStopInstances.insert(stopKey)
        stateLock.unlock()

        let termOutcome = terminateVerifiedRecord(record, force: false, isStopping: isStopping)
        switch termOutcome {
        case .alreadyExited:
            stateLock.lock()
            recordsByID.removeValue(forKey: trimmedID)
            exitStatusByPID.removeValue(forKey: record.pid)
            intentionalStopInstances.remove(stopKey)
            stateLock.unlock()
            let persisted = saveState()
            _ = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
            if !persisted {
                SafeFileStore.logError("failed to persist state after restart saw exited service \(trimmedID): \(stateURL.path)", tag: "Services")
                return .failure(ProcessLocalization.string("停止服务 %@ 失败：%@", bundle: localizationBundle, record.projectName, ProcessLocalization.string("state.json 写入失败", bundle: localizationBundle)))
            }
            return .failure(ProcessLocalization.string("服务 %@ 已退出，请使用启动或复用命令重新拉起", bundle: localizationBundle, record.projectName))
        case .interruptedByShutdown:
            stateLock.lock()
            intentionalStopInstances.remove(stopKey)
            stateLock.unlock()
            return .failure(ProcessLocalization.string("工具正在退出", bundle: localizationBundle))
        case .failure(let message):
            stateLock.lock()
            intentionalStopInstances.remove(stopKey)
            stateLock.unlock()
            return .failure(message)
        case .terminated:
            // 在拉起新实例之前立即释放旧实例的抑制标记，防止吞掉新实例早退或崩溃记录。
            stateLock.lock()
            recordsByID.removeValue(forKey: trimmedID)
            exitStatusByPID.removeValue(forKey: record.pid)
            intentionalStopInstances.remove(stopKey)
            stateLock.unlock()
            let persisted = saveState()
            _ = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
            if !persisted {
                SafeFileStore.logError("failed to persist state after terminating service \(trimmedID) for restart: \(stateURL.path)", tag: "Services")
                return .failure(ProcessLocalization.string("启动服务失败：%@", bundle: localizationBundle, ProcessLocalization.string("state.json 写入失败", bundle: localizationBundle)))
            }
        }

        if isStopping() {
            return .failure(ProcessLocalization.string("工具正在退出", bundle: localizationBundle))
        }

        // 停机等待期间配置或目录可能被修改/删除/替换为符号链接，拉起前必须重新解析并复核。
        let freshProject: ProjectSummary
        switch resolveProjectForRestart(record) {
        case .ok(let resolved):
            freshProject = resolved
        case .failure(let message):
            return .failure(message)
        }
        guard freshProject.scripts.contains(record.script) else {
            return .failure(ProcessLocalization.string("项目 %@ 中未找到脚本 %@，已取消重启", bundle: localizationBundle, freshProject.name, record.script))
        }
        let freshLaunchPlan: LaunchPlan
        switch resolveLaunchPlan(for: freshProject, script: record.script, isRestart: true) {
        case .ok(let plan):
            freshLaunchPlan = plan
        case .failure(let message):
            return .failure(message)
        }

        return spawnAndWaitForService(
            id: trimmedID,
            project: freshLaunchPlan.effectiveProject,
            script: record.script,
            launchPlan: freshLaunchPlan,
            source: record.startedBy,
            isStopping: isStopping
        )
    }

    private struct LaunchPlan {
        let effectiveProject: ProjectSummary
        let executable: String
        let arguments: [String]
        let bannerCommand: String
    }

    private enum LaunchPlanResolution {
        case ok(LaunchPlan)
        case failure(String)
    }

    /// 仅在当前登录 shell 为 POSIX 兼容 shell 时沿用，其余（如 tcsh/csh/fish）统一回退 `/bin/zsh`。
    static func posixShellForCustomCommand(from loginShell: String) -> String {
        let name = URL(fileURLWithPath: loginShell).lastPathComponent.lowercased()
        let posixShells: Set<String> = ["zsh", "bash", "dash", "sh", "ksh"]
        return posixShells.contains(name) ? loginShell : LOGIN_SHELL_FALLBACK
    }

    private func resolveLaunchPlan(for project: ProjectSummary, script trimmedScript: String, isRestart: Bool) -> LaunchPlanResolution {
        if let customID = project.customServiceID {
            stateLock.lock()
            let spec = customServices.first { $0.id == customID }
            let usedAt = lastUsedByProject["\(CustomServiceSpec.ID_PREFIX)\(customID)"] ?? project.lastUsedAt
            stateLock.unlock()
            guard let spec else {
                let msg = isRestart
                    ? ProcessLocalization.string("自定义服务 %@ 已被移除，已取消重启", bundle: localizationBundle, project.name)
                    : ProcessLocalization.string("自定义服务 %@ 不存在或已被移除", bundle: localizationBundle, project.name)
                return .failure(msg)
            }
            if case .failure = CustomServiceSpec.validateDirectoryText(spec.workingDirectory) {
                return .failure(ProcessLocalization.string("工作目录无效或包含非法字符：%@", bundle: localizationBundle, spec.workingDirectory))
            }
            var pathStat = stat()
            guard lstat(spec.workingDirectory, &pathStat) == 0,
                  (pathStat.st_mode & S_IFMT) == S_IFDIR else {
                return .failure(ProcessLocalization.string("工作目录不存在或已被替换为符号链接：%@", bundle: localizationBundle, spec.workingDirectory))
            }
            guard ProjectScanner.canonicalPath(spec.workingDirectory) == spec.workingDirectory else {
                return .failure(ProcessLocalization.string("工作目录包含符号链接重定向：%@", bundle: localizationBundle, spec.workingDirectory))
            }
            let shell = Self.posixShellForCustomCommand(from: allowedLoginShell())
            let safeName = TerminalTextSanitizer.sanitizeTSVField(spec.name)
            return .ok(LaunchPlan(
                effectiveProject: spec.makeProjectSummary(lastUsedAt: usedAt),
                executable: shell,
                arguments: [shell, "-lc", spec.command],
                // 横幅仅记服务名与标识，防止命令中的内联密钥写入日志并经日志接口外泄。
                bannerCommand: "custom: \(safeName) (\(spec.id))"
            ))
        }

        guard let executable = resolvePackageManagerExecutable(project.packageManager) else {
            let msg = isRestart
                ? ProcessLocalization.string("未找到包管理器 %@，已取消重启", bundle: localizationBundle, project.packageManager.rawValue)
                : ProcessLocalization.string("未找到包管理器 %@", bundle: localizationBundle, project.packageManager.rawValue)
            return .failure(msg)
        }
        let safeScript = TerminalTextSanitizer.sanitizeTSVField(trimmedScript)
        return .ok(LaunchPlan(
            effectiveProject: project,
            executable: executable,
            arguments: [executable, "run", trimmedScript],
            bannerCommand: "\(project.packageManager.rawValue) run \(safeScript)"
        ))
    }

    private func spawnAndWaitForService(
        id: String,
        project: ProjectSummary,
        script trimmedScript: String,
        launchPlan: LaunchPlan,
        source: ServiceStarter,
        isStopping: () -> Bool
    ) -> EnsureOutcome {
        if isStopping() {
            return .failure(ProcessLocalization.string("工具正在退出", bundle: localizationBundle))
        }
        // 在 posix_spawn 前先尝试恢复状态文件守卫；仍不可安全持久化时阻止启动，避免产生不受管孤儿服务。
        if let persistenceError = ensureStateWritableBeforeSpawn() {
            return .failure(ProcessLocalization.string("启动服务失败：%@", bundle: localizationBundle, persistenceError))
        }

        guard ensureDirectories() else {
            return .failure(ProcessLocalization.string("无法创建服务状态目录", bundle: localizationBundle))
        }
        let logURL = logsDirURL.appendingPathComponent("\(id).log")
        // 仅在无进程占用该日志文件时执行启动前轮转，避免与运行中 O_APPEND 写入竞态丢日志。
        logReader.rotateIfOversized(logURL.path, threshold: Self.MAX_LOG_BYTES)
        guard logReader.appendLaunchBanner(to: logURL.path, commandText: launchPlan.bannerCommand, source: source) else {
            return .failure(ProcessLocalization.string("无法安全写入日志文件（请检查是否为符号链接或权限不足）", bundle: localizationBundle))
        }

        if isStopping() {
            return .failure(ProcessLocalization.string("工具正在退出", bundle: localizationBundle))
        }

        let spawnResult = spawnProcessGroup(
            executable: launchPlan.executable,
            arguments: launchPlan.arguments,
            workingDirectory: project.path,
            logPath: logURL.path,
            environment: childEnvironment()
        )
        let pid: Int32
        switch spawnResult {
        case .success(let launchedPID):
            pid = launchedPID
        case .failure(let errorMessage):
            return .failure(ProcessLocalization.string("启动服务失败：%@", bundle: localizationBundle, errorMessage))
        }

        // 启动后立即登记 PID（供定向 waitpid 回收）与持久化记录，避免停机或并发 stop 漏管。
        let initialBSD = PortScanner.readBSDInfo(forPID: pid).info
        let now = Date().timeIntervalSince1970
        let record = PersistedServiceRecord(
            id: id,
            projectName: project.name,
            projectPath: project.path,
            script: trimmedScript,
            packageManager: project.packageManager,
            pid: pid,
            pgid: pid,
            startTimeSec: initialBSD?.pbi_start_tvsec ?? 0,
            startTimeUsec: initialBSD?.pbi_start_tvusec ?? 0,
            startedBy: source,
            startedAt: now,
            logPath: logURL.path,
            customServiceID: project.customServiceID
        )

        stateLock.lock()
        knownServicePIDs.insert(pid)
        exitStatusByPID.removeValue(forKey: pid)
        recordsByID[id] = record
        // 启动瞬间即清除旧退出记录，避免 5 秒端口等待窗内同时展示「正在运行」与旧退出状态。
        exitStore.dismiss(serviceID: id)
        launchingIDs.insert(id)
        stateLock.unlock()
        if !saveState() {
            SafeFileStore.logError("warning: failed to persist initial state for \(id): \(stateURL.path)", tag: "Services")
        }

        defer {
            stateLock.lock()
            launchingIDs.remove(id)
            stateLock.unlock()
        }

        let deadline = Date().addingTimeInterval(Self.ENSURE_PORT_WAIT_SECONDS)
        Thread.sleep(forTimeInterval: Self.ENSURE_EARLY_EXIT_CHECK_DELAY)
        var discoveredPorts: [ListeningPort] = []

        while true {
            reapExitedChildren()
            if isStopping() {
                touchProjectLastUsed(project.id, at: now)
                _ = saveState()
                let managed = makeManagedService(record: record, ports: discoveredPorts, isStarting: true)
                let versioned = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
                return .ok(ServiceEnsureResult(service: managed, reused: false, logTail: []), versioned)
            }

            let groupSnap = PortScanner.snapshotProcessGroups([record.pgid])
            let groupState = groupSnap.groups[record.pgid]
            guard isRecordAlive(record, groupState: groupState, enumeratedOK: groupSnap.enumeratedOK, isLaunching: true) else {
                reapExitedChildren()
                let tail = ServiceExitStore.capErrorTail(
                    logReader.readTailLines(from: logURL.path, maxLines: ServiceExitStore.ERROR_TAIL_LINES)
                )
                let isOneShot = ProjectScriptClassifier.isOneShotTask(trimmedScript, packageManager: project.packageManager)
                stateLock.lock()
                recordsByID.removeValue(forKey: id)
                let status = exitStatusByPID.removeValue(forKey: pid)
                let recordedExit = exitStore.recordExit(
                    serviceID: id,
                    projectName: project.name,
                    projectPath: project.path,
                    script: trimmedScript,
                    packageManager: project.packageManager,
                    startedBy: source,
                    startedAt: now,
                    exitCode: status?.exitCode,
                    signal: status?.signal,
                    logPath: logURL.path,
                    errorTail: tail,
                    customServiceID: project.customServiceID
                )
                stateLock.unlock()
                if isOneShot, status?.signal == nil, status?.exitCode == 0, let completedRecord = recordedExit, completedRecord.exitReason == .completed {
                    stateLock.lock()
                    let previousLastUsed = lastUsedByProject[project.id]
                    stateLock.unlock()
                    touchProjectLastUsed(project.id, at: now)
                    guard saveState() else {
                        stateLock.lock()
                        // 仅当未有并发脚本写入更新时间戳时才回滚内存态与 cachedProjects 排序。
                        if lastUsedByProject[project.id] == now {
                            if let previousLastUsed {
                                lastUsedByProject[project.id] = previousLastUsed
                                for index in cachedProjects.indices where cachedProjects[index].id == project.id {
                                    cachedProjects[index].lastUsedAt = previousLastUsed
                                }
                            } else {
                                lastUsedByProject.removeValue(forKey: project.id)
                                for index in cachedProjects.indices where cachedProjects[index].id == project.id {
                                    cachedProjects[index].lastUsedAt = 0
                                }
                            }
                            cachedProjects.sort(by: Self.projectSortOrder)
                        }
                        stateLock.unlock()
                        _ = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
                        return .failure(ProcessLocalization.string("无法持久化已完成任务状态 %@", bundle: localizationBundle, project.name))
                    }
                    let managed = makeManagedService(record: record, ports: [], isStarting: false, isRunning: false)
                    let versioned = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
                    return .ok(
                        ServiceEnsureResult(service: managed, reused: false, logTail: tail, completedExit: completedRecord),
                        versioned
                    )
                }
                if !saveState() {
                    SafeFileStore.logError("failed to persist state after early exit of \(id): \(stateURL.path)", tag: "Services")
                }
                let tailText = tail.isEmpty ? "" : "\n" + tail.joined(separator: "\n")
                return .failure(
                    ProcessLocalization.string("服务 %@（%@）启动后立即退出%@", bundle: localizationBundle, project.name, trimmedScript, tailText)
                )
            }
            discoveredPorts = groupState?.ports ?? []
            if !discoveredPorts.isEmpty || Date() >= deadline {
                break
            }
            Thread.sleep(forTimeInterval: Self.ENSURE_PORT_POLL_INTERVAL)
        }

        var finalRecord = record
        if let finalBSD = PortScanner.readBSDInfo(forPID: pid).info, finalRecord.startTimeSec == 0 {
            finalRecord.startTimeSec = finalBSD.pbi_start_tvsec
            finalRecord.startTimeUsec = finalBSD.pbi_start_tvusec
        }

        stateLock.lock()
        recordsByID[id] = finalRecord
        launchingIDs.remove(id)
        exitStore.dismiss(serviceID: id)
        stateLock.unlock()
        touchProjectLastUsed(project.id, at: now)
        if !saveState() {
            return .failure(ProcessLocalization.string("服务已启动，但写入状态文件失败", bundle: localizationBundle))
        }

        let managed = makeManagedService(record: finalRecord, ports: discoveredPorts, isStarting: false)
        let tail = logReader.readTailLines(from: logURL.path, maxLines: 40)
        let versioned = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
        return .ok(ServiceEnsureResult(service: managed, reused: false, logTail: tail), versioned)
    }

    private func resolveProjectForRestart(_ record: PersistedServiceRecord) -> ProjectResolution {
        if let customID = record.customServiceID {
            stateLock.lock()
            let spec = customServices.first { $0.id == customID }
            let usedAt = lastUsedByProject["\(CustomServiceSpec.ID_PREFIX)\(customID)"] ?? 0
            stateLock.unlock()
            guard let spec else {
                return .failure(ProcessLocalization.string("自定义服务 %@ 已被移除，已取消重启", bundle: localizationBundle, record.projectName))
            }
            var pathStat = stat()
            guard lstat(spec.workingDirectory, &pathStat) == 0,
                  (pathStat.st_mode & S_IFMT) == S_IFDIR else {
                return .failure(ProcessLocalization.string("工作目录不存在或已被替换为符号链接：%@", bundle: localizationBundle, spec.workingDirectory))
            }
            let canonical = ProjectScanner.canonicalPath(spec.workingDirectory)
            guard canonical == spec.workingDirectory else {
                return .failure(ProcessLocalization.string("工作目录包含符号链接重定向：%@", bundle: localizationBundle, spec.workingDirectory))
            }
            return .ok(spec.makeProjectSummary(lastUsedAt: usedAt))
        }

        var pathStat = stat()
        guard lstat(record.projectPath, &pathStat) == 0,
              (pathStat.st_mode & S_IFMT) == S_IFDIR else {
            return .failure(ProcessLocalization.string("项目 %@ 路径不存在或已被替换为符号链接，已取消重启", bundle: localizationBundle, record.projectName))
        }
        let canonical = ProjectScanner.canonicalPath(record.projectPath)
        guard canonical == record.projectPath else {
            return .failure(ProcessLocalization.string("项目 %@ 路径包含符号链接重定向，已取消重启", bundle: localizationBundle, record.projectName))
        }

        stateLock.lock()
        let dirs = scanDirectories
        let cached = cachedProjects.first { $0.path == canonical && $0.customServiceID == nil }
        let usedAt = lastUsedByProject[canonical] ?? 0
        stateLock.unlock()

        let stillWithinConfiguredRoots = dirs.contains { dir in
            let canonicalRoot = ProjectScanner.canonicalPath(dir)
            return ProjectScanner.isWithinRoot(canonical, root: canonicalRoot)
        }
        guard stillWithinConfiguredRoots else {
            return .failure(ProcessLocalization.string("项目 %@ 已不在当前扫描目录内，已取消重启", bundle: localizationBundle, record.projectName))
        }

        // 实时重读磁盘 package.json 脚本表（复用 ProjectScanner 大小与 O_NOFOLLOW 限制），避免命中过期缓存。
        guard let freshScripts = ProjectScanner.readScripts(at: canonical) else {
            return .failure(ProcessLocalization.string("未找到项目 %@ 或其 package.json 已不可用，已取消重启", bundle: localizationBundle, record.projectName))
        }
        return .ok(ProjectSummary(
            name: record.projectName,
            packageName: cached?.packageName,
            path: canonical,
            packageManager: cached?.packageManager ?? record.packageManager,
            scripts: freshScripts,
            lastUsedAt: usedAt
        ))
    }

    private enum GroupTerminationOutcome {
        case terminated(escalated: Bool)
        case alreadyExited
        case interruptedByShutdown
        case failure(String)
    }

    private func terminateVerifiedRecord(
        _ record: PersistedServiceRecord,
        force: Bool,
        isStopping: () -> Bool
    ) -> GroupTerminationOutcome {
        let groupSnap = PortScanner.snapshotProcessGroups([record.pgid])
        // 枚举失败时 Fail-Closed 拒绝发信号，避免保护校验失效误杀进程组。
        guard groupSnap.enumeratedOK else {
            return .failure(ProcessLocalization.string("无法枚举进程组状态，已取消停止 %@", bundle: localizationBundle, record.projectName))
        }
        let groupState = groupSnap.groups[record.pgid]
        guard isRecordAlive(record, groupState: groupState, enumeratedOK: true, isLaunching: false) else {
            return .alreadyExited
        }

        guard record.pgid == record.pid,
              !PortScanner.isProtectedProcessGroup(record.pgid, members: groupState?.members ?? []) else {
            return .failure(ProcessLocalization.string("已阻止停止受保护进程组 %@", bundle: localizationBundle, String(record.pgid)))
        }

        guard record.startTimeSec != 0 else {
            stateLock.lock()
            recordsByID.removeValue(forKey: record.id)
            exitStatusByPID.removeValue(forKey: record.pid)
            stateLock.unlock()
            _ = saveState()
            return .failure(ProcessLocalization.string("服务 %@ 缺少启动时间指纹，已取消并清理记录", bundle: localizationBundle, record.projectName))
        }

        switch PortScanner.readBSDInfo(forPID: record.pid) {
        case .ok(let info):
            if info.pbi_start_tvsec != record.startTimeSec || info.pbi_start_tvusec != record.startTimeUsec || pid_t(info.pbi_pgid) != record.pgid {
                stateLock.lock()
                recordsByID.removeValue(forKey: record.id)
                exitStatusByPID.removeValue(forKey: record.pid)
                stateLock.unlock()
                _ = saveState()
                return .failure(ProcessLocalization.string("服务 %@ 进程身份已变化，已取消并清理记录", bundle: localizationBundle, record.projectName))
            }
        case .exited:
            break
        case .failed:
            return .failure(ProcessLocalization.string("无法读取服务 %@ 进程信息，已取消停止", bundle: localizationBundle, record.projectName))
        }

        let signalNumber = force ? SIGKILL : SIGTERM
        if kill(-record.pgid, signalNumber) != 0 {
            let err = errno
            if err == ESRCH {
                reapExitedChildren()
                return .alreadyExited
            }
            return .failure(
                ProcessLocalization.string("停止服务 %@ 失败：%@", bundle: localizationBundle, record.projectName, String(cString: strerror(err)))
            )
        }

        var escalated = false
        if force {
            let exited = waitForGroupExit(record.pgid, timeout: Self.FORCE_STOP_WAIT_SECONDS, isStopping: isStopping)
            if !exited {
                reapExitedChildren()
                if isStopping() {
                    return .interruptedByShutdown
                }
                return .failure(ProcessLocalization.string("服务 %@ 进程组未完全退出，已取消后续操作", bundle: localizationBundle, record.projectName))
            }
        } else {
            let exited = waitForGroupExit(record.pgid, timeout: Self.GRACEFUL_STOP_WAIT_SECONDS, isStopping: isStopping)
            if !exited {
                if isStopping() {
                    reapExitedChildren()
                    return .interruptedByShutdown
                }
                // 升级 SIGKILL 前复核枚举成功、进程身份未变化/读取未失败、非受保护进程组且仍有存活成员。
                let preKillSnap = PortScanner.snapshotProcessGroups([record.pgid])
                guard preKillSnap.enumeratedOK else {
                    return .failure(ProcessLocalization.string("无法枚举进程组状态，已取消停止 %@", bundle: localizationBundle, record.projectName))
                }
                switch PortScanner.readBSDInfo(forPID: record.pid) {
                case .ok(let info):
                    if info.pbi_start_tvsec != record.startTimeSec || info.pbi_start_tvusec != record.startTimeUsec || pid_t(info.pbi_pgid) != record.pgid {
                        stateLock.lock()
                        recordsByID.removeValue(forKey: record.id)
                        exitStatusByPID.removeValue(forKey: record.pid)
                        stateLock.unlock()
                        _ = saveState()
                        return .failure(ProcessLocalization.string("服务 %@ 进程身份已变化，已取消并清理记录", bundle: localizationBundle, record.projectName))
                    }
                case .exited:
                    break
                case .failed:
                    return .failure(ProcessLocalization.string("无法读取服务 %@ 进程信息，已取消停止", bundle: localizationBundle, record.projectName))
                }
                let preKillState = preKillSnap.groups[record.pgid]
                guard isRecordAlive(record, groupState: preKillState, enumeratedOK: true, isLaunching: false) else {
                    reapExitedChildren()
                    return .terminated(escalated: false)
                }
                guard record.pgid == record.pid,
                      !PortScanner.isProtectedProcessGroup(record.pgid, members: preKillState?.members ?? []) else {
                    return .failure(ProcessLocalization.string("已阻止停止受保护进程组 %@", bundle: localizationBundle, String(record.pgid)))
                }
                escalated = true
                _ = kill(-record.pgid, SIGKILL)
                let killedExited = waitForGroupExit(record.pgid, timeout: Self.FORCE_STOP_WAIT_SECONDS, isStopping: isStopping)
                if !killedExited {
                    reapExitedChildren()
                    if isStopping() {
                        return .interruptedByShutdown
                    }
                    return .failure(ProcessLocalization.string("服务 %@ 进程组未完全退出，已取消后续操作", bundle: localizationBundle, record.projectName))
                }
            }
        }
        reapExitedChildren()
        return .terminated(escalated: escalated)
    }

    public func stop(
        serviceID: String,
        force: Bool,
        isStopping: () -> Bool = { false }
    ) -> StopOutcome {
        let trimmedID = serviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidServiceID(trimmedID) else {
            return .failure(ProcessLocalization.string("无效的服务标识 %@", bundle: localizationBundle, trimmedID))
        }

        acquireServiceLock(trimmedID)
        defer { releaseServiceLock(trimmedID) }

        reapExitedChildren()
        stateLock.lock()
        let record = recordsByID[trimmedID]
        stateLock.unlock()

        guard let record else {
            return .failure(ProcessLocalization.string("未找到受管服务 %@", bundle: localizationBundle, trimmedID))
        }

        let stopKey = StopInstanceKey(id: trimmedID, pid: record.pid, startedAt: record.startedAt)
        stateLock.lock()
        intentionalStopInstances.insert(stopKey)
        stateLock.unlock()
        defer {
            stateLock.lock()
            intentionalStopInstances.remove(stopKey)
            stateLock.unlock()
        }

        let escalated: Bool
        switch terminateVerifiedRecord(record, force: force, isStopping: isStopping) {
        case .alreadyExited:
            stateLock.lock()
            recordsByID.removeValue(forKey: trimmedID)
            exitStatusByPID.removeValue(forKey: record.pid)
            stateLock.unlock()
            let persisted = saveState()
            let versioned = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
            if !persisted {
                SafeFileStore.logError("failed to persist state after stop saw exited service \(trimmedID): \(stateURL.path)", tag: "Services")
                return .failure(ProcessLocalization.string("停止服务 %@ 失败：%@", bundle: localizationBundle, record.projectName, ProcessLocalization.string("state.json 写入失败", bundle: localizationBundle)))
            }
            return .ok(ProcessLocalization.string("服务 %@ 已退出，已清理记录", bundle: localizationBundle, record.projectName), versioned)
        case .interruptedByShutdown:
            // 工具退出打断等待时保留记录，避免把仍存活的服务误标为已停止而造成孤儿进程。
            return .failure(ProcessLocalization.string("工具正在退出，服务 %@ 尚未确认停止", bundle: localizationBundle, record.projectName))
        case .failure(let message):
            return .failure(message)
        case .terminated(let didEscalate):
            escalated = didEscalate
        }

        stateLock.lock()
        recordsByID.removeValue(forKey: trimmedID)
        exitStatusByPID.removeValue(forKey: record.pid)
        stateLock.unlock()
        let persisted = saveState()
        let versioned = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
        if !persisted {
            SafeFileStore.logError("failed to persist state after stopping service \(trimmedID): \(stateURL.path)", tag: "Services")
            return .failure(ProcessLocalization.string("停止服务 %@ 失败：%@", bundle: localizationBundle, record.projectName, ProcessLocalization.string("state.json 写入失败", bundle: localizationBundle)))
        }

        let message: String
        if force {
            message = ProcessLocalization.string("已强制终止 %@（%@）", bundle: localizationBundle, record.projectName, record.script)
        } else if escalated {
            message = ProcessLocalization.string("已停止 %@（%@，超时后升级 SIGKILL）", bundle: localizationBundle, record.projectName, record.script)
        } else {
            message = ProcessLocalization.string("已停止 %@（%@）", bundle: localizationBundle, record.projectName, record.script)
        }
        return .ok(message, versioned)
    }

    public func readLogs(
        serviceID: String,
        requestedLines: Int?,
        grep: String? = nil,
        sinceOffset: UInt64? = nil,
        sinceToken: String? = nil
    ) -> LogsOutcome {
        let trimmedID = serviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidServiceID(trimmedID) else {
            return .failure(ProcessLocalization.string("无效的服务标识 %@", bundle: localizationBundle, trimmedID))
        }

        let count: Int
        if let requestedLines {
            guard requestedLines > 0, requestedLines <= Self.MAX_LOG_TAIL_LINES else {
                return .failure(ProcessLocalization.string("日志行数必须为 1 到 %lld 的整数", bundle: localizationBundle, Self.MAX_LOG_TAIL_LINES))
            }
            count = requestedLines
        } else {
            count = Self.DEFAULT_LOG_TAIL_LINES
        }

        let normalizedGrep = grep?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let normalizedGrep, normalizedGrep.utf8.count > Self.MAX_GREP_BYTES {
            return .failure(ProcessLocalization.string("过滤关键词过长（最多 %lld 字节）", bundle: localizationBundle, Self.MAX_GREP_BYTES))
        }

        // 复核父目录非符号链接，且日志路径一律从合法 serviceID 在 logsDirURL 下重构。
        guard ensureDirectories() else {
            return .failure(ProcessLocalization.string("无法创建服务状态目录", bundle: localizationBundle))
        }
        let logURL = logsDirURL.appendingPathComponent("\(trimmedID).log")
        var statBuf = stat()
        guard lstat(logURL.path, &statBuf) == 0 else {
            return .failure(ProcessLocalization.string("未找到服务 %@ 的日志", bundle: localizationBundle, trimmedID))
        }
        guard (statBuf.st_mode & S_IFMT) == S_IFREG else {
            return .failure(ProcessLocalization.string("无效的服务标识 %@", bundle: localizationBundle, trimmedID))
        }

        guard let tail = logReader.readTail(
            serviceID: trimmedID,
            from: logURL.path,
            maxLines: count,
            grep: normalizedGrep,
            sinceOffset: sinceOffset,
            sinceToken: sinceToken
        ) else {
            return .failure(ProcessLocalization.string("未找到服务 %@ 的日志", bundle: localizationBundle, trimmedID))
        }
        return .ok(tail)
    }

    public func dismissExit(serviceID: String) -> StopOutcome {
        let trimmedID = serviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidServiceID(trimmedID) else {
            return .failure(ProcessLocalization.string("无效的服务标识 %@", bundle: localizationBundle, trimmedID))
        }
        acquireServiceLock(trimmedID)
        defer { releaseServiceLock(trimmedID) }
        stateLock.lock()
        let dismissedRecord = exitStore.records.first { $0.serviceID == trimmedID }
        let removed = exitStore.dismiss(serviceID: trimmedID)
        stateLock.unlock()
        guard removed else {
            return .failure(ProcessLocalization.string("未找到对应退出记录", bundle: localizationBundle))
        }
        let persisted = saveState()
        guard persisted else {
            if let dismissedRecord {
                stateLock.lock()
                if !exitStore.records.contains(where: { $0.serviceID == trimmedID }) {
                    exitStore = ServiceExitStore(records: exitStore.records + [dismissedRecord])
                }
                stateLock.unlock()
            }
            _ = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
            SafeFileStore.logError("failed to persist state after dismissing exit record \(trimmedID): \(stateURL.path)", tag: "Services")
            return .failure(ProcessLocalization.string("无法持久化退出记录忽略状态：%@", bundle: localizationBundle, stateURL.lastPathComponent))
        }
        let versioned = refreshSnapshotVersioned(forceProjectRescan: false, liveOnly: true)
        return .ok(ProcessLocalization.string("已忽略退出记录", bundle: localizationBundle), versioned)
    }

    private func acquireServiceLock(_ serviceID: String) {
        serviceCondition.lock()
        while inFlightServiceIDs.contains(serviceID) {
            serviceCondition.wait()
        }
        inFlightServiceIDs.insert(serviceID)
        serviceCondition.unlock()
    }

    private func releaseServiceLock(_ serviceID: String) {
        serviceCondition.lock()
        inFlightServiceIDs.remove(serviceID)
        serviceCondition.broadcast()
        serviceCondition.unlock()
    }

    private enum ProjectResolution {
        case ok(ProjectSummary)
        case failure(String)
    }

    private func resolveProjectWithRetry(_ query: String) -> ProjectResolution {
        stateLock.lock()
        let projects = cachedProjects
        let dirs = scanDirectories
        let hasCustom = !customServices.isEmpty
        stateLock.unlock()

        if !projects.isEmpty {
            let firstAttempt = resolveProject(query, in: projects, scanDirectories: dirs, hasCustomServices: hasCustom)
            if case .ok = firstAttempt {
                return firstAttempt
            }
        }
        guard !dirs.isEmpty else {
            return resolveProject(query, in: projects, scanDirectories: dirs, hasCustomServices: hasCustom)
        }
        stateLock.lock()
        let now = Date()
        let allowForcedScan = now.timeIntervalSince(lastForcedRescanAt) >= Self.UNKNOWN_PROJECT_RESCAN_COOLDOWN
        if allowForcedScan {
            lastForcedRescanAt = now
        }
        stateLock.unlock()
        guard allowForcedScan else {
            return resolveProject(query, in: projects, scanDirectories: dirs, hasCustomServices: hasCustom)
        }
        let freshSnapshot = refreshSnapshot(forceProjectRescan: true, liveOnly: false)
        stateLock.lock()
        let freshHasCustom = !customServices.isEmpty
        stateLock.unlock()
        return resolveProject(query, in: freshSnapshot.projects, scanDirectories: freshSnapshot.scanDirectories, hasCustomServices: freshHasCustom)
    }

    private func resolveProject(
        _ query: String,
        in projects: [ProjectSummary],
        scanDirectories dirs: [String],
        hasCustomServices: Bool
    ) -> ProjectResolution {
        switch ProjectScanner.resolveProject(query, in: projects) {
        case .found(let project):
            return .ok(project)
        case .ambiguous(let matches):
            let ids = matches.map(\.id).joined(separator: ", ")
            return .failure(ProcessLocalization.string("项目名不唯一，请传完整路径或标识：%@", bundle: localizationBundle, ids))
        case .notFound:
            if dirs.isEmpty && !hasCustomServices {
                return .failure(ProcessLocalization.string("尚未配置项目扫描目录或自定义服务，请先在设置或全部项目窗口中添加", bundle: localizationBundle))
            }
            return .failure(ProcessLocalization.string("未找到项目 %@", bundle: localizationBundle, query))
        }
    }

    private static func projectSortOrder(_ lhs: ProjectSummary, _ rhs: ProjectSummary) -> Bool {
        if lhs.lastUsedAt != rhs.lastUsedAt {
            return lhs.lastUsedAt > rhs.lastUsedAt
        }
        let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if nameOrder != .orderedSame {
            return nameOrder == .orderedAscending
        }
        return lhs.path < rhs.path
    }

    private func touchProjectLastUsed(_ projectID: String, at timestamp: TimeInterval) {
        stateLock.lock()
        lastUsedByProject[projectID] = timestamp
        for index in cachedProjects.indices where cachedProjects[index].id == projectID {
            cachedProjects[index].lastUsedAt = timestamp
        }
        cachedProjects.sort(by: Self.projectSortOrder)
        stateLock.unlock()
    }

    /// 串行化定向非阻塞 `waitpid` 回收（`reapLock -> stateLock`），消除并发复用 PID 竞态与 `WIFSTOPPED` 误摘除。
    func reapExitedChildren() {
        reapLock.lock()
        defer { reapLock.unlock() }
        stateLock.lock()
        let pids = Array(knownServicePIDs)
        stateLock.unlock()
        var reaped: [(pid: pid_t, status: ChildExitStatus?)] = []
        for pid in pids where pid > 0 {
            var status: Int32 = 0
            let waited = waitpid(pid, &status, WNOHANG)
            if waited == pid {
                let sig = status & 0x7f
                if sig == 0 {
                    reaped.append((pid, ChildExitStatus(exitCode: (status >> 8) & 0xff, signal: nil)))
                } else if sig != 0x7f {
                    reaped.append((pid, ChildExitStatus(exitCode: nil, signal: sig)))
                }
            } else if waited == -1 && errno == ECHILD {
                reaped.append((pid, nil))
            }
        }
        if !reaped.isEmpty {
            stateLock.lock()
            for item in reaped {
                knownServicePIDs.remove(item.pid)
                if let exitStatus = item.status {
                    exitStatusByPID[item.pid] = exitStatus
                }
            }
            if exitStatusByPID.count > Self.MAX_EXIT_STATUS_CACHE {
                let livePIDs = Set(recordsByID.values.map(\.pid))
                exitStatusByPID = exitStatusByPID.filter { livePIDs.contains($0.key) }
            }
            stateLock.unlock()
        }
    }

    private func isRecordAlive(
        _ record: PersistedServiceRecord,
        groupState: PortScanner.ProcessGroupState?,
        enumeratedOK: Bool,
        isLaunching: Bool
    ) -> Bool {
        switch PortScanner.readBSDInfo(forPID: record.pid) {
        case .ok(let info):
            if info.pbi_uid != getuid() || pid_t(info.pbi_pgid) != record.pgid {
                return false
            }
            if record.startTimeSec == 0 {
                return true
            }
            return info.pbi_start_tvsec == record.startTimeSec
                && info.pbi_start_tvusec == record.startTimeUsec
        case .failed:
            // 读取 PID 信息异常（非 ESRCH）时保守视为存活，交由后续 stop 的 Fail-Closed 分支拦截。
            return true
        case .exited:
            // 枚举 PID 失败时保守视为仍存活，避免瞬时抖动误删受管记录。
            if !enumeratedOK {
                return true
            }
            guard let members = groupState?.members, !members.isEmpty else {
                return false
            }
            // 主进程已退出时，要求组内仍有启动时间不早于记录且工作目录位于项目根目录内的子进程（防止 PGID 复用误判）。
            let canonicalProject = ProjectScanner.canonicalPath(record.projectPath)
            return members.contains { member in
                if record.startTimeSec != 0 && (
                    member.startTimeSec < record.startTimeSec
                    || (member.startTimeSec == record.startTimeSec && member.startTimeUsec < record.startTimeUsec)
                ) {
                    return false
                }
                if isLaunching {
                    return true
                }
                let canonicalCwd = ProjectScanner.canonicalPath(member.workingDirectory)
                return ProjectScanner.isWithinRoot(canonicalCwd, root: canonicalProject)
            }
        }
    }

    @discardableResult
    private func waitForGroupExit(_ pgid: pid_t, timeout: TimeInterval, isStopping: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            reapExitedChildren()
            if !PortScanner.hasLiveProcessInGroup(pgid) {
                return true
            }
            if Date() >= deadline || isStopping() {
                return false
            }
            Thread.sleep(forTimeInterval: Self.GRACEFUL_STOP_POLL_INTERVAL)
        }
    }

    private func makeManagedService(record: PersistedServiceRecord, ports: [ListeningPort], isStarting: Bool, isRunning: Bool = true) -> ManagedService {
        ManagedService(
            id: record.id,
            projectName: record.projectName,
            projectPath: record.projectPath,
            script: record.script,
            packageManager: record.packageManager,
            pid: record.pid,
            pgid: record.pgid,
            startTimeSec: record.startTimeSec,
            startTimeUsec: record.startTimeUsec,
            startedBy: record.startedBy,
            startedAt: record.startedAt,
            ports: ports,
            openURL: ports.first?.openURL,
            logPath: record.logPath,
            isRunning: isRunning,
            isStarting: isStarting,
            customServiceID: record.customServiceID
        )
    }

    @discardableResult
    private func ensureDirectories() -> Bool {
        do {
            try SafeFileStore.ensureDirectory(rootURL)
            try SafeFileStore.ensureDirectory(logsDirURL, excludeFromBackup: true)
            return true
        } catch {
            FileHandle.standardError.write(Data("[CanopyServices] failed to prepare state directories: \(error)\n".utf8))
            return false
        }
    }

    private func isDirectoryPresent(_ url: URL) -> Bool {
        var statBuf = stat()
        return lstat(url.path, &statBuf) == 0 && (statBuf.st_mode & S_IFMT) == S_IFDIR
    }

    private func sanitizeCandidateRecords(_ raw: [PersistedServiceRecord]) -> [PersistedServiceRecord] {
        raw.filter { record in
            Self.isValidServiceID(record.id)
                && record.pid > 1
                && record.pgid == record.pid
                && record.startTimeSec != 0
                && (record.customServiceID.map { CustomServiceSpec.isValidID($0) } ?? true)
        }.map { record -> PersistedServiceRecord in
            var sanitized = record
            sanitized.logPath = logsDirURL.appendingPathComponent("\(record.id).log").path
            return sanitized
        }
    }

    private func sanitizeExitRecords(_ raw: [ExitedServiceRecord]) -> [ExitedServiceRecord] {
        raw.map { item in
            var sanitized = item
            sanitized.logPath = logsDirURL.appendingPathComponent("\(item.serviceID).log").path
            return sanitized
        }
    }

    /// 清除 `stateLoadFailedReason` 前先重读并合并磁盘记录（内存记录优先、`lastUsedByProject` 取较大值、退出记录去重合并）。
    private func mergeRecoveredState(_ state: PersistedState) -> String? {
        let candidateRecords = sanitizeCandidateRecords(state.services)
        stateLock.lock()
        let existingIDs = Set(recordsByID.keys)
        stateLock.unlock()

        let missingCandidates = candidateRecords.filter { !existingIDs.contains($0.id) }
        var aliveRecovered: [String: PersistedServiceRecord] = [:]
        if !missingCandidates.isEmpty {
            let groupsSnapshot = PortScanner.snapshotProcessGroups(Set(missingCandidates.map(\.pgid)))
            guard groupsSnapshot.enumeratedOK else {
                return ProcessLocalization.string("无法枚举进程组状态，暂保留原 state.json", bundle: localizationBundle)
            }
            for record in missingCandidates {
                if isRecordAlive(record, groupState: groupsSnapshot.groups[record.pgid], enumeratedOK: true, isLaunching: false) {
                    aliveRecovered[record.id] = record
                }
            }
        }

        let normalizedRecoveredExits = sanitizeExitRecords(state.recentExits)
        stateLock.lock()
        for (projectID, timestamp) in state.lastUsedByProject where timestamp.isFinite && timestamp >= 0 {
            lastUsedByProject[projectID] = max(lastUsedByProject[projectID] ?? timestamp, timestamp)
        }
        for (id, record) in aliveRecovered where recordsByID[id] == nil {
            recordsByID[id] = record
        }
        exitStore = ServiceExitStore(records: exitStore.records + normalizedRecoveredExits)
        stateLock.unlock()
        return nil
    }

    /// 在 `persistLock` 内复核 `state.json` 是否已恢复为缺失或可读且合法的普通文件；恢复时先合并再清除守卫。
    private func recoverStatePersistenceLocked() -> String? {
        guard let currentReason = stateLoadFailedReason else { return nil }
        switch SafeFileStore.readRegularFile(at: stateURL.path, maxBytes: 4_194_304) {
        case .failure(.notFound):
            SafeFileStore.logError("state.json is now absent; cleared prior load failure guard: \(stateURL.path)", tag: "Services")
            stateLoadFailedReason = nil
            return nil
        case .success(let data):
            let recoveredState: PersistedState
            do {
                recoveredState = try JSONDecoder().decode(PersistedState.self, from: data)
            } catch {
                let reason = ProcessLocalization.string("state.json 仍然损坏（%@）", bundle: localizationBundle, String(describing: error))
                stateLoadFailedReason = reason
                SafeFileStore.logError("\(reason) (previous: \(currentReason)): \(stateURL.path)", tag: "Services")
                return reason
            }
            if let mergeError = mergeRecoveredState(recoveredState) {
                stateLoadFailedReason = mergeError
                SafeFileStore.logError("\(mergeError) (previous: \(currentReason)): \(stateURL.path)", tag: "Services")
                return mergeError
            }
            SafeFileStore.logError("state.json is now readable and valid; merged records and cleared prior load failure guard: \(stateURL.path)", tag: "Services")
            stateLoadFailedReason = nil
            return nil
        case .failure(.symlinkOrNotRegular):
            let reason = ProcessLocalization.string("state.json 是符号链接或非普通文件", bundle: localizationBundle)
            stateLoadFailedReason = reason
            return reason
        case .failure(.tooLarge(let actual, let max)):
            let reason = ProcessLocalization.string("state.json 超出大小上限（%lld > %lld）", bundle: localizationBundle, Int64(actual), Int64(max))
            stateLoadFailedReason = reason
            return reason
        case .failure(.ioFailed(let code, let message)):
            let reason = ProcessLocalization.string("无法读取 state.json（errno=%lld：%@）", bundle: localizationBundle, Int64(code), message)
            stateLoadFailedReason = reason
            return reason
        }
    }

    private func ensureStateWritableBeforeSpawn() -> String? {
        persistLock.lock()
        defer { persistLock.unlock() }
        return recoverStatePersistenceLocked()
    }

    private func loadStateAndAdopt() {
        let data: Data
        switch SafeFileStore.readRegularFile(at: stateURL.path, maxBytes: 4_194_304) {
        case .success(let loaded):
            data = loaded
        case .failure(.notFound):
            return
        case .failure(.symlinkOrNotRegular):
            let reason = ProcessLocalization.string("state.json 是符号链接或非普通文件", bundle: localizationBundle)
            SafeFileStore.logError("\(reason), refusing to overwrite: \(stateURL.path)", tag: "Services")
            stateLoadFailedReason = reason
            skipStartupOrphanLogSweep = true
            return
        case .failure(.tooLarge(let actual, let max)):
            let reason = ProcessLocalization.string("state.json 超出大小上限（%lld > %lld）", bundle: localizationBundle, Int64(actual), Int64(max))
            SafeFileStore.logError("\(reason), refusing to overwrite: \(stateURL.path)", tag: "Services")
            stateLoadFailedReason = reason
            skipStartupOrphanLogSweep = true
            return
        case .failure(.ioFailed(let code, let message)):
            let reason = ProcessLocalization.string("无法读取 state.json（errno=%lld：%@）", bundle: localizationBundle, Int64(code), message)
            SafeFileStore.logError("\(reason), refusing to overwrite: \(stateURL.path)", tag: "Services")
            stateLoadFailedReason = reason
            skipStartupOrphanLogSweep = true
            return
        }
        let state: PersistedState
        do {
            state = try JSONDecoder().decode(PersistedState.self, from: data)
        } catch {
            let backup = SafeFileStore.quarantineCorruptFile(at: stateURL)
            let backupNote = backup.map { ", quarantined to \($0.path)" } ?? ", quarantine failed"
            SafeFileStore.logError("state.json corrupted (\(error))\(backupNote): \(stateURL.path)", tag: "Services")
            // 无论隔离备份是否成功，本轮内存记录均为空，必须跳过孤立日志清扫以防误删待恢复服务日志。
            skipStartupOrphanLogSweep = true
            if backup == nil {
                stateLoadFailedReason = ProcessLocalization.string("state.json 损坏且隔离备份失败", bundle: localizationBundle)
            }
            return
        }
        let candidateRecords = sanitizeCandidateRecords(state.services)

        let groupsSnapshot = PortScanner.snapshotProcessGroups(Set(candidateRecords.map(\.pgid)))
        var alive: [String: PersistedServiceRecord] = [:]
        var dropped = candidateRecords.count != state.services.count
        for record in candidateRecords {
            if isRecordAlive(record, groupState: groupsSnapshot.groups[record.pgid], enumeratedOK: groupsSnapshot.enumeratedOK, isLaunching: false) {
                alive[record.id] = record
            } else {
                dropped = true
            }
        }
        let normalizedExits = ServiceExitStore(records: sanitizeExitRecords(state.recentExits))
        if normalizedExits.records != state.recentExits {
            dropped = true
        }
        stateLock.lock()
        lastUsedByProject = state.lastUsedByProject
        recordsByID = alive
        exitStore = normalizedExits
        stateLock.unlock()
        if dropped {
            _ = saveState()
        }
    }

    /// 清理既不在运行也不在退出记录中、且超过保留时长的孤立 `<serviceID>.log` 文件；
    /// 锚定目录 FD 执行 `fstatat`/`unlinkat`，且 `state.json` 读取失败或损坏隔离时跳过清扫。
    private func sweepOrphanLogs(now: Date = Date()) {
        persistLock.lock()
        let shouldSkip = stateLoadFailedReason != nil || skipStartupOrphanLogSweep
        persistLock.unlock()
        guard !shouldSkip else { return }

        let rawFD = Darwin.open(logsDirURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rawFD >= 0 else { return }
        var dirStat = stat()
        guard fstat(rawFD, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              let dirStream = fdopendir(rawFD) else {
            _ = Darwin.close(rawFD)
            return
        }
        defer { closedir(dirStream) }
        let dirFD = dirfd(dirStream)

        stateLock.lock()
        var protectedIDs = Set(recordsByID.keys)
        protectedIDs.formUnion(exitStore.records.map(\.serviceID))
        protectedIDs.formUnion(launchingIDs)
        protectedIDs.formUnion(inFlightServiceIDs)
        stateLock.unlock()

        let cutoff = now.timeIntervalSince1970 - Self.ORPHAN_LOG_RETENTION_SECONDS
        while let entry = readdir(dirStream) {
            let name = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.pointee.d_name)) {
                    String(cString: $0)
                }
            }
            guard name != ".", name != "..", name.hasSuffix(".log") else { continue }
            let stem = String(name.dropLast(4))
            guard Self.isValidServiceID(stem), !protectedIDs.contains(stem) else { continue }

            var info = stat()
            guard fstatat(dirFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_nlink == 1 else {
                continue
            }
            let modifiedAt = TimeInterval(info.st_mtimespec.tv_sec)
            guard modifiedAt < cutoff else { continue }
            if unlinkat(dirFD, name, 0) != 0 && errno != ENOENT {
                SafeFileStore.logError("failed to unlink orphan log \(logsDirURL.path)/\(name): errno=\(errno)", tag: "Services")
            }
        }
    }

    @discardableResult
    private func saveState() -> Bool {
        // 串行化落盘（锁序固定 persistLock -> stateLock），避免并发 rename 用旧快照覆盖新状态。
        persistLock.lock()
        defer { persistLock.unlock() }
        if let reason = recoverStatePersistenceLocked() {
            SafeFileStore.logError("skipped saving state.json because state file is unsafe to overwrite (\(reason)): \(stateURL.path)", tag: "Services")
            return false
        }
        if !isDirectoryPresent(rootURL) || !isDirectoryPresent(logsDirURL) {
            guard ensureDirectories() else { return false }
        }
        stateLock.lock()
        let state = PersistedState(
            services: Array(recordsByID.values).sorted { $0.id < $1.id },
            lastUsedByProject: lastUsedByProject,
            recentExits: exitStore.records
        )
        stateLock.unlock()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(state)
        } catch {
            SafeFileStore.logError("failed to encode state.json: \(error)", tag: "Services")
            return false
        }
        do {
            try SafeFileStore.writeAtomic(data, to: stateURL, mode: SafeFileStore.FILE_MODE)
            return true
        } catch {
            FileHandle.standardError.write(Data("[CanopyServices] failed to save state.json: \(error)\n".utf8))
            return false
        }
    }

    private func resolvePackageManagerExecutable(_ kind: PackageManagerKind) -> String? {
        let pathValue = resolveLoginPATH()
        let dirs = pathValue.split(separator: ":").map(String.init)
        let name = kind.rawValue
        for dir in dirs where dir.hasPrefix("/") {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    func resolveLoginPATH() -> String {
        pathLock.lock()
        if let cachedLoginPATH {
            pathLock.unlock()
            return cachedLoginPATH
        }
        let skipProbe = lastPATHProbeFailureAt.map { Date().timeIntervalSince($0) < Self.SHELL_PATH_RETRY_COOLDOWN } ?? false
        pathLock.unlock()

        var probedEntries: [String] = []
        var probeSucceeded = false
        if !skipProbe {
            let loginShell = allowedLoginShell()
            let shell = URL(fileURLWithPath: loginShell).lastPathComponent.lowercased() == "fish"
                ? loginShell
                : Self.posixShellForCustomCommand(from: loginShell)
            if let probed = probeLoginShellPATH(shell: shell) {
                probedEntries = Self.sanitizePATHEntries(probed)
                probeSucceeded = !probedEntries.isEmpty
            } else {
                FileHandle.standardError.write(Data("[CanopyServices] login shell PATH probe failed for \(shell); using fallback PATH with retry cooldown\n".utf8))
            }
        }

        let currentEntries = Self.sanitizePATHEntries(ProcessInfo.processInfo.environment["PATH"] ?? "")
        let commonDirs = Self.commonPackageManagerDirectories()
        var seen = Set<String>()
        var ordered: [String] = []
        for entry in (probedEntries + currentEntries + commonDirs) where entry.hasPrefix("/") && seen.insert(entry).inserted {
            ordered.append(entry)
        }
        let resolved = ordered.joined(separator: ":")

        pathLock.lock()
        if probeSucceeded {
            cachedLoginPATH = resolved
            lastPATHProbeFailureAt = nil
        } else if !skipProbe {
            lastPATHProbeFailureAt = Date()
        }
        pathLock.unlock()

        return resolved
    }

    static func sanitizePATHEntries(_ raw: String) -> [String] {
        // 按换行与冒号切片，过滤登录脚本横幅噪声与相对路径（如 `.`），防 PATH 劫持。
        raw.split(whereSeparator: { $0 == ":" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { entry in
                guard entry.hasPrefix("/") else { return false }
                return !entry.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
            }
    }

    private func allowedLoginShell() -> String {
        let candidate = ProcessInfo.processInfo.environment["SHELL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard candidate.hasPrefix("/"), fileManager.isExecutableFile(atPath: candidate) else {
            return Self.LOGIN_SHELL_FALLBACK
        }
        do {
            let shellsData = try String(contentsOfFile: "/etc/shells", encoding: .utf8)
            let allowed = Set(
                shellsData.split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            )
            if allowed.contains(candidate) {
                return candidate
            }
        } catch {
            SafeFileStore.logError("读取 /etc/shells 失败：\(error.localizedDescription)", tag: "Services")
        }
        return Self.LOGIN_SHELL_FALLBACK
    }

    private static func commonPackageManagerDirectories() -> [String] {
        let home = NSHomeDirectory()
        var dirs = [
            "\(home)/.bun/bin",
            "\(home)/Library/pnpm",
            "\(home)/.volta/bin",
            "\(home)/.local/share/fnm/aliases/default/bin",
            "\(home)/.asdf/shims",
            "\(home)/.local/share/mise/shims"
        ]
        // 兼容未将 nvm 写入 .zprofile 的场景，追加最新安装的 node 版本目录。
        let nvmRoot = "\(home)/.nvm/versions/node"
        if FileManager.default.fileExists(atPath: nvmRoot) {
            do {
                let versions = try FileManager.default.contentsOfDirectory(atPath: nvmRoot)
                let sorted = versions.filter { !$0.hasPrefix(".") }.sorted()
                if let latest = sorted.last {
                    dirs.append("\(nvmRoot)/\(latest)/bin")
                }
            } catch {
                SafeFileStore.logError("读取 nvm node 目录失败：\(error.localizedDescription)", tag: "Services")
            }
        }
        dirs.append(contentsOf: [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ])
        return dirs
    }

    /// 在独立进程组内异步读取登录 Shell 的 `PATH`，防 >64KB 管道死锁或后台子进程继承 stdout 永挂。
    private func probeLoginShellPATH(shell: String) -> String? {
        let isFish = URL(fileURLWithPath: shell).lastPathComponent.lowercased() == "fish"
        let script = isFish ? "string join : $PATH" : "printf '%s' \"$PATH\""
        var pipeFDs: [Int32] = [0, 0]
        guard pipe(&pipeFDs) == 0 else { return nil }
        let readFD = pipeFDs[0]
        let writeFD = pipeFDs[1]

        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }
        defer { posix_spawnattr_destroy(&attr) }
        guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
              posix_spawnattr_setpgroup(&attr, 0) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        guard "/dev/null".withCString({ posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, $0, O_RDONLY, 0) }) == 0,
              "/dev/null".withCString({ posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, $0, O_WRONLY, 0) }) == 0,
              posix_spawn_file_actions_adddup2(&actions, writeFD, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addclose(&actions, readFD) == 0,
              posix_spawn_file_actions_addclose(&actions, writeFD) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }

        let arguments = [shell, "-l", "-c", script]
        let cArgs = arguments.map { strdup($0) }
        defer { cArgs.forEach { if let ptr = $0 { free(ptr) } } }
        var argv = cArgs
        argv.append(nil)

        var pid: pid_t = 0
        let spawnStatus = shell.withCString { posix_spawn(&pid, $0, &actions, &attr, &argv, environ) }
        Darwin.close(writeFD)
        guard spawnStatus == 0 else {
            Darwin.close(readFD)
            return nil
        }

        let flags = fcntl(readFD, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(readFD, F_SETFL, flags | O_NONBLOCK)
        }

        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(Self.SHELL_PATH_PROBE_TIMEOUT)
        var exitStatus: Int32 = -1
        var exited = false

        while true {
            while collected.count < Self.MAX_PATH_PROBE_BYTES {
                let n = Darwin.read(readFD, &buffer, min(buffer.count, Self.MAX_PATH_PROBE_BYTES - collected.count))
                if n > 0 {
                    collected.append(contentsOf: buffer[0..<n])
                } else {
                    break
                }
            }
            if !exited {
                var status: Int32 = 0
                let waited = waitpid(pid, &status, WNOHANG)
                if waited == pid {
                    exited = true
                    exitStatus = (status & 0x7f) == 0 ? ((status >> 8) & 0xff) : -1
                } else if waited == -1 && errno == ECHILD {
                    Darwin.close(readFD)
                    return nil
                }
            }
            if exited {
                // 进程已退出，再非阻塞排空一次残留输出，绝不无限等待可能被后台子进程继承的写端。
                while collected.count < Self.MAX_PATH_PROBE_BYTES {
                    let n = Darwin.read(readFD, &buffer, min(buffer.count, Self.MAX_PATH_PROBE_BYTES - collected.count))
                    if n > 0 {
                        collected.append(contentsOf: buffer[0..<n])
                    } else {
                        break
                    }
                }
                break
            }
            if Date() >= deadline {
                _ = kill(-pid, SIGTERM)
                Thread.sleep(forTimeInterval: 0.1)
                _ = kill(-pid, SIGKILL)
                var status: Int32 = 0
                _ = waitpid(pid, &status, 0)
                Darwin.close(readFD)
                return nil
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        Darwin.close(readFD)
        guard exited, exitStatus == 0 else { return nil }
        return String(data: collected, encoding: .utf8)
    }

    private func childEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = resolveLoginPATH()
        // 剥离内部语言变量与动态库注入环境变量。
        env.removeValue(forKey: ProcessLocalization.environmentKey)
        for key in Array(env.keys) where key.hasPrefix("DYLD_") || key.hasPrefix("LD_") {
            env.removeValue(forKey: key)
        }
        return env
    }

    private enum SpawnResult {
        case success(Int32)
        case failure(String)
    }

    private func spawnProcessGroup(
        executable: String,
        arguments: [String],
        workingDirectory: String,
        logPath: String,
        environment: [String: String]
    ) -> SpawnResult {
        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            return .failure("posix_spawnattr_init failed: \(String(cString: strerror(errno)))")
        }
        defer { posix_spawnattr_destroy(&attr) }

        let flagsStatus = posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        guard flagsStatus == 0 else {
            return .failure("posix_spawnattr_setflags failed: \(String(cString: strerror(flagsStatus)))")
        }
        let pgroupStatus = posix_spawnattr_setpgroup(&attr, 0)
        guard pgroupStatus == 0 else {
            return .failure("posix_spawnattr_setpgroup failed: \(String(cString: strerror(pgroupStatus)))")
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            return .failure("posix_spawn_file_actions_init failed: \(String(cString: strerror(errno)))")
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        let openStdinStatus = "/dev/null".withCString { path in
            posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, path, O_RDONLY, 0)
        }
        guard openStdinStatus == 0 else {
            return .failure("redirect stdin failed: \(String(cString: strerror(openStdinStatus)))")
        }

        let openLogStatus = logPath.withCString { path in
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, SafeFileStore.FILE_MODE)
        }
        guard openLogStatus == 0 else {
            return .failure("open log file failed: \(String(cString: strerror(openLogStatus)))")
        }

        let dupStderrStatus = posix_spawn_file_actions_adddup2(&actions, STDOUT_FILENO, STDERR_FILENO)
        guard dupStderrStatus == 0 else {
            return .failure("redirect stderr failed: \(String(cString: strerror(dupStderrStatus)))")
        }

        var expectedStat = stat()
        guard lstat(workingDirectory, &expectedStat) == 0,
              (expectedStat.st_mode & S_IFMT) == S_IFDIR else {
            return .failure("workingDirectory is missing or replaced with a symlink")
        }

        let dirFD = Darwin.open(workingDirectory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else {
            return .failure("open workingDirectory failed: \(String(cString: strerror(errno)))")
        }
        defer { Darwin.close(dirFD) }

        var fdStat = stat()
        guard fstat(dirFD, &fdStat) == 0,
              fdStat.st_dev == expectedStat.st_dev,
              fdStat.st_ino == expectedStat.st_ino else {
            return .failure("workingDirectory identity changed during launch")
        }

        // 兼容 APFS firmlink（例如 /System/Volumes/Data/Users/... 与 F_GETPATH 的 /Users/... 口径差异）。
        var realPathBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard fcntl(dirFD, F_GETPATH, &realPathBuf) == 0 else {
            return .failure("workingDirectory path lookup failed")
        }
        let resolvedFDPath = String(
            decoding: realPathBuf.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)),
            as: UTF8.self
        )
        let dataPrefix = "/System/Volumes/Data/"
        func stripDataVolumePrefix(_ path: String) -> String {
            path.hasPrefix(dataPrefix) ? String(path.dropFirst(dataPrefix.count - 1)) : path
        }
        let normalizedFDPath = stripDataVolumePrefix(ProjectScanner.canonicalPath(resolvedFDPath))
        let normalizedWorkingDir = stripDataVolumePrefix(workingDirectory)
        guard normalizedFDPath == normalizedWorkingDir || resolvedFDPath == normalizedWorkingDir else {
            return .failure("workingDirectory path mismatch or redirected")
        }

        let chdirStatus: Int32
        if #available(macOS 26.0, *) {
            chdirStatus = posix_spawn_file_actions_addfchdir(&actions, dirFD)
        } else {
            chdirStatus = posix_spawn_file_actions_addfchdir_np(&actions, dirFD)
        }
        guard chdirStatus == 0 else {
            return .failure("fchdir failed: \(String(cString: strerror(chdirStatus)))")
        }

        let cArgs = arguments.map { strdup($0) }
        defer { cArgs.forEach { if let ptr = $0 { free(ptr) } } }
        var argv = cArgs
        argv.append(nil)

        let envStrings = environment.map { "\($0.key)=\($0.value)" }
        let cEnv = envStrings.map { strdup($0) }
        defer { cEnv.forEach { if let ptr = $0 { free(ptr) } } }
        var envp = cEnv
        envp.append(nil)

        var pid: pid_t = 0
        let spawnStatus = executable.withCString { path in
            posix_spawn(&pid, path, &actions, &attr, &argv, &envp)
        }
        guard spawnStatus == 0 else {
            return .failure("posix_spawn failed: \(String(cString: strerror(spawnStatus)))")
        }
        return .success(pid)
    }
}
