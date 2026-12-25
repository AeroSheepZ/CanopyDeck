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
        settingsStore.update { settings in
            settings.serviceScanDirectories.removeAll { $0 == path }
        }
    }
}

/// 供 `ServicesPage` 与 L3 `ProjectsWindowView` 共用的状态控制器，消除启停/重启/日志/两段确认逻辑双写。
@MainActor
@Observable
final class ServicesViewModel {
    static let LOG_PREVIEW_LINES = 40

    let kernel: Kernel
    var busyKeys: Set<String> = []
    var expandedLogKey: String?
    var logLinesByInstanceKey: [String: [String]] = [:]
    var feedback: String?
    var feedbackIsFailure = false
    var armedStopKey: String?

    @ObservationIgnored private var feedbackToken = 0
    @ObservationIgnored private var armToken = 0

    init(kernel: Kernel) {
        self.kernel = kernel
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

    func pruneStaleState(for services: [ManagedService]) {
        let liveKeys = Set(services.map(Self.instanceKey(for:)))
        if let expanded = expandedLogKey, !liveKeys.contains(expanded) {
            expandedLogKey = nil
        }
        if let armed = armedStopKey, !liveKeys.contains(armed) {
            armedStopKey = nil
            armToken += 1
        }
        logLinesByInstanceKey = logLinesByInstanceKey.filter { liveKeys.contains($0.key) }
    }

    func resetTransientState() {
        expandedLogKey = nil
        armedStopKey = nil
        armToken += 1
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

    func startService(project: ProjectSummary, script: String) {
        let target = (project.customServiceID != nil) ? project.id : project.path
        let key = "start:\(project.id):\(script)"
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

    func toggleLogs(for service: ManagedService) {
        let key = Self.instanceKey(for: service)
        if expandedLogKey == key {
            expandedLogKey = nil
            return
        }
        expandedLogKey = key
        loadLogs(for: service)
    }

    func loadLogs(for service: ManagedService) {
        let key = Self.instanceKey(for: service)
        let busyKey = "logs:\(key)"
        busyKeys.insert(busyKey)
        Task {
            let result = await kernel.performCommand(
                AssistantCommandPolicy.servicesLogs,
                paths: [service.id, String(Self.LOG_PREVIEW_LINES)],
                silent: true
            )
            busyKeys.remove(busyKey)
            // 仅在原实例仍存活时回填日志或展示失败，避免迟到结果覆盖已停止提示并滞留常驻错误条。
            let stillLive = kernel.servicesSnapshot.services.contains { Self.instanceKey(for: $0) == key }
            guard stillLive else { return }
            if let tail = result.serviceLogs {
                logLinesByInstanceKey[key] = tail.lines
            } else if result.isFailure {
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

    var body: some View {
        Text(text)
            .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE, weight: .medium, design: .monospaced))
            .foregroundStyle(accent ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.caption)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: FluidTheme.Dimension.SERVICES_BADGE_MAX_WIDTH, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, FluidTheme.Dimension.SERVICES_BADGE_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Dimension.SERVICES_BADGE_VERTICAL_PADDING)
            .background(
                RoundedRectangle(cornerRadius: FluidTheme.Dimension.SERVICES_BADGE_CORNER_RADIUS, style: .continuous)
                    .fill(accent ? FluidTheme.ColorPalette.ACCENT.opacity(FluidTheme.Dimension.SERVICES_AI_BADGE_OPACITY) : FluidTheme.Surface.switchWell)
            )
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
                        .foregroundStyle(FluidTheme.ColorPalette.ACCENT)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: FluidTheme.Dimension.SERVICES_ERROR_MAX_HEIGHT)
            } else {
                Text(message)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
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
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                .fill(isFailure ? FluidTheme.ColorPalette.ACCENT.opacity(FluidTheme.Dimension.SERVICES_AI_BADGE_OPACITY) : FluidTheme.Surface.card)
        )
    }
}

struct ServiceLogPreviewBox: View {
    var viewModel: ServicesViewModel
    let service: ManagedService
    let maxHeight: CGFloat

    private func boundedDisplayText(_ lines: [String]) -> String {
        let limit = FluidTheme.Dimension.SERVICES_LOG_DISPLAY_LINE_MAX_CHARS
        return lines.map { line in
            let clean = TerminalTextSanitizer.sanitize(line, collapseNewlines: true)
            if clean.count <= limit { return clean }
            return String(clean.prefix(limit)) + "…"
        }.joined(separator: "\n")
    }

