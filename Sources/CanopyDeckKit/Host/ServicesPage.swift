import AppKit
import CanopyToolWire
import Darwin
import Observation
import SwiftUI

/// 供 `ServicesPage`、`ProjectsWindowView` 与设置窗口共用的项目目录选择器。
@MainActor
public enum ServiceDirectoryPicker {
    private static weak var activePanel: NSOpenPanel?

    private static func canonicalPath(_ rawPath: String) -> String {
        SafeSymlink.canonicalPath(rawPath)
    }

    private static func makePanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = String(localized: "添加目录", bundle: .module)
        panel.message = String(localized: "选择包含项目的目录（支持 Workspace，最多向下扫描 2 层）", bundle: .module)
        return panel
    }

    public static func chooseDirectory(using kernel: Kernel = .shared) -> String? {
        if let hook = kernel.hooks.chooseDirectory {
            return hook()
        }
        return chooseDirectoryDirect()
    }

    /// 若已有打开中的目录选择面板则将其前置并返回 `true`，供 Popover 调用方避免抢回焦点。
    @discardableResult
    public static func focusExistingPanelIfOpen() -> Bool {
        guard let existing = activePanel else { return false }
        existing.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return true
    }

    public static func chooseDirectoryDirect() -> String? {
        if focusExistingPanelIfOpen() {
            return nil
        }
        let panel = makePanel()
        activePanel = panel
        defer { activePanel = nil }
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return nil }
        return url.path
    }

    /// 非阻塞打开目录选择面板，避免模态 `runModal()` 卡住主线程上的本地控制面请求，并与模态入口互斥复用同一实例。
    public static func chooseDirectoryAsync(onSelect: @escaping @MainActor (String?) -> Void) {
        if focusExistingPanelIfOpen() {
            return
        }
        let panel = makePanel()
        activePanel = panel
        panel.begin { response in
            let path = (response == .OK) ? panel.url?.path : nil
            MainActor.assumeIsolated {
                if activePanel === panel {
                    activePanel = nil
                }
                onSelect(path)
            }
        }
    }

    public static func addDirectory(_ path: String, to settingsStore: SettingsStore = .shared) {
        let targetCanonical = canonicalPath(path)
        guard !targetCanonical.isEmpty else { return }
        settingsStore.update { settings in
            let exists = settings.serviceScanDirectories.contains { canonicalPath($0) == targetCanonical }
            if !exists {
                settings.serviceScanDirectories.append(targetCanonical)
            }
        }
    }

    public static func removeDirectory(_ path: String, from settingsStore: SettingsStore = .shared) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let removedCanonical = trimmed.isEmpty ? "" : SafeSymlink.canonicalPath(trimmed)
        settingsStore.update { settings in
            settings.serviceScanDirectories.removeAll { $0 == path }
            guard !removedCanonical.isEmpty, removedCanonical != "/" else { return }
            let remainingRoots = settings.serviceScanDirectories.compactMap { raw -> String? in
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { return nil }
                let canonical = SafeSymlink.canonicalPath(cleaned)
                return (canonical.isEmpty || canonical == "/") ? nil : canonical
            }
            func shouldPruneProjectID(_ id: String) -> Bool {
                guard !id.hasPrefix(CustomServiceSpec.ID_PREFIX) else { return false }
                let candidate = SafeSymlink.canonicalPath(id)
                guard !candidate.isEmpty, candidate != "/" else { return false }
                let inRemoved = (candidate == removedCanonical || candidate.hasPrefix(removedCanonical + "/"))
                guard inRemoved else { return false }
                return !remainingRoots.contains { root in
                    candidate == root || candidate.hasPrefix(root + "/")
                }
            }
            settings.pinnedProjectIDs.removeAll(where: shouldPruneProjectID)
            settings.lastScriptByProject = settings.lastScriptByProject.filter { !shouldPruneProjectID($0.key) }
        }
    }
}

/// 供 `ServicesPage` 与 L3 `ProjectsWindowView` 共用的状态控制器，消除启停/重启/日志/两段确认逻辑双写。
@MainActor
@Observable
final class ServicesViewModel {
    static let LOG_PREVIEW_LINES = 40
    static let MAX_GREP_BYTES = 200

    let kernel: Kernel
    let settingsStore: SettingsStore
    var busyKeys: Set<String> = []
    var expandedLogKey: String?
    var expandedExitID: String?
    var expandedProjectKey: String?
    var logLinesByInstanceKey: [String: [String]] = [:]
    var logOffsetsByInstanceKey: [String: UInt64] = [:]
    var logFileTokensByInstanceKey: [String: String] = [:]
    /// 按 `service.id`（而非 `instanceKey`）保存过滤词，保证重启服务后过滤条件保留。
    var logGrepByServiceID: [String: String] = [:]
    var logFollowingKey: String?
    var exitLogLinesByID: [String: [String]] = [:]
    var feedback: String?
    var feedbackIsFailure = false
    var armedStopKey: String?

    @ObservationIgnored private var feedbackToken = 0
    @ObservationIgnored private var armToken = 0
    @ObservationIgnored private var followTask: Task<Void, Never>?
    @ObservationIgnored private var logRequestGeneration: [String: Int] = [:]
    @ObservationIgnored private var inFlightFullLogCounts: [String: Int] = [:]

    init(kernel: Kernel, settingsStore: SettingsStore = .shared) {
        self.kernel = kernel
        self.settingsStore = settingsStore
    }

    static func instanceKey(for service: ManagedService) -> String {
        "\(service.id):\(service.startedAt)"
    }

    var isServiceAvailable: Bool {
        kernel.commands.contains { $0.id == AssistantCommandPolicy.servicesRefresh }
    }

    /// 扫描目录、自定义服务与运行中服务三者皆空时才视作未配置态，确保仍可管理/停止存量项。
    static func hasNoConfiguredEntries(
        scanDirectories: [String],
        customServices: [CustomServiceSpec],
        runningServices: [ManagedService]
    ) -> Bool {
        scanDirectories.isEmpty && customServices.isEmpty && runningServices.isEmpty
    }

    func isServiceBusy(_ service: ManagedService) -> Bool {
        busyKeys.contains("stop:\(service.id)") || busyKeys.contains("restart:\(service.id)")
    }

    func isStarting(projectID: String, script: String) -> Bool {
        busyKeys.contains("start:\(projectID):\(script)")
    }

    func pruneStaleState(
        for services: [ManagedService],
        exits: [ExitedServiceRecord] = [],
        projects: [ProjectSummary]? = nil
    ) {
        let liveKeys = Set(services.map(Self.instanceKey(for:)))
        let liveServiceIDs = Set(services.map(\.id))
        let runningGroupKeys = Set(services.map(\.projectGroupKey))
        if let expanded = expandedLogKey, !liveKeys.contains(expanded) {
            expandedLogKey = nil
        }
        if let following = logFollowingKey, !liveKeys.contains(following) {
            stopFollowing()
        }
        if let armed = armedStopKey, !liveKeys.contains(armed) {
            armedStopKey = nil
            armToken += 1
        }
        if let expandedProjectKey {
            if expandedProjectKey.hasPrefix("running:") {
                let instance = String(expandedProjectKey.dropFirst("running:".count))
                if !liveKeys.contains(instance) {
                    self.expandedProjectKey = nil
                }
            } else if expandedProjectKey.hasPrefix("recent:") {
                let projectID = String(expandedProjectKey.dropFirst("recent:".count))
                let projectStillExists = projects.map { $0.contains { $0.id == projectID } } ?? true
                if runningGroupKeys.contains(projectID) || !projectStillExists {
                    self.expandedProjectKey = nil
                }
            } else if expandedProjectKey.hasPrefix("search:"), let projects {
                let projectID = String(expandedProjectKey.dropFirst("search:".count))
                if !projects.contains(where: { $0.id == projectID }) {
                    self.expandedProjectKey = nil
                }
            }
        }
        logLinesByInstanceKey = logLinesByInstanceKey.filter { liveKeys.contains($0.key) }
        logOffsetsByInstanceKey = logOffsetsByInstanceKey.filter { liveKeys.contains($0.key) }
        logFileTokensByInstanceKey = logFileTokensByInstanceKey.filter { liveKeys.contains($0.key) }
        logGrepByServiceID = logGrepByServiceID.filter {
            liveServiceIDs.contains($0.key) || busyKeys.contains("restart:\($0.key)")
        }
        let exitIDs = Set(exits.map(\.serviceID))
        if let expandedExitID, !exitIDs.contains(expandedExitID) {
            self.expandedExitID = nil
        }
        exitLogLinesByID = exitLogLinesByID.filter { exitIDs.contains($0.key) }
    }

    func resetTransientState() {
        stopFollowing()
        expandedLogKey = nil
        expandedExitID = nil
        expandedProjectKey = nil
        armedStopKey = nil
        armToken += 1
    }

    func toggleProjectDrawer(for key: String) {
        if expandedProjectKey == key {
            expandedProjectKey = nil
        } else {
            expandedProjectKey = key
        }
    }

    func stopFollowing() {
        followTask?.cancel()
        followTask = nil
        logFollowingKey = nil
    }

    func toggleFollow(for service: ManagedService) {
        let key = Self.instanceKey(for: service)
        if logFollowingKey == key {
            stopFollowing()
        } else {
            startFollowing(service)
        }
    }