    var body: some View {
        let key = ServicesViewModel.instanceKey(for: service)
        let lines = viewModel.logLinesByInstanceKey[key] ?? []
        let loading = viewModel.busyKeys.contains("logs:\(key)")
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack {
                Text(loading ? String(localized: "读取中…", bundle: .module) : String(localized: "日志尾", bundle: .module))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.caption)
                Spacer(minLength: 0)
                Button {
                    viewModel.loadLogs(for: service)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.secondary)
                }
                .buttonStyle(PressButtonStyle())
                .disabled(loading)
            }
            if lines.isEmpty && !loading {
                Text("暂无日志输出", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(boundedDisplayText(lines))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: maxHeight)
            }
        }
        .padding(FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.switchWell)
        )
    }
}

struct ServiceProjectContextMenu: View {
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

/// 受管开发服务启动器 L2 面板：默认仅呈现「正在运行」与「最近活跃（最多 3 个项目）」，搜索展开全部项目与自定义服务。
struct ServicesPage: View {
    var kernel: Kernel
    var settingsStore = SettingsStore.shared

    private static let LAUNCH_SCRIPT_NAMES: Set<String> = ["dev", "start", "serve", "preview"]

    @State private var viewModel: ServicesViewModel
    @State private var query = ""
    @State private var emptyStateHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var bodyHeight: CGFloat = 0

    init(kernel: Kernel) {
        self.kernel = kernel
        _viewModel = State(initialValue: ServicesViewModel(kernel: kernel))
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

    private static func hasLaunchScript(_ project: ProjectSummary) -> Bool {
        project.scripts.contains { script in
            let lowered = script.lowercased()
            return LAUNCH_SCRIPT_NAMES.contains(lowered)
                || lowered.hasPrefix("dev:")
                || lowered.hasPrefix("start:")
                || lowered.hasPrefix("serve:")
                || lowered.hasPrefix("preview:")
        }
    }

    private var recentProjects: [ProjectSummary] {
        let runningKeys = Set(snapshot.services.map(\.projectGroupKey))
        let idle = snapshot.projects.filter { !runningKeys.contains($0.id) }
        let sorted = idle.sorted { lhs, rhs in
            if lhs.lastUsedAt != rhs.lastUsedAt {
                return lhs.lastUsedAt > rhs.lastUsedAt
            }
            let lhsLaunch = Self.hasLaunchScript(lhs)
            let rhsLaunch = Self.hasLaunchScript(rhs)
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
        // 移除全部扫描目录与自定义服务后，只要仍有运行中服务，必须继续展示运行列表以保留停止入口。
        ServicesViewModel.hasNoConfiguredEntries(
            scanDirectories: scanDirectories,
            customServices: settingsStore.settings.customServices,
            runningServices: snapshot.services
        )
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
            viewModel.pruneStaleState(for: services)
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
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                .foregroundStyle(FluidTheme.Ink.primary)
            Text("可扫描 package.json 目录，或在全部项目中登记自定义前台命令", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
                .multilineTextAlignment(.center)
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Button {
                    if let path = ServiceDirectoryPicker.chooseDirectory(using: kernel) {
                        ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                    }
                } label: {
                    Text("添加项目目录…", bundle: .module)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.ColorPalette.ON_ACCENT)
                        .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                        .background(
                            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                                .fill(FluidTheme.ColorPalette.ACCENT)
                        )
                }
                .buttonStyle(PressButtonStyle())
                if let openAll = kernel.onOpenProjectsWindow {
                    Button(action: openAll) {
                        Text("管理自定义服务…", bundle: .module)
                            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                            .background(
                                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                                    .fill(FluidTheme.Surface.action)
                            )
                    }
                    .buttonStyle(PressButtonStyle())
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
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                    }
                    .buttonStyle(PressButtonStyle())
                }
            }
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(FluidTheme.Surface.card)
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))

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
        Button(action: action) {
            ActiveSymbol(systemName: systemName, active: spinning)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                .foregroundStyle(disabled ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
                .frame(width: FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE, height: FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE)
                .background(FluidTheme.Surface.card)
                .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
        }
        .buttonStyle(PressButtonStyle())
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder
    private var defaultSections: some View {
        if !snapshot.services.isEmpty {
            sectionHeader(String(localized: "正在运行", bundle: .module))
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(snapshot.services) { service in
                    runningServiceRow(service)
                }
            }
        }

        if !recentProjects.isEmpty {
            sectionHeader(String(localized: "最近活跃", bundle: .module))
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                ForEach(recentProjects) { project in
                    recentProjectRow(project)
                }
            }
        } else if snapshot.services.isEmpty {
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
            let servicesByKey = Dictionary(
                snapshot.services.map { ("\($0.projectGroupKey)\n\($0.script)", $0) },
                uniquingKeysWith: { first, _ in first }
            )
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                ForEach(filteredProjects) { project in
                    searchProjectRow(project, servicesByKey: servicesByKey)
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
            .foregroundStyle(FluidTheme.Ink.caption)
    }

    private func runningServiceRow(_ service: ManagedService) -> some View {
        let isStopping = viewModel.busyKeys.contains("stop:\(service.id)")
        let isRestarting = viewModel.busyKeys.contains("restart:\(service.id)")
        let busy = viewModel.isServiceBusy(service)
        let key = ServicesViewModel.instanceKey(for: service)
        let logExpanded = viewModel.expandedLogKey == key
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Circle()
                    .fill(FluidTheme.ColorPalette.RUNNING)
                    .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                        Text(service.projectName)
                            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                        ServiceMicroBadge(text: service.script, accent: false)
                        if service.startedBy == .ai {
                            ServiceMicroBadge(text: "AI", accent: true)
                        }
                    }
                    Text(PathDisplay.compact(service.projectPath))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 0)
                portActionButton(for: service)
                Button {
                    viewModel.toggleLogs(for: service)
                } label: {
                    Image(systemName: logExpanded ? "doc.text.fill" : "doc.text")
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                        .foregroundStyle(logExpanded ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                        .frame(width: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE, height: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
                .help(String(localized: "查看日志尾", bundle: .module))
                Button {
                    viewModel.restartService(service)
                } label: {
                    ActiveSymbol(systemName: "arrow.triangle.2.circlepath", active: isRestarting)
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                        .foregroundStyle(busy ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
                        .frame(width: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE, height: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
                .disabled(busy)
                .help(String(localized: "重启服务", bundle: .module))
                Button {
                    viewModel.stopService(service)
                } label: {
                    ActiveSymbol(systemName: "stop.circle", active: isStopping)
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                        .foregroundStyle(busy ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
                        .frame(width: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE, height: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
                .disabled(busy)
                .help(String(localized: "停止服务", bundle: .module))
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
        .contextMenu {
            ServiceProjectContextMenu(viewModel: viewModel, path: service.projectPath, includeRevealInFinder: false)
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

    private func recentProjectRow(_ project: ProjectSummary) -> some View {
        let primaryScript = project.scripts.first
        let isStarting = primaryScript.map { viewModel.isStarting(projectID: project.id, script: $0) } ?? false
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                    Text(project.name)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .regular))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    ServiceMicroBadge(text: project.packageManager.rawValue, accent: false)
                }
                Text(PathDisplay.compact(project.path))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
            if let primaryScript {
                Button {
                    viewModel.startService(project: project, script: primaryScript)
                } label: {
                    HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                        ActiveSymbol(systemName: "play.fill", active: isStarting)
                            .font(.system(size: FluidTheme.Dimension.SERVICES_COMPACT_ICON_FONT_SIZE, weight: .semibold))
                        Text(primaryScript)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: FluidTheme.Dimension.SERVICES_SCRIPT_MAX_WIDTH, alignment: .leading)
                    }
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING + FluidTheme.Chrome.FACE_CARD_LINE_SPACING)
                    .background(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                            .fill(FluidTheme.Surface.action)
                    )
                }
                .buttonStyle(PressButtonStyle())
                .disabled(isStarting)
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .contentShape(Rectangle())
        .contextMenu {
            ServiceProjectContextMenu(viewModel: viewModel, path: project.path, includeRevealInFinder: false)
        }
    }

    private func searchProjectRow(_ project: ProjectSummary, servicesByKey: [String: ManagedService]) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                    Text(project.name)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    ServiceMicroBadge(text: project.packageManager.rawValue, accent: false)
                    Spacer(minLength: 0)
                }
                Text(PathDisplay.compact(project.path))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                    ForEach(project.scripts, id: \.self) { script in
                        let running = servicesByKey["\(project.id)\n\(script)"]
                        let isStarting = viewModel.isStarting(projectID: project.id, script: script)
                        let isBusy = running.map { viewModel.isServiceBusy($0) } ?? false
                        let isStopping = running.map { viewModel.busyKeys.contains("stop:\($0.id)") } ?? false
                        let armed = running.map { viewModel.armedStopKey == ServicesViewModel.instanceKey(for: $0) } ?? false
                        Button {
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
                                            .foregroundStyle(FluidTheme.ColorPalette.ACCENT)
                                    } else {
                                        Circle()
                                            .fill(FluidTheme.ColorPalette.RUNNING)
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
                            .foregroundStyle(armed ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.primary)
                            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                            .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                            .background(
                                RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                                    .fill(running != nil ? FluidTheme.Surface.selected : FluidTheme.Surface.action)
                            )
                        }
                        .buttonStyle(PressButtonStyle())
                        .disabled(isStarting || isBusy)
                        .help(running != nil
                            ? (armed ? String(localized: "再点一次确认停止", bundle: .module) : String(localized: "点击两次停止服务", bundle: .module))
                            : script)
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
        .contextMenu {
            ServiceProjectContextMenu(viewModel: viewModel, path: project.path, includeRevealInFinder: false)
        }
    }
}