    func startFollowing(_ service: ManagedService) {
        let key = Self.instanceKey(for: service)
        stopFollowing()
        logFollowingKey = key
        followTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: FluidTheme.Dimension.SERVICES_LOG_FOLLOW_INTERVAL_NS)
                } catch {
                    break
                }
                guard let self, !Task.isCancelled, self.logFollowingKey == key else { break }
                let stillLive = self.kernel.servicesSnapshot.services.contains { Self.instanceKey(for: $0) == key }
                guard stillLive else {
                    self.stopFollowing()
                    break
                }
                if !self.busyKeys.contains("logs:\(key)") {
                    self.loadLogs(for: service, incremental: true)
                }
            }
        }
    }

    func refreshServices() {
        busyKeys.insert("refresh")
        Task {
            let result = await kernel.performCommand(AssistantCommandPolicy.servicesRefresh, silent: true)
            busyKeys.remove("refresh")
            if result.isFailure {
                showFailure(result.message)
            }
        }
    }

    func startService(project: ProjectSummary, script: String, rememberAsDefault: Bool = true) {
        let target = (project.customServiceID != nil) ? project.id : project.path
        let key = "start:\(project.id):\(script)"
        if rememberAsDefault {
            setDefaultScript(script, for: project)
        }
        busyKeys.insert(key)
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesEnsure,
                paths: [target, script, ServiceStarter.user.rawValue],
                silent: true
            )
            busyKeys.remove(key)
            showCommandOutcome(result)
        }
    }

    func setDefaultScript(_ script: String, for project: ProjectSummary) {
        guard project.scripts.contains(script) else { return }
        settingsStore.update { settings in
            settings.lastScriptByProject[project.id] = script
        }
    }

    func togglePin(for projectID: String) {
        settingsStore.update { settings in
            if settings.pinnedProjectIDs.contains(projectID) {
                settings.pinnedProjectIDs.removeAll { $0 == projectID }
            } else {
                settings.pinnedProjectIDs.append(projectID)
            }
        }
    }

    func restartExited(_ exit: ExitedServiceRecord) {
        let target = exit.customServiceID.map { "\(CustomServiceSpec.ID_PREFIX)\($0)" } ?? exit.projectPath
        let key = "restart-exit:\(exit.serviceID)"
        busyKeys.insert(key)
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesEnsure,
                paths: [target, exit.script, ServiceStarter.user.rawValue],
                silent: true
            )
            busyKeys.remove(key)
            if !result.isFailure && expandedExitID == exit.serviceID {
                expandedExitID = nil
            }
            showCommandOutcome(result)
        }
    }

    func dismissExit(_ exit: ExitedServiceRecord) {
        let key = "dismiss-exit:\(exit.serviceID)"
        busyKeys.insert(key)
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesExitDismiss,
                paths: [exit.serviceID],
                silent: true
            )
            busyKeys.remove(key)
            if !result.isFailure && expandedExitID == exit.serviceID {
                expandedExitID = nil
            }
            if result.isFailure {
                showFailure(result.message)
            }
        }
    }

    func toggleExitLogs(for exit: ExitedServiceRecord) {
        if expandedExitID == exit.serviceID {
            expandedExitID = nil
            return
        }
        expandedExitID = exit.serviceID
        exitLogLinesByID[exit.serviceID] = exit.errorTail
        let key = "exit-logs:\(exit.serviceID)"
        busyKeys.insert(key)
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesLogs,
                paths: [exit.serviceID, String(Self.LOG_PREVIEW_LINES)],
                silent: true
            )
            busyKeys.remove(key)
            if let tail = result.serviceLogs {
                exitLogLinesByID[exit.serviceID] = tail.lines
            }
        }
    }

    func restartService(_ service: ManagedService) {
        let key = "restart:\(service.id)"
        busyKeys.insert(key)
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesRestart,
                paths: [service.id],
                silent: true
            )
            busyKeys.remove(key)
            pruneStaleState(for: kernel.servicesSnapshot.services, exits: kernel.servicesSnapshot.recentExits)
            showCommandOutcome(result)
        }
    }

    func stopService(_ service: ManagedService) {
        armedStopKey = nil
        armToken += 1
        let stopKey = "stop:\(service.id)"
        let logKey = Self.instanceKey(for: service)
        busyKeys.insert(stopKey)
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesStop,
                paths: [service.id],
                silent: true
            )
            busyKeys.remove(stopKey)
            if !result.isFailure && expandedLogKey == logKey {
                expandedLogKey = nil
            }
            showCommandOutcome(result)
        }
    }

    func handleConfirmedStop(_ service: ManagedService) {
        let key = Self.instanceKey(for: service)
        if armedStopKey == key {
            armedStopKey = nil
            armToken += 1
            stopService(service)
            return
        }
        armedStopKey = key
        armToken += 1
        let currentToken = armToken
        showFeedback(
            String(localized: "再点一次确认停止", bundle: .module),
            isFailure: false,
            duration: Double(FluidTheme.Dimension.SERVICES_DELETE_CONFIRM_TIMEOUT_NS) / 1_000_000_000.0
        )
        Task {
            try? await Task.sleep(nanoseconds: FluidTheme.Dimension.SERVICES_DELETE_CONFIRM_TIMEOUT_NS)
            if armToken == currentToken {
                armedStopKey = nil
            }
        }
    }

    func openService(_ service: ManagedService) {
        Task {
            let result = await kernel.performCommand(AssistantCommandPolicy.servicesOpen, paths: [service.id], silent: true)
            if result.isFailure {
                showFailure(result.message)
            }
        }
    }

    func runProjectCommand(_ commandID: String, path: String) {
        Task {
            let result = await kernel.performCommand(commandID, paths: [path], silent: true)
            if result.isFailure {
                showFailure(result.message)
            }
        }
    }

    func copyURL(_ urlText: String) {
        PasteboardHelper.copy(urlText)
        showFeedback(String(localized: "已拷贝地址", bundle: .module), isFailure: false)
    }

    func copyPath(_ path: String) {
        PasteboardHelper.copy(path)
        showFeedback(String(localized: "已拷贝路径", bundle: .module), isFailure: false)
    }

    func copyLogs(_ lines: [String]) {
        PasteboardHelper.copy(lines.joined(separator: "\n"))
        showFeedback(String(localized: "已拷贝日志", bundle: .module), isFailure: false)
    }

    /// 仅允许打开 `Services/logs` 目录内真实 `.log` 普通文件，阻止软链或任意可执行文件被 LaunchServices 启动。
    static func validatedLogFileURL(
        _ rawPath: String,
        allowedLogsRoot: URL = HostPaths.root().appendingPathComponent("Services/logs", isDirectory: true)
    ) -> URL? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/") else { return nil }
        let candidateURL = URL(fileURLWithPath: trimmed)
        guard candidateURL.pathExtension.lowercased() == "log" else { return nil }
        var statBuf = stat()
        guard lstat(trimmed, &statBuf) == 0,
              (statBuf.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }
        let canonicalRoot = SafeSymlink.canonicalPath(allowedLogsRoot.path)
        let canonicalFile = SafeSymlink.canonicalPath(trimmed)
        guard !canonicalRoot.isEmpty,
              canonicalFile.hasPrefix(canonicalRoot + "/") else {
            return nil
        }
        return URL(fileURLWithPath: canonicalFile)
    }

    func openLogFile(_ path: String) {
        guard let url = Self.validatedLogFileURL(path) else {
            showFailure(String(localized: "日志文件路径无效或已被替换为符号链接", bundle: .module))
            return
        }
        if !NSWorkspace.shared.open(url) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func setLogGrep(_ text: String, for service: ManagedService) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.utf8.count > Self.MAX_GREP_BYTES {
            showFailure(String(localized: "过滤关键词过长（最多 200 字节）", bundle: .module))
            return
        }
        let key = Self.instanceKey(for: service)
        if trimmed.isEmpty {
            logGrepByServiceID.removeValue(forKey: service.id)
        } else {
            logGrepByServiceID[service.id] = trimmed
        }
        logOffsetsByInstanceKey.removeValue(forKey: key)
        logFileTokensByInstanceKey.removeValue(forKey: key)
        loadLogs(for: service, incremental: false)
    }

    /// 展开并跟随日志（若已展开则刷新并保持展开，不折叠）。
    func showLogs(for service: ManagedService) {
        let key = Self.instanceKey(for: service)
        expandedLogKey = key
        expandedExitID = nil
        logOffsetsByInstanceKey.removeValue(forKey: key)
        logFileTokensByInstanceKey.removeValue(forKey: key)
        loadLogs(for: service, incremental: false)
        startFollowing(service)
    }

    func toggleLogs(for service: ManagedService) {
        let key = Self.instanceKey(for: service)
        if expandedLogKey == key {
            expandedLogKey = nil
            if logFollowingKey == key {
                stopFollowing()
            }
            return
        }
        showLogs(for: service)
    }

    func loadLogs(for service: ManagedService, incremental: Bool = false) {
        let key = Self.instanceKey(for: service)
        let busyKey = "logs:\(key)"
        let nextGen = (logRequestGeneration[key] ?? 0) + 1
        logRequestGeneration[key] = nextGen
        let grep = logGrepByServiceID[service.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let offset = incremental ? logOffsetsByInstanceKey[key] : nil
        let token = incremental ? logFileTokensByInstanceKey[key] : nil
        if !incremental {
            inFlightFullLogCounts[key, default: 0] += 1
            busyKeys.insert(busyKey)
        }
        var args = [service.id, String(Self.LOG_PREVIEW_LINES)]
        if offset != nil || !grep.isEmpty || token != nil {
            args.append(offset.map(String.init) ?? "")
            if !grep.isEmpty || token != nil {
                args.append(grep)
                if let token {
                    args.append(token)
                }
            }
        }
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesLogs,
                paths: args,
                silent: true
            )
            if !incremental {
                let remaining = (inFlightFullLogCounts[key] ?? 1) - 1
                if remaining <= 0 {
                    inFlightFullLogCounts.removeValue(forKey: key)
                    busyKeys.remove(busyKey)
                } else {
                    inFlightFullLogCounts[key] = remaining
                }
            }
            // 仅在原实例仍存活且请求未过期时回填日志，避免切换过滤词或停止服务后迟到结果覆盖状态。
            let stillLive = kernel.servicesSnapshot.services.contains { Self.instanceKey(for: $0) == key }
            guard stillLive, logRequestGeneration[key] == nextGen else { return }
            if let tail = result.serviceLogs {
                logOffsetsByInstanceKey[key] = tail.nextOffset
                if let fileToken = tail.fileToken {
                    logFileTokensByInstanceKey[key] = fileToken
                }
                if !incremental || tail.didReset {
                    logLinesByInstanceKey[key] = tail.lines
                } else if !tail.lines.isEmpty {
                    var merged = logLinesByInstanceKey[key] ?? []
                    merged.append(contentsOf: tail.lines)
                    if merged.count > FluidTheme.Dimension.SERVICES_LOG_MAX_BUFFERED_LINES {
                        merged = Array(merged.suffix(FluidTheme.Dimension.SERVICES_LOG_MAX_BUFFERED_LINES))
                    }
                    logLinesByInstanceKey[key] = merged
                }
            } else if result.isFailure && !incremental {
                showFailure(result.message)
            }
        }
    }

    private func showCommandOutcome(_ result: CommandRunResult) {
        if result.isFailure {
            showFailure(result.message)
        } else {
            showFeedback(result.message, isFailure: false)
        }
    }

    private func showFailure(_ message: String) {
        let text = message.isEmpty
            ? String(localized: "操作失败：开发服务工具不可用", bundle: .module)
            : message
        showFeedback(text, isFailure: true)
    }

    func showFeedback(
        _ message: String,
        isFailure: Bool,
        duration: TimeInterval = FluidTheme.Timing.TOAST_DISPLAY_DURATION
    ) {
        guard !message.isEmpty else { return }
        feedback = message
        feedbackIsFailure = isFailure
        feedbackToken += 1
        let token = feedbackToken
        // 失败信息（可能包含崩溃日志尾）保留供用户手动关闭，避免 2 秒内闪没。
        guard !isFailure else { return }
        Task {
            try? await Task.sleep(for: .seconds(duration))
            if feedbackToken == token {
                clearFeedback()
            }
        }
    }

    func clearFeedback() {
        feedback = nil
        feedbackIsFailure = false
    }
}

struct ServiceMicroBadge: View {
    let text: String
    let accent: Bool
    var positive: Bool = false
    var maxWidth: CGFloat = FluidTheme.Dimension.SERVICES_BADGE_MAX_WIDTH

    var body: some View {
        let foreground: Color = positive
            ? FluidTheme.Ink.success
            : (accent ? FluidTheme.Ink.error : FluidTheme.Ink.secondary)
        let fill: Color = positive
            ? FluidTheme.Surface.sageTint
            : (accent ? FluidTheme.Surface.terracottaTint : FluidTheme.Surface.switchWell)
        Text(text)
            .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE, weight: .medium, design: .monospaced))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: maxWidth)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, FluidTheme.Dimension.SERVICES_BADGE_HORIZONTAL_PADDING + 2)
            .padding(.vertical, FluidTheme.Dimension.SERVICES_BADGE_VERTICAL_PADDING + 0.5)
            .background(Capsule().fill(fill))
    }
}

struct ServiceFeedbackBanner: View {
    let message: String
    let isFailure: Bool
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if isFailure {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(message)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: FluidTheme.Dimension.SERVICES_ERROR_MAX_HEIGHT)
            } else {
                Text(message)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.caption)
            }
            .buttonStyle(PressButtonStyle())
            .help(String(localized: "关闭提示", bundle: .module))
            .accessibilityLabel(String(localized: "关闭提示", bundle: .module))
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(isFailure ? FluidTheme.Surface.terracottaTint : FluidTheme.Surface.card)
        )
    }
}

struct ServiceLogPreviewBox: View {
    var viewModel: ServicesViewModel
    let service: ManagedService
    let maxHeight: CGFloat
    var showsFilter: Bool = false

    @State private var grepDraft = ""

    var body: some View {
        let key = ServicesViewModel.instanceKey(for: service)
        let lines = viewModel.logLinesByInstanceKey[key] ?? []
        let loading = viewModel.busyKeys.contains("logs:\(key)")
        let following = viewModel.logFollowingKey == key
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text(loading ? String(localized: "读取中…", bundle: .module) : String(localized: "日志", bundle: .module))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.caption)
                if showsFilter {
                    HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                        TextField(
                            "",
                            text: $grepDraft,
                            prompt: Text("过滤日志", bundle: .module)
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .onSubmit {
                            viewModel.setLogGrep(grepDraft, for: service)
                        }
                        if !grepDraft.isEmpty {
                            Button {
                                grepDraft = ""
                                viewModel.setLogGrep("", for: service)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE))
                                    .foregroundStyle(FluidTheme.Ink.caption)
                            }
                            .buttonStyle(PressButtonStyle())
                            .help(String(localized: "清空过滤", bundle: .module))
                            .accessibilityLabel(String(localized: "清空过滤", bundle: .module))
                        }
                    }
                    .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(FluidTheme.Canvas.page)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                            .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                    )
                    .frame(maxWidth: FluidTheme.Panel.INPUT_FIELD_WIDTH + 40)
                }
                Spacer(minLength: 0)
                Button {
                    viewModel.toggleFollow(for: service)
                } label: {
                    HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                        Circle()
                            .fill(following ? FluidTheme.ColorPalette.RUNNING_STRONG : FluidTheme.Ink.disabled)
                            .frame(width: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE)
                        Text("跟随", bundle: .module)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(following ? FluidTheme.Ink.primary : FluidTheme.Ink.caption)
                    }
                }
                .buttonStyle(PressButtonStyle())
                .help(following ? String(localized: "暂停自动刷新", bundle: .module) : String(localized: "开启自动刷新", bundle: .module))
                .accessibilityLabel(String(localized: "跟随", bundle: .module))
                .accessibilityValue(following ? String(localized: "开启自动刷新", bundle: .module) : String(localized: "暂停自动刷新", bundle: .module))
                .accessibilityAddTraits(following ? .isSelected : [])
                HoverIconButton(
                    systemName: "doc.on.doc",
                    help: String(localized: "拷贝日志", bundle: .module),
                    disabled: lines.isEmpty,
                    iconFontSize: FluidTheme.Panel.ROW_HINT_FONT_SIZE,
                    tooltipPlacement: .above
                ) {
                    viewModel.copyLogs(lines)
                }
                HoverIconButton(
                    systemName: "arrow.up.right.square",
                    help: String(localized: "打开日志文件", bundle: .module),
                    iconFontSize: FluidTheme.Panel.ROW_HINT_FONT_SIZE,
                    tooltipPlacement: .above
                ) {
                    viewModel.openLogFile(service.logPath)
                }
                HoverIconButton(
                    systemName: "arrow.clockwise",
                    help: String(localized: "刷新日志", bundle: .module),
                    spinning: loading,
                    disabled: loading,
                    iconFontSize: FluidTheme.Panel.ROW_HINT_FONT_SIZE,
                    tooltipPlacement: .above
                ) {
                    viewModel.loadLogs(for: service, incremental: false)
                }
            }
            .zIndex(2)
            ServiceLogLinesScrollView(lines: lines, loading: loading, maxHeight: maxHeight)
        }
        .padding(FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .background(FluidTheme.Canvas.page)
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                .strokeBorder(FluidTheme.Surface.hairline, lineWidth: 1)
        )
        .onAppear {
            grepDraft = viewModel.logGrepByServiceID[service.id] ?? ""
        }
        .onChange(of: service.id) { _, newID in
            grepDraft = viewModel.logGrepByServiceID[newID] ?? ""
        }
    }
}

private struct ServiceLogLinesScrollView: View {
    let lines: [String]
    let loading: Bool
    let maxHeight: CGFloat

    var body: some View {
        if lines.isEmpty && !loading {
            Text("暂无日志输出", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        let isError = ServicePresentationHelper.isErrorLogLine(line)
                        Text(verbatim: ServicePresentationHelper.boundedDisplayLine(line))
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                            .foregroundStyle(isError ? FluidTheme.Ink.error : FluidTheme.Ink.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxHeight: maxHeight)
        }
    }
}

struct ServiceExitLogBox: View {
    var viewModel: ServicesViewModel
    let exit: ExitedServiceRecord
    let maxHeight: CGFloat

    var body: some View {
        let lines = viewModel.exitLogLinesByID[exit.serviceID] ?? exit.errorTail
        let loading = viewModel.busyKeys.contains("exit-logs:\(exit.serviceID)")
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text(loading ? String(localized: "读取中…", bundle: .module) : String(localized: "退出日志", bundle: .module))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.caption)
                Spacer(minLength: 0)
                HoverIconButton(
                    systemName: "doc.on.doc",
                    help: String(localized: "拷贝日志", bundle: .module),
                    disabled: lines.isEmpty,
                    iconFontSize: FluidTheme.Panel.ROW_HINT_FONT_SIZE,
                    tooltipPlacement: .above
                ) {
                    viewModel.copyLogs(lines)
                }
                HoverIconButton(
                    systemName: "arrow.up.right.square",
                    help: String(localized: "打开日志文件", bundle: .module),
                    iconFontSize: FluidTheme.Panel.ROW_HINT_FONT_SIZE,
                    tooltipPlacement: .above
                ) {
                    viewModel.openLogFile(exit.logPath)
                }
            }
            .zIndex(2)
            ServiceLogLinesScrollView(lines: lines, loading: loading, maxHeight: maxHeight)
        }
        .padding(FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .background(FluidTheme.Canvas.page)
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                .strokeBorder(FluidTheme.Surface.hairline, lineWidth: 1)
        )
    }
}

struct ServiceExternalActionsMenuItems: View {
    var viewModel: ServicesViewModel
    let path: String
    let includeRevealInFinder: Bool

    var body: some View {
        let kernel = viewModel.kernel
        if kernel.commands.contains(where: { $0.id == AssistantCommandPolicy.openInTerminal }) {
            Button(String(localized: "在终端打开", bundle: .module)) {
                viewModel.runProjectCommand(AssistantCommandPolicy.openInTerminal, path: path)
            }
        }
        if kernel.commands.contains(where: { $0.id == AssistantCommandPolicy.openInEditor }) {
            Button(String(localized: "在编辑器打开", bundle: .module)) {
                viewModel.runProjectCommand(AssistantCommandPolicy.openInEditor, path: path)
            }
        }
        if includeRevealInFinder {
            Button(String(localized: "在访达中显示", bundle: .module)) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
        Button(String(localized: "拷贝路径", bundle: .module)) {
            viewModel.copyPath(path)
        }
    }
}

/// 纯扁平项目级右键菜单：置顶与外部打开/拷贝路径，不混入命令列表或「设为默认命令」子菜单。
struct ServiceProjectContextMenu: View {
    var viewModel: ServicesViewModel
    let path: String
    let includeRevealInFinder: Bool
    var isPinned: Bool? = nil
    var onTogglePin: (() -> Void)? = nil

    var body: some View {
        if let isPinned, let onTogglePin {
            Button(isPinned ? String(localized: "取消置顶", bundle: .module) : String(localized: "置顶项目", bundle: .module), action: onTogglePin)
            Divider()
        }
        ServiceExternalActionsMenuItems(
            viewModel: viewModel,
            path: path,
            includeRevealInFinder: includeRevealInFinder
        )
    }
}

/// 受管开发服务启动器 L2 面板：默认呈现「异常退出」「正在运行」「已完成」与「常用与最近」，搜索自动露出匹配脚本。
struct ServicesPage: View {
    var kernel: Kernel
    var settingsStore = SettingsStore.shared

    @State private var viewModel: ServicesViewModel
    @State private var query = ""
    @State private var hoveredRowKey: String?
    @State private var emptyStateHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var bodyHeight: CGFloat = 0

    init(kernel: Kernel, settingsStore: SettingsStore = .shared) {
        self.kernel = kernel
        self.settingsStore = settingsStore
        _viewModel = State(initialValue: ServicesViewModel(kernel: kernel, settingsStore: settingsStore))
    }

    private var scanDirectories: [String] {
        settingsStore.settings.serviceScanDirectories
    }

    private var snapshot: ServicesSnapshot {
        kernel.servicesSnapshot
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredProjects: [ProjectSummary] {
        guard !trimmedQuery.isEmpty else { return snapshot.projects }
        return snapshot.projects.filter { $0.matches(query: trimmedQuery) }
    }

    private var pinnedProjects: [ProjectSummary] {
        let pinnedIDs = settingsStore.settings.pinnedProjectIDs
        guard !pinnedIDs.isEmpty else { return [] }
        let runningKeys = Set(snapshot.services.map(\.projectGroupKey))
        let byID = Dictionary(snapshot.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return pinnedIDs.compactMap { id in
            guard seen.insert(id).inserted, !runningKeys.contains(id), let project = byID[id] else { return nil }
            return project
        }
    }

    private var recentProjects: [ProjectSummary] {
        let runningKeys = Set(snapshot.services.map(\.projectGroupKey))
        let pinnedSet = Set(settingsStore.settings.pinnedProjectIDs)
        let idle = snapshot.projects.filter { !runningKeys.contains($0.id) && !pinnedSet.contains($0.id) }
        let sorted = idle.sorted { lhs, rhs in
            if lhs.lastUsedAt != rhs.lastUsedAt {
                return lhs.lastUsedAt > rhs.lastUsedAt
            }
            let lhsLaunch = ProjectScriptClassifier.hasLaunchScript(lhs)
            let rhsLaunch = ProjectScriptClassifier.hasLaunchScript(rhs)
            if lhsLaunch != rhsLaunch {
                return lhsLaunch && !rhsLaunch
            }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.path < rhs.path
        }
        return Array(sorted.prefix(FluidTheme.Dimension.SERVICES_RECENT_PROJECT_LIMIT))
    }

    private var isEmptyDirectory: Bool {
        // 移除全部扫描目录与自定义服务后，只要仍有运行中或退出记录（异常/已完成），必须继续展示列表以保留操作入口。
        ServicesViewModel.hasNoConfiguredEntries(
            scanDirectories: scanDirectories,
            customServices: settingsStore.settings.customServices,
            runningServices: snapshot.services
        ) && snapshot.recentExits.isEmpty
    }

    private var measuredTotalHeight: CGFloat {
        let inner: CGFloat
        if isEmptyDirectory {
            guard emptyStateHeight > 0 else { return 0 }
            inner = emptyStateHeight
        } else {
            guard headerHeight > 0 && bodyHeight > 0 else { return 0 }
            inner = headerHeight + FluidTheme.Panel.SECTION_SPACING + bodyHeight
        }
        return inner + FluidTheme.Chrome.FACE_CARD_PADDING * 2
    }

    var body: some View {
        Group {
            if isEmptyDirectory {
                emptyDirectoryState
            } else {
                configuredContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preference(key: PopoverContentHeightKey.self, value: measuredTotalHeight)
        .onChange(of: snapshot.services) { _, services in
            viewModel.pruneStaleState(for: services, exits: snapshot.recentExits, projects: snapshot.projects)
        }
        .onChange(of: snapshot.recentExits) { _, exits in
            viewModel.pruneStaleState(for: snapshot.services, exits: exits, projects: snapshot.projects)
        }
        .onChange(of: snapshot.projects) { _, projects in
            viewModel.pruneStaleState(for: snapshot.services, exits: snapshot.recentExits, projects: projects)
        }
        .onDisappear {
            viewModel.resetTransientState()
        }
    }

    private var emptyDirectoryState: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: FluidTheme.Chrome.FINDER_TARGET_ICON_SIZE, weight: .regular))
                .foregroundStyle(FluidTheme.Ink.secondary)
            Text("尚未添加项目目录或自定义服务", bundle: .module)
                .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE + 2, weight: .medium))
                .foregroundStyle(FluidTheme.Ink.primary)
            Text("可扫描 package.json 目录，或在全部项目中登记自定义前台命令", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
                .multilineTextAlignment(.center)
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                ServicesEmptyActionButton(
                    title: String(localized: "添加项目目录…", bundle: .module),
                    isProminent: true
                ) {
                    if let path = ServiceDirectoryPicker.chooseDirectory(using: kernel) {
                        ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                    }
                }
                if let openAll = kernel.onOpenProjectsWindow {
                    ServicesEmptyActionButton(
                        title: String(localized: "管理自定义服务…", bundle: .module),
                        isProminent: false,
                        action: openAll
                    )
                }
            }
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .fixedSize(horizontal: false, vertical: true)
        .onMeasureHeight { emptyStateHeight = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var configuredContent: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                toolbar
                if let feedback = viewModel.feedback, !feedback.isEmpty {
                    ServiceFeedbackBanner(
                        message: feedback,
                        isFailure: viewModel.feedbackIsFailure,
                        onDismiss: { viewModel.clearFeedback() }
                    )
                }
            }
            .onMeasureHeight { headerHeight = $0 }
            .zIndex(2)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
                    if trimmedQuery.isEmpty {
                        defaultSections
                    } else {
                        searchResultsSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onMeasureHeight { bodyHeight = $0 }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var toolbar: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
                TextField(
                    "",
                    text: $query,
                    prompt: Text("搜索项目或脚本", bundle: .module)
                )
                .textFieldStyle(.plain)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.primary)
                .onSubmit {
                    runFirstSearchMatch()
                }
                .onKeyPress(.escape) {
                    guard !query.isEmpty else { return .ignored }
                    query = ""
                    return .handled
                }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                    }
                    .buttonStyle(PressButtonStyle())
                    .help(String(localized: "清空搜索", bundle: .module))
                    .accessibilityLabel(String(localized: "清空搜索", bundle: .module))
                }
            }
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(FluidTheme.Canvas.page)
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                    .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
            )

            if let openAll = kernel.onOpenProjectsWindow {
                toolbarIconButton(
                    systemName: "list.bullet.rectangle",
                    help: String(localized: "全部项目", bundle: .module),
                    disabled: false,
                    action: openAll
                )
            }
            toolbarIconButton(
                systemName: "folder.badge.plus",
                help: String(localized: "添加项目目录…", bundle: .module),
                disabled: false
            ) {
                if let path = ServiceDirectoryPicker.chooseDirectory(using: kernel) {
                    ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                }
            }
            toolbarIconButton(
                systemName: "arrow.clockwise",
                help: String(localized: "刷新服务", bundle: .module),
                spinning: viewModel.busyKeys.contains("refresh"),
                disabled: viewModel.busyKeys.contains("refresh") || !viewModel.isServiceAvailable
            ) {
                viewModel.refreshServices()
            }
        }
    }

    private func toolbarIconButton(
        systemName: String,
        help: String,
        spinning: Bool = false,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HoverIconButton(
            systemName: systemName,
            help: help,
            spinning: spinning,
            disabled: disabled,
            frameSize: FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE,
            filledBackground: true,
            action: action
        )
    }

    private func runFirstSearchMatch() {
        guard !trimmedQuery.isEmpty, let first = filteredProjects.first else { return }
        let matchedScripts = matchingScripts(in: first, query: trimmedQuery)
        let targetScript = matchedScripts.first
            ?? ProjectScriptClassifier.defaultScript(
                for: first,
                preferredByProject: settingsStore.settings.lastScriptByProject
            )
        guard let targetScript else { return }
        if let running = snapshot.services.first(where: { $0.projectGroupKey == first.id && $0.script == targetScript }) {
            viewModel.restartService(running)
        } else {
            viewModel.startService(project: first, script: targetScript)
        }
    }

    private func matchingScripts(in project: ProjectSummary, query: String) -> [String] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return project.scripts.filter { $0.lowercased().contains(needle) }
    }

    private func rowTooltipPlacement(index: Int, total: Int) -> HoverIconButton.TooltipPlacement {
        if index == total - 1 {
            return total == 1 ? .leading : .above
        }
        return .below
    }

    @ViewBuilder
    private var defaultSections: some View {
        let failures = snapshot.recentExits.filter { $0.exitReason.isFailure }
        let completions = snapshot.recentExits.filter { !$0.exitReason.isFailure }
        let pinned = pinnedProjects
        let recent = recentProjects
        let totalRows = failures.count + snapshot.services.count + completions.count + pinned.count + recent.count
        let servicesOffset = failures.count
        let completionsOffset = servicesOffset + snapshot.services.count
        let pinnedOffset = completionsOffset + completions.count
        let recentOffset = pinnedOffset + pinned.count
        if !failures.isEmpty {
            sectionHeader(String(localized: "异常退出", bundle: .module))
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(Array(failures.enumerated()), id: \.element.id) { index, exit in
                    exitedServiceRow(exit, tooltipPlacement: rowTooltipPlacement(index: index, total: totalRows))
                }
            }
            .zIndex(hoveredRowKey?.hasPrefix("exit:") == true ? 10 : 0)
        }

        if !snapshot.services.isEmpty {
            sectionHeader(String(localized: "正在运行", bundle: .module))
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(Array(snapshot.services.enumerated()), id: \.element.id) { index, service in
                    runningServiceRow(service, tooltipPlacement: rowTooltipPlacement(index: servicesOffset + index, total: totalRows))
                }
            }
            .zIndex(hoveredRowKey?.hasPrefix("run:") == true ? 10 : 0)
        }

        if !completions.isEmpty {
            sectionHeader(String(localized: "已完成", bundle: .module))
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(Array(completions.enumerated()), id: \.element.id) { index, exit in
                    exitedServiceRow(exit, tooltipPlacement: rowTooltipPlacement(index: completionsOffset + index, total: totalRows))
                }
            }
            .zIndex(hoveredRowKey?.hasPrefix("done:") == true ? 10 : 0)
        }

        if !pinned.isEmpty || !recent.isEmpty {
            sectionHeader(
                pinned.isEmpty
                    ? String(localized: "最近活跃", bundle: .module)
                    : String(localized: "常用与最近", bundle: .module)
            )
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(Array(pinned.enumerated()), id: \.element.id) { index, project in
                    recentProjectRow(project, isPinned: true, tooltipPlacement: rowTooltipPlacement(index: pinnedOffset + index, total: totalRows))
                }
                ForEach(Array(recent.enumerated()), id: \.element.id) { index, project in
                    recentProjectRow(project, isPinned: false, tooltipPlacement: rowTooltipPlacement(index: recentOffset + index, total: totalRows))
                }
            }
            .zIndex(hoveredRowKey?.hasPrefix("recent:") == true ? 10 : 0)
        } else if snapshot.services.isEmpty && snapshot.recentExits.isEmpty {
            Text(
                snapshot.projects.isEmpty
                    ? (scanDirectories.isEmpty && !settingsStore.settings.customServices.isEmpty
                        ? String(localized: "未找到有效自定义服务，请在全部项目中清理", bundle: .module)
                        : String(localized: "未在配置目录中找到项目", bundle: .module))
                    : String(localized: "没有可展示的项目", bundle: .module)
            )
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, FluidTheme.Panel.CARD_PADDING)
        }
    }

    @ViewBuilder
    private var searchResultsSection: some View {
        if filteredProjects.isEmpty {
            Text("没有匹配的项目或脚本", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, FluidTheme.Panel.CARD_PADDING)
        } else {
            let servicesByGroup = Dictionary(grouping: snapshot.services, by: \.projectGroupKey)
            let totalRows = filteredProjects.count
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                ForEach(Array(filteredProjects.enumerated()), id: \.element.id) { index, project in
                    searchProjectRow(
                        project,
                        runningServices: servicesByGroup[project.id] ?? [],
                        tooltipPlacement: rowTooltipPlacement(index: index, total: totalRows)
                    )
                }
            }
            .zIndex(hoveredRowKey?.hasPrefix("search:") == true ? 10 : 0)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
            .foregroundStyle(FluidTheme.Ink.caption)
    }

    private func exitedServiceRow(_ exit: ExitedServiceRecord, tooltipPlacement: HoverIconButton.TooltipPlacement) -> some View {
        let isFailure = exit.exitReason.isFailure
        let logExpanded = viewModel.expandedExitID == exit.serviceID
        let restarting = viewModel.busyKeys.contains("restart-exit:\(exit.serviceID)")
        let dismissing = viewModel.busyKeys.contains("dismiss-exit:\(exit.serviceID)")
        let rowKey = "\(isFailure ? "exit" : "done"):\(exit.serviceID)"
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Circle()
                    .fill(isFailure ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.ColorPalette.RUNNING_STRONG)
                    .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                        Text(exit.projectName)
                            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                        ServiceMicroBadge(
                            text: exit.script,
                            accent: false,
                            maxWidth: FluidTheme.Dimension.SERVICES_ROW_SCRIPT_BADGE_MAX_WIDTH
                        )
                        ServiceMicroBadge(
                            text: ServicePresentationHelper.exitReasonBadge(exit),
                            accent: isFailure,
                            positive: !isFailure
                        )
                    }
                    Text(PathDisplay.compact(exit.projectPath))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(exit.projectPath)
                }
                Spacer(minLength: 0)
                HoverIconButton(
                    systemName: logExpanded ? "doc.text.fill" : "doc.text",
                    help: String(localized: "查看日志", bundle: .module),
                    active: logExpanded,
                    tooltipPlacement: tooltipPlacement
                ) {
                    viewModel.toggleExitLogs(for: exit)
                }
                HoverIconButton(
                    systemName: isFailure ? "arrow.triangle.2.circlepath" : "play.fill",
                    help: isFailure ? String(localized: "重启服务", bundle: .module) : String(localized: "重新运行", bundle: .module),
                    spinning: restarting,
                    disabled: restarting || dismissing,
                    tooltipPlacement: tooltipPlacement
                ) {
                    viewModel.restartExited(exit)
                }
                HoverIconButton(
                    systemName: "xmark",
                    help: String(localized: "忽略", bundle: .module),
                    disabled: restarting || dismissing,
                    iconFontSize: FluidTheme.Dimension.SERVICES_COMPACT_ICON_FONT_SIZE,
                    tooltipPlacement: tooltipPlacement
                ) {
                    viewModel.dismissExit(exit)
                }
            }
            .zIndex(2)
            if logExpanded {
                ServiceExitLogBox(
                    viewModel: viewModel,
                    exit: exit,
                    maxHeight: FluidTheme.Dimension.SERVICES_LOG_PREVIEW_MAX_HEIGHT
                )
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(isFailure ? FluidTheme.Surface.terracottaTint : FluidTheme.Surface.sageTint)
        )
        .onHover { hovering in
            if hovering {
                hoveredRowKey = rowKey
            } else if hoveredRowKey == rowKey {
                hoveredRowKey = nil
            }
        }
        .zIndex(hoveredRowKey == rowKey ? 10 : 0)
        .contextMenu {
            let groupKey = exit.projectGroupKey
            let pinned = settingsStore.settings.pinnedProjectIDs.contains(groupKey)
            ServiceProjectContextMenu(
                viewModel: viewModel,
                path: exit.projectPath,
                includeRevealInFinder: false,
                isPinned: pinned,
                onTogglePin: { viewModel.togglePin(for: groupKey) }
            )
        }
    }

    private func runningServiceRow(_ service: ManagedService, tooltipPlacement: HoverIconButton.TooltipPlacement) -> some View {
        let isStopping = viewModel.busyKeys.contains("stop:\(service.id)")
        let isRestarting = viewModel.busyKeys.contains("restart:\(service.id)")
        let busy = viewModel.isServiceBusy(service)
        let key = ServicesViewModel.instanceKey(for: service)
        let logExpanded = viewModel.expandedLogKey == key
        let drawerKey = "running:\(key)"
        let rowKey = "run:\(key)"
        let commandsExpanded = viewModel.expandedProjectKey == drawerKey
        let project = snapshot.projects.first { $0.id == service.projectGroupKey }
        let siblingServices = snapshot.services.filter { $0.projectGroupKey == service.projectGroupKey }
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Circle()
                    .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
                    .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                        Text(service.projectName)
                            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                        ServiceMicroBadge(
                            text: service.script,
                            accent: false,
                            maxWidth: FluidTheme.Dimension.SERVICES_ROW_SCRIPT_BADGE_MAX_WIDTH
                        )
                        if service.startedBy == .ai {
                            ServiceMicroBadge(text: "AI", accent: true)
                                .help(String(localized: "由本机助手启动", bundle: .module))
                        }
                    }
                    Text(PathDisplay.compact(service.projectPath))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(service.projectPath)
                }
                Spacer(minLength: 0)
                portActionButton(for: service)
                if project != nil {
                    HoverIconButton(
                        systemName: commandsExpanded ? "chevron.up" : "chevron.down",
                        help: commandsExpanded ? String(localized: "收起命令", bundle: .module) : String(localized: "展开命令", bundle: .module),
                        active: commandsExpanded,
                        iconFontSize: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE,
                        frameSize: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE - 2,
                        tooltipPlacement: tooltipPlacement
                    ) {
                        viewModel.toggleProjectDrawer(for: drawerKey)
                    }
                }
                HoverIconButton(
                    systemName: logExpanded ? "doc.text.fill" : "doc.text",
                    help: String(localized: "查看日志", bundle: .module),
                    active: logExpanded,
                    tooltipPlacement: tooltipPlacement
                ) {
                    viewModel.toggleLogs(for: service)
                }
                HoverIconButton(
                    systemName: "arrow.triangle.2.circlepath",
                    help: String(localized: "重启服务", bundle: .module),
                    spinning: isRestarting,
                    disabled: busy,
                    tooltipPlacement: tooltipPlacement
                ) {
                    viewModel.restartService(service)
                }
                HoverIconButton(
                    systemName: "stop.circle",
                    help: String(localized: "停止服务", bundle: .module),
                    spinning: isStopping,
                    disabled: busy,
                    tooltipPlacement: tooltipPlacement
                ) {
                    viewModel.stopService(service)
                }
            }
            .zIndex(2)

            if commandsExpanded, let project {
                ProjectScriptsDropdownPanel(
                    project: project,
                    runningServices: siblingServices,
                    viewModel: viewModel,
                    settingsStore: settingsStore,
                    onSelect: { viewModel.expandedProjectKey = nil }
                )
            }

            if logExpanded {
                ServiceLogPreviewBox(
                    viewModel: viewModel,
                    service: service,
                    maxHeight: FluidTheme.Dimension.SERVICES_LOG_PREVIEW_MAX_HEIGHT
                )
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        )
        .onHover { hovering in
            if hovering {
                hoveredRowKey = rowKey
            } else if hoveredRowKey == rowKey {
                hoveredRowKey = nil
            }
        }
        .zIndex(hoveredRowKey == rowKey ? 10 : 0)
        .contextMenu {
            let groupKey = service.projectGroupKey
            let pinned = settingsStore.settings.pinnedProjectIDs.contains(groupKey)
            ServiceProjectContextMenu(
                viewModel: viewModel,
                path: service.projectPath,
                includeRevealInFinder: false,
                isPinned: pinned,
                onTogglePin: { viewModel.togglePin(for: groupKey) }
            )
        }
    }

    @ViewBuilder
    private func portActionButton(for service: ManagedService) -> some View {
        if let firstPort = service.ports.first {
            let label = ":\(firstPort.port)"
            Button {
                viewModel.openService(service)
            } label: {
                Text(label)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                            .fill(FluidTheme.Surface.action)
                    )
            }
            .buttonStyle(PressButtonStyle())
            .help(firstPort.openURL)
            .contextMenu {
                Button(String(localized: "在浏览器打开", bundle: .module)) {
                    viewModel.openService(service)
                }
                Button(String(localized: "拷贝地址", bundle: .module)) {
                    viewModel.copyURL(firstPort.openURL)
                }
            }
        } else if ProjectScriptClassifier.isOneShotTask(service.script, packageManager: service.packageManager) {
            ServiceMicroBadge(text: String(localized: "执行中", bundle: .module), accent: false, positive: true)
        } else if service.isStarting {
            Text("启动中", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
        } else {
            Text("运行中", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
        }
    }

    private func recentProjectRow(_ project: ProjectSummary, isPinned: Bool, tooltipPlacement: HoverIconButton.TooltipPlacement) -> some View {
        let drawerKey = "recent:\(project.id)"
        let commandsExpanded = viewModel.expandedProjectKey == drawerKey
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE))
                                .foregroundStyle(FluidTheme.Ink.caption)
                        }
                        Text(project.name)
                            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                        ServiceMicroBadge(text: project.packageManager.rawValue, accent: false)
                    }
                    Text(PathDisplay.compact(project.path))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(project.path)
                }
                Spacer(minLength: 0)
                ProjectCompactRunControls(
                    project: project,
                    runningServices: [],
                    viewModel: viewModel,
                    settingsStore: settingsStore,
                    isExpanded: commandsExpanded,
                    onToggleExpand: { viewModel.toggleProjectDrawer(for: drawerKey) },
                    onSelect: { if commandsExpanded { viewModel.expandedProjectKey = nil } },
                    tooltipPlacement: tooltipPlacement
                )
            }
            .zIndex(2)
            if commandsExpanded {
                ProjectScriptsDropdownPanel(
                    project: project,
                    runningServices: [],
                    viewModel: viewModel,
                    settingsStore: settingsStore,
                    onSelect: { viewModel.expandedProjectKey = nil }
                )
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        )
        .onHover { hovering in
            if hovering {
                hoveredRowKey = drawerKey
            } else if hoveredRowKey == drawerKey {
                hoveredRowKey = nil
            }
        }
        .zIndex(hoveredRowKey == drawerKey ? 10 : 0)
        .contextMenu {
            ServiceProjectContextMenu(
                viewModel: viewModel,
                path: project.path,
                includeRevealInFinder: false,
                isPinned: isPinned,
                onTogglePin: { viewModel.togglePin(for: project.id) }
            )
        }
    }

    private func searchProjectRow(_ project: ProjectSummary, runningServices: [ManagedService], tooltipPlacement: HoverIconButton.TooltipPlacement) -> some View {
        let runningByScript = Dictionary(
            runningServices.map { ($0.script, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let defaultScript = ProjectScriptClassifier.defaultScript(
            for: project,
            preferredByProject: settingsStore.settings.lastScriptByProject
        )
        let drawerKey = "search:\(project.id)"
        let commandsExpanded = viewModel.expandedProjectKey == drawerKey
        // 搜索命中非默认脚本（如 build / lint / mp-weixin）时直接露出匹配芯片，其余通过右侧展开箭头打开下拉框。
        let inlineScripts = Array(
            matchingScripts(in: project, query: trimmedQuery)
                .filter { $0 != defaultScript }
                .prefix(FluidTheme.Dimension.SERVICES_SEARCH_INLINE_MATCH_LIMIT)
        )
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                        if !runningServices.isEmpty {
                            Circle()
                                .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
                                .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                        }
                        Text(project.name)
                            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                        ServiceMicroBadge(text: project.packageManager.rawValue, accent: false)
                    }
                    Text(PathDisplay.compact(project.path))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(project.path)
                }
                Spacer(minLength: 0)
                ProjectCompactRunControls(
                    project: project,
                    runningServices: runningServices,
                    viewModel: viewModel,
                    settingsStore: settingsStore,
                    isExpanded: commandsExpanded,
                    onToggleExpand: { viewModel.toggleProjectDrawer(for: drawerKey) },
                    onSelect: { if commandsExpanded { viewModel.expandedProjectKey = nil } },
                    tooltipPlacement: tooltipPlacement
                )
            }
            .zIndex(2)
            if commandsExpanded {
                ProjectScriptsDropdownPanel(
                    project: project,
                    runningServices: runningServices,
                    viewModel: viewModel,
                    settingsStore: settingsStore,
                    onSelect: { viewModel.expandedProjectKey = nil }
                )
            }
            if !inlineScripts.isEmpty {
                FlowChipLayout(
                    horizontalSpacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING,
                    verticalSpacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING
                ) {
                    ForEach(inlineScripts, id: \.self) { script in
                        SearchInlineScriptChip(
                            project: project,
                            script: script,
                            running: runningByScript[script],
                            viewModel: viewModel
                        )
                    }
                }
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        )
        .onHover { hovering in
            if hovering {
                hoveredRowKey = drawerKey
            } else if hoveredRowKey == drawerKey {
                hoveredRowKey = nil
            }
        }
        .zIndex(hoveredRowKey == drawerKey ? 10 : 0)
        .contextMenu {
            let pinned = settingsStore.settings.pinnedProjectIDs.contains(project.id)
            ServiceProjectContextMenu(
                viewModel: viewModel,
                path: project.path,
                includeRevealInFinder: false,
                isPinned: pinned,
                onTogglePin: { viewModel.togglePin(for: project.id) }
            )
        }
    }
}

private struct ServicesEmptyActionButton: View {
    let title: String
    let isProminent: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                .foregroundStyle(isProminent ? FluidTheme.ColorPalette.ON_BARK : FluidTheme.Ink.primary)
                .padding(.horizontal, FluidTheme.Panel.CARD_PADDING + 2)
                .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                .background(
                    Capsule().fill(
                        isProminent
                            ? (isHovering ? FluidTheme.ColorPalette.BARK.opacity(0.90) : FluidTheme.ColorPalette.BARK)
                            : (isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action)
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
    }
}

private struct SearchInlineScriptChip: View {
    let project: ProjectSummary
    let script: String
    let running: ManagedService?
    var viewModel: ServicesViewModel
    @State private var isHovering = false

    var body: some View {
        let isStarting = viewModel.isStarting(projectID: project.id, script: script)
        let isBusy = running.map { viewModel.isServiceBusy($0) } ?? false
        let isDisabled = isStarting || isBusy
        let isStopping = running.map { viewModel.busyKeys.contains("stop:\($0.id)") } ?? false
        let armed = running.map { viewModel.armedStopKey == ServicesViewModel.instanceKey(for: $0) } ?? false
        let fill: Color = {
            if armed { return FluidTheme.Surface.terracottaTint }
            if running != nil {
                return (isHovering && !isDisabled) ? FluidTheme.ColorPalette.RUNNING.opacity(0.24) : FluidTheme.Surface.sageTint
            }
            return (isHovering && !isDisabled) ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action
        }()
        let foreground: Color = {
            if isDisabled { return FluidTheme.Ink.disabled }
            if armed { return FluidTheme.Ink.error }
            return FluidTheme.Ink.primary
        }()

        return Button {
            if let running {
                viewModel.handleConfirmedStop(running)
            } else {
                viewModel.startService(project: project, script: script)
            }
        } label: {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                if running != nil {
                    if armed {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: FluidTheme.Dimension.SERVICES_COMPACT_ICON_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.error)
                    } else {
                        Circle()
                            .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
                            .frame(width: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE)
                        ActiveSymbol(systemName: "stop.fill", active: isStopping)
                            .font(.system(size: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE))
                    }
                } else {
                    ActiveSymbol(systemName: "play.fill", active: isStarting)
                        .font(.system(size: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE))
                }
                Text(script)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: running != nil ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: FluidTheme.Dimension.SERVICES_SCRIPT_MAX_WIDTH, alignment: .leading)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .disabled(isDisabled)
        .onHover { isHovering = $0 }
        .help(running != nil
            ? (armed ? String(localized: "再点一次确认停止", bundle: .module) : String(localized: "点击两次停止服务", bundle: .module))
            : script)
    }
}
