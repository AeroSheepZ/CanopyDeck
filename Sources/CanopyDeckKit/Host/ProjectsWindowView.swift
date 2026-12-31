import AppKit
import CanopyToolWire
import SwiftUI

/// L3 全量项目工作台（类 IDEA Services 双栏主从）：左栏稳定导航，右栏分组流式命令区 + 固定底部日志台。
@MainActor
public struct ProjectsWindowView: View {
    var kernel: Kernel
    var settingsStore = SettingsStore.shared
    var embedded: Bool = false

    private enum RunFilter: Hashable, CaseIterable {
        case all
        case running
        case exited
        case stopped

        var title: String {
            switch self {
            case .all: return String(localized: "全部", bundle: .module)
            case .running: return String(localized: "运行中", bundle: .module)
            case .exited: return String(localized: "异常", bundle: .module)
            case .stopped: return String(localized: "已停止", bundle: .module)
            }
        }
    }

    enum SelectionTarget: Hashable {
        case project(String)
        case orphan(String)
        case exit(String)
        case invalidCustom(Int)
    }

    private struct CustomServiceSheetRequest: Identifiable {
        let id = UUID()
        let spec: CustomServiceSpec?
    }

    @State private var viewModel: ServicesViewModel
    @State private var query = ""
    @State private var runFilter: RunFilter = .all
    @State private var pmFilter: PackageManagerKind?
    @State private var showDirectoryBar = false
    @State private var editingCustomService: CustomServiceSheetRequest?
    @FocusState private var searchFocused: Bool
    @State private var selection: SelectionTarget?
    @State private var pendingCustomProjectID: String?
    @State private var activeLogServiceID: String?
    @State private var activeLogInstanceKey: String?
    @State private var hoveredRunningBarID: String?

    public init(
        kernel: Kernel = .shared,
        settingsStore: SettingsStore = .shared,
        embedded: Bool = false
    ) {
        self.kernel = kernel
        self.settingsStore = settingsStore
        self.embedded = embedded
        _viewModel = State(initialValue: ServicesViewModel(kernel: kernel, settingsStore: settingsStore))
    }

    private var scanDirectories: [String] {
        settingsStore.settings.serviceScanDirectories
    }

    private var customServices: [CustomServiceSpec] {
        settingsStore.settings.customServices
    }

    private var pinnedSet: Set<String> {
        Set(settingsStore.settings.pinnedProjectIDs)
    }

    private var snapshot: ServicesSnapshot {
        kernel.servicesSnapshot
    }

    private struct ViewData {
        let servicesByKey: [String: [ManagedService]]
        let exitsByKey: [String: [ExitedServiceRecord]]
        let filteredProjects: [ProjectSummary]
        let orphanServices: [ManagedService]
        let filteredExits: [ExitedServiceRecord]
        let invalidCustomEntries: [(index: Int, spec: CustomServiceSpec)]
        let runningProjects: [ProjectSummary]
        let pinnedIdleProjects: [ProjectSummary]
        let otherIdleProjects: [ProjectSummary]
        let validTargets: [SelectionTarget]
    }

    private func computeViewData() -> ViewData {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let loweredNeedle = needle.lowercased()
        let servicesByKey = Dictionary(grouping: snapshot.services, by: \.projectGroupKey)
        let exitsByKey = Dictionary(grouping: snapshot.recentExits, by: \.projectGroupKey)
        let failureExitsByKey = Dictionary(
            grouping: snapshot.recentExits.filter { $0.exitReason.isFailure },
            by: \.projectGroupKey
        )
        let projectIDs = Set(snapshot.projects.map(\.id))

        let filteredProjects = snapshot.projects.filter { project in
            if !needle.isEmpty && !project.matches(query: needle) {
                return false
            }
            let isRunning = servicesByKey[project.id] != nil
            let hasFailure = failureExitsByKey[project.id] != nil
            switch runFilter {
            case .all:
                break
            case .running:
                if !isRunning { return false }
            case .exited:
                if !hasFailure { return false }
            case .stopped:
                if isRunning || hasFailure { return false }
            }
            if let pmFilter, project.packageManager != pmFilter {
                return false
            }
            return true
        }

        let orphanServices: [ManagedService]
        if runFilter == .stopped || runFilter == .exited {
            orphanServices = []
        } else {
            orphanServices = snapshot.services.filter { service in
                guard !projectIDs.contains(service.projectGroupKey) else { return false }
                if let pmFilter, service.packageManager != pmFilter { return false }
                if !loweredNeedle.isEmpty {
                    let matches = service.projectName.lowercased().contains(loweredNeedle)
                        || service.projectPath.lowercased().contains(loweredNeedle)
                        || service.packageManager.rawValue.lowercased().contains(loweredNeedle)
                        || service.script.lowercased().contains(loweredNeedle)
                    if !matches { return false }
                }
                return true
            }
        }

        let filteredExits: [ExitedServiceRecord]
        if runFilter == .running || runFilter == .stopped {
            filteredExits = []
        } else {
            filteredExits = snapshot.recentExits.filter { exit in
                if runFilter == .exited && !exit.exitReason.isFailure { return false }
                if let pmFilter, exit.packageManager != pmFilter { return false }
                if !loweredNeedle.isEmpty {
                    let matches = exit.projectName.lowercased().contains(loweredNeedle)
                        || exit.projectPath.lowercased().contains(loweredNeedle)
                        || exit.packageManager.rawValue.lowercased().contains(loweredNeedle)
                        || exit.script.lowercased().contains(loweredNeedle)
                    if !matches { return false }
                }
                return true
            }
        }

        let invalidCustomEntries = CustomServiceSpec.partitionList(customServices).invalid
        let runningProjects = filteredProjects.filter { servicesByKey[$0.id] != nil }
        let pinnedOrder = settingsStore.settings.pinnedProjectIDs
        let idleByID = Dictionary(
            filteredProjects.filter { servicesByKey[$0.id] == nil }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let pinnedIdleProjects = pinnedOrder.compactMap { idleByID[$0] }
        let otherIdleProjects = filteredProjects.filter {
            servicesByKey[$0.id] == nil && !pinnedSet.contains($0.id)
        }

        let failureExits = filteredExits.filter { $0.exitReason.isFailure }
        let completedExits = filteredExits.filter { !$0.exitReason.isFailure }

        var validTargets: [SelectionTarget] = []
        validTargets.append(contentsOf: failureExits.map { .exit($0.serviceID) })
        validTargets.append(contentsOf: orphanServices.map { .orphan($0.id) })
        validTargets.append(contentsOf: runningProjects.map { .project($0.id) })
        validTargets.append(contentsOf: completedExits.map { .exit($0.serviceID) })
        validTargets.append(contentsOf: pinnedIdleProjects.map { .project($0.id) })
        validTargets.append(contentsOf: otherIdleProjects.map { .project($0.id) })
        validTargets.append(contentsOf: invalidCustomEntries.map { .invalidCustom($0.index) })

        return ViewData(
            servicesByKey: servicesByKey,
            exitsByKey: exitsByKey,
            filteredProjects: filteredProjects,
            orphanServices: orphanServices,
            filteredExits: filteredExits,
            invalidCustomEntries: invalidCustomEntries,
            runningProjects: runningProjects,
            pinnedIdleProjects: pinnedIdleProjects,
            otherIdleProjects: otherIdleProjects,
            validTargets: validTargets
        )
    }

    public var body: some View {
        let data = computeViewData()
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                    .padding(.top, embedded ? FluidTheme.Panel.PAGE_PADDING_TOP : FluidTheme.Panel.CARD_PADDING)
                    .padding(.bottom, FluidTheme.Panel.CARD_PADDING)
                if showDirectoryBar {
                    divider
                    directoryBar
                        .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                        .padding(.vertical, FluidTheme.Panel.CARD_ROW_SPACING)
                }
                if !viewModel.isServiceAvailable && (!snapshot.services.isEmpty || !snapshot.projects.isEmpty) {
                    divider
                    unavailableBanner
                        .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                        .padding(.vertical, FluidTheme.Panel.SECTION_SPACING)
                }
                if let feedback = viewModel.feedback, !feedback.isEmpty {
                    divider
                    ServiceFeedbackBanner(
                        message: feedback,
                        isFailure: viewModel.feedbackIsFailure,
                        onDismiss: { viewModel.clearFeedback() }
                    )
                    .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                    .padding(.vertical, FluidTheme.Panel.SECTION_SPACING)
                }
                divider
            }
            .background(Color.clear)
            .zIndex(1)

            workbenchBody(data: data)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            VStack(spacing: 0) {
                divider
                footerBar(filteredCount: data.filteredProjects.count)
                    .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                    .padding(.vertical, FluidTheme.Panel.SECTION_SPACING)
            }
            .background(Color.clear)
            .zIndex(1)
        }
        .background {
            if !embedded {
                ZStack {
                    FluidTheme.Canvas.page
                    PaperGrainOverlay()
                }
            }
        }
        .frame(
            minWidth: embedded ? 0 : FluidTheme.Dimension.PROJECTS_WINDOW_MIN_WIDTH,
            minHeight: embedded ? 0 : FluidTheme.Dimension.PROJECTS_WINDOW_MIN_HEIGHT
        )
        .onAppear {
            reconcileSelection(with: data)
        }
        .onChange(of: snapshot.services) { _, services in
            viewModel.pruneStaleState(for: services, exits: snapshot.recentExits, projects: snapshot.projects)
            reconcileSelection(with: computeViewData())
        }
        .onChange(of: snapshot.recentExits) { _, exits in
            viewModel.pruneStaleState(for: snapshot.services, exits: exits, projects: snapshot.projects)
            reconcileSelection(with: computeViewData())
        }
        .onChange(of: snapshot.projects) { _, _ in
            reconcileSelection(with: computeViewData())
        }
        .onChange(of: settingsStore.settings.customServices) { _, _ in
            reconcileSelection(with: computeViewData())
        }
        .onChange(of: query) { _, _ in
            reconcileSelection(with: computeViewData())
        }
        .onChange(of: runFilter) { _, _ in
            reconcileSelection(with: computeViewData())
        }
        .onChange(of: pmFilter) { _, _ in
            reconcileSelection(with: computeViewData())
        }
        .onDisappear {
            viewModel.resetTransientState()
        }
        .sheet(item: $editingCustomService) { request in
            CustomServiceEditorSheet(
                editingSpec: request.spec,
                runningServices: snapshot.services,
                settingsStore: settingsStore,
                onDismiss: { editingCustomService = nil },
                onSaved: { spec in
                    editingCustomService = nil
                    pendingCustomProjectID = spec.projectID
                    selection = .project(spec.projectID)
                    viewModel.showFeedback(
                        String(localized: "已保存自定义服务 \(spec.name)", bundle: .module),
                        isFailure: false
                    )
                }
            )
        }
    }

    /// 保留刚保存但尚未经子进程异步同步进 `snapshot.projects` 的自定义服务选中态，避免 `.onChange(of: customServices)` 将其覆写。
    static func resolveSelection(
        current: SelectionTarget?,
        validTargets: [SelectionTarget],
        pendingCustomProjectID: String?,
        knownProjectIDs: Set<String>,
        customProjectIDs: Set<String>
    ) -> (selection: SelectionTarget?, nextPendingID: String?) {
        let activePending: String?
        if let pending = pendingCustomProjectID,
           !knownProjectIDs.contains(pending),
           customProjectIDs.contains(pending) {
            activePending = pending
        } else {
            activePending = nil
        }

        if let current, validTargets.contains(current) {
            return (current, nil)
        }
        if let current, let pending = activePending, current == .project(pending) {
            return (current, pending)
        }
        return (validTargets.first, nil)
    }

    private func reconcileSelection(with data: ViewData) {
        let resolved = Self.resolveSelection(
            current: selection,
            validTargets: data.validTargets,
            pendingCustomProjectID: pendingCustomProjectID,
            knownProjectIDs: Set(snapshot.projects.map(\.id)),
            customProjectIDs: Set(customServices.map(\.projectID))
        )
        pendingCustomProjectID = resolved.nextPendingID
        if resolved.selection != selection {
            selection = resolved.selection
        }
        if let next = resolved.selection, data.validTargets.contains(next) {
            ensureActiveLogService(for: next, data: data)
        } else {
            activeLogServiceID = nil
            activeLogInstanceKey = nil
            viewModel.stopFollowing()
        }
    }

    private func ensureActiveLogService(for target: SelectionTarget, data: ViewData) {
        // 默认不自动展开或轮询日志，仅在用户已手动打开且实例仍在运行/重启时延续跟随。
        guard let openedServiceID = activeLogServiceID else { return }
        let candidateService: ManagedService?
        switch target {
        case .project(let id):
            candidateService = (data.servicesByKey[id] ?? []).first { $0.id == openedServiceID }
        case .orphan(let serviceID):
            candidateService = (serviceID == openedServiceID)
                ? snapshot.services.first { $0.id == serviceID }
                : nil
        case .exit, .invalidCustom:
            candidateService = nil
        }

        guard let targetService = candidateService else {
            activeLogServiceID = nil
            activeLogInstanceKey = nil
            viewModel.stopFollowing()
            return
        }
        let nextKey = ServicesViewModel.instanceKey(for: targetService)
        if activeLogInstanceKey == nextKey {
            return
        }
        activeLogInstanceKey = nextKey
        viewModel.loadLogs(for: targetService, incremental: false)
        viewModel.startFollowing(targetService)
    }

    private func select(_ target: SelectionTarget, data: ViewData) {
        if let pending = pendingCustomProjectID, target != .project(pending) {
            pendingCustomProjectID = nil
        }
        if selection != target {
            activeLogServiceID = nil
            activeLogInstanceKey = nil
            viewModel.stopFollowing()
        }
        selection = target
        ensureActiveLogService(for: target, data: data)
    }

    private var divider: some View {
        Rectangle()
            .fill(FluidTheme.Surface.hairline)
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(FluidTheme.Surface.hairline)
            .frame(width: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }

    private var unavailableBanner: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                .foregroundStyle(FluidTheme.ColorPalette.ACCENT_STRONG)
            Text("开发服务工具未启用或未运行，请在设置「工具」页检查状态。", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
            Spacer(minLength: 0)
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                    TextField(
                        "",
                        text: $query,
                        prompt: Text("搜索目录名、包名、路径或脚本", bundle: .module)
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .focused($searchFocused)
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
                .frame(maxWidth: .infinity)
                .frame(height: FluidTheme.Dimension.TOOLBAR_CONTROL_HEIGHT)
                .organicInputField(focused: searchFocused, cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS)

                WorkbenchToolbarButton(
                    systemName: "plus",
                    title: String(localized: "自定义", bundle: .module),
                    isActive: false,
                    isEnabled: viewModel.isServiceAvailable,
                    help: String(localized: "添加自定义服务", bundle: .module)
                ) {
                    editingCustomService = CustomServiceSheetRequest(spec: nil)
                }

                WorkbenchToolbarButton(
                    systemName: "folder",
                    title: String(localized: "目录", bundle: .module),
                    isActive: showDirectoryBar,
                    isEnabled: true,
                    help: showDirectoryBar
                        ? String(localized: "收起扫描目录", bundle: .module)
                        : String(localized: "展开扫描目录", bundle: .module)
                ) {
                    showDirectoryBar.toggle()
                }

                HoverIconButton(
                    systemName: "arrow.clockwise",
                    help: String(localized: "刷新服务", bundle: .module),
                    spinning: viewModel.busyKeys.contains("refresh"),
                    disabled: viewModel.busyKeys.contains("refresh") || !viewModel.isServiceAvailable,
                    frameSize: FluidTheme.Dimension.TOOLBAR_CONTROL_HEIGHT,
                    filledBackground: true
                ) {
                    viewModel.refreshServices()
                }
            }

            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING) {
                    ForEach(RunFilter.allCases, id: \.self) { option in
                        WorkbenchFilterChip(
                            title: option.title,
                            selected: runFilter == option
                        ) {
                            runFilter = option
                        }
                    }
                }
                .padding(2)
                .frame(height: FluidTheme.Dimension.TOOLBAR_CONTROL_HEIGHT)
                .background(FluidTheme.Surface.card)
                .clipShape(Capsule())
                .fixedSize(horizontal: true, vertical: false)

                RunnerFilterMenu(selection: $pmFilter)

                Spacer(minLength: 0)
            }
        }
    }

    private func actionButton(_ title: String, prominent: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        WorkbenchActionButton(title, prominent: prominent, disabled: disabled, action: action)
    }

    private var directoryBar: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            HStack {
                Text("扫描目录", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                Spacer(minLength: 0)
                actionButton(
                    String(localized: "添加目录…", bundle: .module),
                    prominent: true,
                    disabled: !viewModel.isServiceAvailable
                ) {
                    ServiceDirectoryPicker.chooseDirectoryAsync { path in
                        if let path {
                            ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                        }
                    }
                }
            }
            if scanDirectories.isEmpty {
                Text("尚未添加目录", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
            } else {
                ForEach(scanDirectories, id: \.self) { directory in
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        Text(PathDisplay.compact(directory))
                            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                            .foregroundStyle(FluidTheme.Ink.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(directory)
                        Spacer(minLength: 0)
                        actionButton(String(localized: "移除", bundle: .module)) {
                            ServiceDirectoryPicker.removeDirectory(directory, from: settingsStore)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func workbenchBody(data: ViewData) -> some View {
        if !viewModel.isServiceAvailable && snapshot.services.isEmpty && snapshot.projects.isEmpty && data.invalidCustomEntries.isEmpty {
            Text("开发服务工具未启用或未运行，请在设置「工具」页检查状态。", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if ServicesViewModel.hasNoConfiguredEntries(
            scanDirectories: scanDirectories,
            customServices: customServices,
            runningServices: snapshot.services
        ) && snapshot.recentExits.isEmpty {
            VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: FluidTheme.Chrome.FINDER_TARGET_ICON_SIZE, weight: .regular))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                Text("尚未添加项目目录或自定义服务", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    actionButton(
                        String(localized: "添加项目目录…", bundle: .module),
                        prominent: true,
                        disabled: !viewModel.isServiceAvailable
                    ) {
                        ServiceDirectoryPicker.chooseDirectoryAsync { path in
                            if let path {
                                ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                            }
                        }
                    }
                    actionButton(
                        String(localized: "添加自定义服务…", bundle: .module),
                        disabled: !viewModel.isServiceAvailable
                    ) {
                        editingCustomService = CustomServiceSheetRequest(spec: nil)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if data.validTargets.isEmpty {
            Text("没有匹配的项目", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            HStack(spacing: 0) {
                // 内嵌主窗口时左边栏已使用亚麻底色，项目列表栏改用暖米画布，与外层导航轨明确分层。
                sidebar(data: data)
                    .frame(width: embedded ? FluidTheme.Dimension.PROJECTS_LIST_WIDTH : FluidTheme.Dimension.PROJECTS_SIDEBAR_WIDTH)
                    .background {
                        if !embedded {
                            Color.clear.workbenchBackdrop(.sidebar)
                        }
                    }
                verticalDivider
                detailPane(data: data)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.clear)
            }
        }
    }

    private func sidebar(data: ViewData) -> some View {
        let failures = data.filteredExits.filter { $0.exitReason.isFailure }
        let completions = data.filteredExits.filter { !$0.exitReason.isFailure }
        return ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                if !failures.isEmpty {
                    sidebarHeader(String(localized: "异常退出 (\(failures.count))", bundle: .module))
                    ForEach(failures) { exit in
                        sidebarRow(
                            selected: selection == .exit(exit.serviceID),
                            dotColor: FluidTheme.ColorPalette.ACCENT_STRONG,
                            title: exit.projectName,
                            subtitle: exit.script,
                            trailingBadge: ServicePresentationHelper.exitReasonBadge(exit),
                            accentBadge: true
                        ) {
                            select(.exit(exit.serviceID), data: data)
                        }
                    }
                }

                if !data.orphanServices.isEmpty || !data.runningProjects.isEmpty {
                    let count = data.orphanServices.count + data.runningProjects.count
                    sidebarHeader(String(localized: "正在运行 (\(count))", bundle: .module))
                    ForEach(data.orphanServices) { service in
                        let isOneShot = ProjectScriptClassifier.isOneShotTask(service.script, packageManager: service.packageManager)
                        let badge = service.ports.first.map { ":\($0.port)" }
                            ?? (isOneShot
                                ? String(localized: "执行中", bundle: .module)
                                : (service.isStarting
                                    ? String(localized: "启动中", bundle: .module)
                                    : String(localized: "运行中", bundle: .module)))
                        sidebarRow(
                            selected: selection == .orphan(service.id),
                            dotColor: FluidTheme.ColorPalette.RUNNING_STRONG,
                            title: service.projectName,
                            subtitle: service.script,
                            trailingBadge: badge,
                            accentBadge: false
                        ) {
                            select(.orphan(service.id), data: data)
                        }
                    }
                    ForEach(data.runningProjects) { project in
                        let running = data.servicesByKey[project.id] ?? []
                        let first = running.first
                        let badge = first?.ports.first.map { ":\($0.port)" }
                            ?? (running.count > 1
                                ? "x\(running.count)"
                                : (first.map { ProjectScriptClassifier.isOneShotTask($0.script, packageManager: $0.packageManager) } == true
                                    ? String(localized: "执行中", bundle: .module)
                                    : project.packageManager.rawValue))
                        let subtitle = running.map(\.script).joined(separator: ", ")
                        sidebarRow(
                            selected: selection == .project(project.id),
                            dotColor: FluidTheme.ColorPalette.RUNNING_STRONG,
                            title: project.name,
                            subtitle: subtitle,
                            trailingBadge: badge,
                            accentBadge: false
                        ) {
                            select(.project(project.id), data: data)
                        }
                    }
                }

                if !completions.isEmpty {
                    sidebarHeader(String(localized: "已完成 (\(completions.count))", bundle: .module))
                    ForEach(completions) { exit in
                        sidebarRow(
                            selected: selection == .exit(exit.serviceID),
                            dotColor: FluidTheme.ColorPalette.RUNNING_STRONG,
                            title: exit.projectName,
                            subtitle: exit.script,
                            trailingBadge: ServicePresentationHelper.exitReasonBadge(exit),
                            accentBadge: false,
                            positiveBadge: true
                        ) {
                            select(.exit(exit.serviceID), data: data)
                        }
                    }
                }

                if !data.pinnedIdleProjects.isEmpty {
                    sidebarHeader(String(localized: "置顶 (\(data.pinnedIdleProjects.count))", bundle: .module))
                    ForEach(data.pinnedIdleProjects) { project in
                        sidebarRow(
                            selected: selection == .project(project.id),
                            dotColor: nil,
                            isPinned: true,
                            title: project.name,
                            subtitle: nil,
                            trailingBadge: project.packageManager.rawValue,
                            accentBadge: false
                        ) {
                            select(.project(project.id), data: data)
                        }
                    }
                }

                if !data.otherIdleProjects.isEmpty {
                    sidebarHeader(String(localized: "全部项目 (\(data.otherIdleProjects.count))", bundle: .module))
                    ForEach(data.otherIdleProjects) { project in
                        sidebarRow(
                            selected: selection == .project(project.id),
                            dotColor: nil,
                            title: project.name,
                            subtitle: nil,
                            trailingBadge: project.packageManager.rawValue,
                            accentBadge: false
                        ) {
                            select(.project(project.id), data: data)
                        }
                    }
                }

                if !data.invalidCustomEntries.isEmpty {
                    sidebarHeader(String(localized: "无效配置 (\(data.invalidCustomEntries.count))", bundle: .module))
                    ForEach(data.invalidCustomEntries, id: \.index) { entry in
                        sidebarRow(
                            selected: selection == .invalidCustom(entry.index),
                            dotColor: FluidTheme.ColorPalette.ACCENT_STRONG,
                            title: entry.spec.name.isEmpty ? entry.spec.id : entry.spec.name,
                            subtitle: PathDisplay.compact(entry.spec.workingDirectory),
                            trailingBadge: nil,
                            accentBadge: true
                        ) {
                            select(.invalidCustom(entry.index), data: data)
                        }
                    }
                }
            }
            .padding(FluidTheme.Panel.SECTION_SPACING)
        }
    }

    private func sidebarHeader(_ title: String) -> some View {
        Text(title)
            .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.GROUP_TITLE_FONT_SIZE, weight: .semibold))
            .foregroundStyle(FluidTheme.Ink.caption)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.top, FluidTheme.Panel.SECTION_SPACING)
    }

    private func sidebarRow(
        selected: Bool,
        dotColor: Color?,
        isPinned: Bool = false,
        title: String,
        subtitle: String?,
        trailingBadge: String?,
        accentBadge: Bool,
        positiveBadge: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        ProjectsSidebarRow(
            selected: selected,
            dotColor: dotColor,
            isPinned: isPinned,
            title: title,
            subtitle: subtitle,
            trailingBadge: trailingBadge,
            accentBadge: accentBadge,
            positiveBadge: positiveBadge,
            action: action
        )
    }

    @ViewBuilder
    private func detailPane(data: ViewData) -> some View {
        switch selection {
        case .project(let id):
            if let project = snapshot.projects.first(where: { $0.id == id }) {
                projectDetail(
                    project,
                    runningServices: data.servicesByKey[id] ?? [],
                    exitedServices: data.exitsByKey[id] ?? []
                )
            } else {
                emptySelectionHint
            }
        case .exit(let serviceID):
            if let exit = snapshot.recentExits.first(where: { $0.serviceID == serviceID }) {
                exitDetail(exit)
            } else {
                emptySelectionHint
            }
        case .orphan(let serviceID):
            if let service = snapshot.services.first(where: { $0.id == serviceID }) {
                orphanDetail(service)
            } else {
                emptySelectionHint
            }
        case .invalidCustom(let index):
            if let entry = data.invalidCustomEntries.first(where: { $0.index == index }) {
                invalidCustomDetail(entry)
            } else {
                emptySelectionHint
            }
        case nil:
            emptySelectionHint
        }
    }

    private var emptySelectionHint: some View {
        Text("在左侧选择一个项目查看命令与日志", bundle: .module)
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.caption)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func projectDetail(
        _ project: ProjectSummary,
        runningServices: [ManagedService],
        exitedServices: [ExitedServiceRecord]
    ) -> some View {
        let isPinned = pinnedSet.contains(project.id)
        let runningScripts = Set(runningServices.map(\.script))
        let idleGroups = ProjectScriptClassifier.grouped(for: project).compactMap { group -> (category: ProjectScriptCategory, scripts: [String])? in
            let idle = group.scripts.filter { !runningScripts.contains($0) }
            return idle.isEmpty ? nil : (group.category, idle)
        }
        let defaultScript = ProjectScriptClassifier.defaultScript(
            for: project,
            preferredByProject: settingsStore.settings.lastScriptByProject
        )
        let activeLogService = activeLogServiceID.flatMap { id in
            runningServices.first { $0.id == id }
        }
        let failureExits = (runFilter == .all || runFilter == .exited) ? exitedServices.filter { $0.exitReason.isFailure } : []
        let completedExits = runFilter == .all ? exitedServices.filter { !$0.exitReason.isFailure } : []

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    Text(project.name)
                        .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.PAGE_TITLE_FONT_SIZE - 5, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    if let pkg = project.packageName, pkg != project.name {
                        ServiceMicroBadge(text: pkg, accent: false)
                    }
                    ServiceMicroBadge(text: project.packageManager.rawValue, accent: false)
                    if runningServices.contains(where: { $0.startedBy == .ai }) {
                        ServiceMicroBadge(text: "AI", accent: true)
                            .help(String(localized: "由本机助手启动", bundle: .module))
                    }
                    Spacer(minLength: 0)
                    projectActionIcons(project, isPinned: isPinned, runningServices: runningServices)
                }
                Text(PathDisplay.compact(project.path))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(project.path)
            }
            .padding(FluidTheme.Panel.CARD_PADDING)
            .zIndex(2)

            divider

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
                    if !failureExits.isEmpty {
                        detailSectionHeader(String(localized: "异常退出 (\(failureExits.count))", bundle: .module))
                        ForEach(failureExits) { exit in
                            exitInlineBar(exit)
                        }
                    }

                    if !runningServices.isEmpty {
                        detailSectionHeader(String(localized: "正在运行 (\(runningServices.count))", bundle: .module))
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                            ForEach(runningServices) { service in
                                runningScriptBar(service, isSelectedLog: activeLogService?.id == service.id)
                            }
                        }
                        .zIndex(hoveredRunningBarID != nil ? 10 : 0)
                    }

                    if !completedExits.isEmpty {
                        detailSectionHeader(String(localized: "已完成 (\(completedExits.count))", bundle: .module))
                        ForEach(completedExits) { exit in
                            exitInlineBar(exit)
                        }
                    }

                    ForEach(idleGroups, id: \.category) { group in
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING + 2) {
                            detailSectionHeader(group.category.sectionTitle(count: group.scripts.count))
                            FlowChipLayout(
                                horizontalSpacing: FluidTheme.Panel.SECTION_SPACING,
                                verticalSpacing: FluidTheme.Panel.SECTION_SPACING
                            ) {
                                ForEach(group.scripts, id: \.self) { script in
                                    scriptLaunchChip(project: project, script: script, isDefault: script == defaultScript)
                                }
                            }
                        }
                        .padding(FluidTheme.Panel.CARD_PADDING + 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .organicPaperCard(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS)
                    }
                }
                .padding(FluidTheme.Panel.CARD_PADDING)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let activeLogService {
                divider
                ServiceLogPreviewBox(
                    viewModel: viewModel,
                    service: activeLogService,
                    maxHeight: FluidTheme.Dimension.PROJECTS_LOG_PREVIEW_MAX_HEIGHT,
                    showsFilter: true
                )
                .padding(FluidTheme.Panel.CARD_PADDING)
            }
        }
    }

    private func projectActionIcons(
        _ project: ProjectSummary,
        isPinned: Bool,
        runningServices: [ManagedService]
    ) -> some View {
        HStack(spacing: FluidTheme.Panel.SECTION_SPACING) {
            detailIconButton(
                systemName: isPinned ? "pin.fill" : "pin",
                help: isPinned ? String(localized: "取消置顶", bundle: .module) : String(localized: "置顶项目", bundle: .module)
            ) {
                viewModel.togglePin(for: project.id)
            }
            if kernel.commands.contains(where: { $0.id == AssistantCommandPolicy.openInTerminal }) {
                detailIconButton(
                    systemName: "terminal",
                    help: String(localized: "在终端打开", bundle: .module)
                ) {
                    viewModel.runProjectCommand(AssistantCommandPolicy.openInTerminal, path: project.path)
                }
            }
            if kernel.commands.contains(where: { $0.id == AssistantCommandPolicy.openInEditor }) {
                detailIconButton(
                    systemName: "chevron.left.forwardslash.chevron.right",
                    help: String(localized: "在编辑器打开", bundle: .module)
                ) {
                    viewModel.runProjectCommand(AssistantCommandPolicy.openInEditor, path: project.path)
                }
            }
            detailIconButton(
                systemName: "folder",
                help: String(localized: "在访达中显示", bundle: .module)
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)])
            }
            detailIconButton(
                systemName: "doc.on.doc",
                help: String(localized: "拷贝路径", bundle: .module)
            ) {
                viewModel.copyPath(project.path)
            }
            if let customID = project.customServiceID,
               let spec = customServices.first(where: { $0.id == customID }) {
                let isActiveOrStarting = !runningServices.isEmpty
                    || project.scripts.contains { viewModel.isStarting(projectID: project.id, script: $0) }
                detailIconButton(
                    systemName: "pencil",
                    help: isActiveOrStarting
                        ? String(localized: "请先停止该服务再编辑", bundle: .module)
                        : String(localized: "编辑自定义服务", bundle: .module),
                    disabled: isActiveOrStarting
                ) {
                    editingCustomService = CustomServiceSheetRequest(spec: spec)
                }
                detailIconButton(
                    systemName: "trash",
                    help: isActiveOrStarting
                        ? String(localized: "请先停止该服务再删除", bundle: .module)
                        : String(localized: "删除自定义服务", bundle: .module),
                    disabled: isActiveOrStarting
                ) {
                    if case .blockedRunning(let message) = CustomServiceEditorLogic.delete(
                        spec,
                        runningServices: snapshot.services,
                        isStarting: isActiveOrStarting,
                        settingsStore: settingsStore
                    ) {
                        viewModel.showFeedback(message, isFailure: true)
                    }
                }
            }
        }
    }

    private func detailIconButton(
        systemName: String,
        help: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        HoverIconButton(
            systemName: systemName,
            help: help,
            disabled: disabled,
            tooltipPlacement: .below,
            tooltipAlignment: .trailing,
            action: action
        )
    }

    private func detailSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.GROUP_TITLE_FONT_SIZE, weight: .semibold))
            .foregroundStyle(FluidTheme.Ink.secondary)
    }

    private func scriptLaunchChip(project: ProjectSummary, script: String, isDefault: Bool) -> some View {
        ScriptLaunchChipView(
            project: project,
            script: script,
            isDefault: isDefault,
            viewModel: viewModel
        )
    }

    private func exitInlineBar(_ exit: ExitedServiceRecord) -> some View {
        let isFailure = exit.exitReason.isFailure
        let restarting = viewModel.busyKeys.contains("restart-exit:\(exit.serviceID)")
        let dismissing = viewModel.busyKeys.contains("dismiss-exit:\(exit.serviceID)")
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Circle()
                .fill(isFailure ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.ColorPalette.RUNNING_STRONG)
                .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
            ServiceMicroBadge(text: exit.script, accent: false)
            ServiceMicroBadge(
                text: ServicePresentationHelper.exitReasonBadge(exit),
                accent: isFailure,
                positive: !isFailure
            )
            Spacer(minLength: 0)
            actionButton(
                isFailure ? String(localized: "重启", bundle: .module) : String(localized: "重新运行", bundle: .module),
                prominent: true,
                disabled: restarting || dismissing
            ) {
                viewModel.restartExited(exit)
            }
            actionButton(String(localized: "忽略", bundle: .module), disabled: restarting || dismissing) {
                viewModel.dismissExit(exit)
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING + 2)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(isFailure ? FluidTheme.Surface.terracottaTint : FluidTheme.Surface.sageTint)
        )
    }

    private func exitDetail(_ exit: ExitedServiceRecord) -> some View {
        let isFailure = exit.exitReason.isFailure
        let restarting = viewModel.busyKeys.contains("restart-exit:\(exit.serviceID)")
        let dismissing = viewModel.busyKeys.contains("dismiss-exit:\(exit.serviceID)")
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    Circle()
                        .fill(isFailure ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.ColorPalette.RUNNING_STRONG)
                        .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                    Text(exit.projectName)
                        .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.PAGE_TITLE_FONT_SIZE - 5, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    ServiceMicroBadge(text: exit.script, accent: false)
                    ServiceMicroBadge(
                        text: ServicePresentationHelper.exitReasonBadge(exit),
                        accent: isFailure,
                        positive: !isFailure
                    )
                    Spacer(minLength: 0)
                    actionButton(
                        isFailure ? String(localized: "重启", bundle: .module) : String(localized: "重新运行", bundle: .module),
                        prominent: true,
                        disabled: restarting || dismissing
                    ) {
                        viewModel.restartExited(exit)
                    }
                    actionButton(String(localized: "忽略", bundle: .module), disabled: restarting || dismissing) {
                        viewModel.dismissExit(exit)
                    }
                }
                Text(PathDisplay.compact(exit.projectPath))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(exit.projectPath)
            }
            .padding(FluidTheme.Panel.CARD_PADDING)
            divider
            ServiceExitLogBox(
                viewModel: viewModel,
                exit: exit,
                maxHeight: .infinity
            )
            .padding(FluidTheme.Panel.CARD_PADDING)
        }
    }

    private func orphanDetail(_ service: ManagedService) -> some View {
        let logExpanded = (activeLogServiceID == service.id)
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    Circle()
                        .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
                        .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                    Text(service.projectName)
                        .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.PAGE_TITLE_FONT_SIZE - 5, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    ServiceMicroBadge(text: service.packageManager.rawValue, accent: false)
                    if service.startedBy == .ai {
                        ServiceMicroBadge(text: "AI", accent: true)
                            .help(String(localized: "由本机助手启动", bundle: .module))
                    }
                    Spacer(minLength: 0)
                }
                Text(PathDisplay.compact(service.projectPath))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(service.projectPath)
                runningScriptBar(service, isSelectedLog: logExpanded)
            }
            .padding(FluidTheme.Panel.CARD_PADDING)
            .zIndex(2)
            if logExpanded {
                divider
                ServiceLogPreviewBox(
                    viewModel: viewModel,
                    service: service,
                    maxHeight: .infinity,
                    showsFilter: true
                )
                .padding(FluidTheme.Panel.CARD_PADDING)
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    private func invalidCustomDetail(_ entry: (index: Int, spec: CustomServiceSpec)) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
            HStack {
                Text(entry.spec.name.isEmpty ? entry.spec.id : entry.spec.name)
                    .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.PAGE_TITLE_FONT_SIZE - 5, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                Spacer(minLength: 0)
                actionButton(String(localized: "删除", bundle: .module)) {
                    if case .blockedRunning(let message) = CustomServiceEditorLogic.deleteByIndex(
                        at: entry.index,
                        specID: entry.spec.id,
                        runningServices: snapshot.services,
                        settingsStore: settingsStore
                    ) {
                        viewModel.showFeedback(message, isFailure: true)
                    }
                }
            }
            Text(entry.spec.workingDirectory)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                .foregroundStyle(FluidTheme.Ink.caption)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
    }

    private func runningScriptBar(_ service: ManagedService, isSelectedLog: Bool) -> some View {
        let isStopping = viewModel.busyKeys.contains("stop:\(service.id)")
        let isRestarting = viewModel.busyKeys.contains("restart:\(service.id)")
        let busy = viewModel.isServiceBusy(service)
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            ServiceMicroBadge(text: service.script, accent: false)
            if let port = service.ports.first {
                Button {
                    viewModel.openService(service)
                } label: {
                    Text(port.openURL)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(PressButtonStyle())
                .help(port.openURL)
                .contextMenu {
                    Button(String(localized: "在浏览器打开", bundle: .module)) {
                        viewModel.openService(service)
                    }
                    Button(String(localized: "拷贝地址", bundle: .module)) {
                        viewModel.copyURL(port.openURL)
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
            Text(verbatim: "PID \(String(service.pid))")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(1)
            Spacer(minLength: 0)
            HoverIconButton(
                systemName: isSelectedLog ? "doc.text.fill" : "doc.text",
                help: isSelectedLog ? String(localized: "收起日志", bundle: .module) : String(localized: "查看日志", bundle: .module),
                active: isSelectedLog
            ) {
                if isSelectedLog {
                    activeLogServiceID = nil
                    activeLogInstanceKey = nil
                    viewModel.stopFollowing()
                } else {
                    activeLogServiceID = service.id
                    activeLogInstanceKey = ServicesViewModel.instanceKey(for: service)
                    viewModel.loadLogs(for: service, incremental: false)
                    viewModel.startFollowing(service)
                }
            }
            HoverIconButton(
                systemName: "arrow.triangle.2.circlepath",
                help: String(localized: "重启服务", bundle: .module),
                spinning: isRestarting,
                disabled: busy
            ) {
                viewModel.restartService(service)
            }
            HoverIconButton(
                systemName: "stop.circle",
                help: String(localized: "停止服务", bundle: .module),
                spinning: isStopping,
                disabled: busy
            ) {
                viewModel.stopService(service)
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING + 2)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(hoveredRunningBarID == service.id ? FluidTheme.Surface.sageTint : FluidTheme.Surface.card)
        )
        .onHover { hovering in
            if hovering {
                hoveredRunningBarID = service.id
            } else if hoveredRunningBarID == service.id {
                hoveredRunningBarID = nil
            }
        }
        .zIndex(hoveredRunningBarID == service.id ? 10 : 1)
    }

    private func footerBar(filteredCount: Int) -> some View {
        let failureCount = snapshot.recentExits.filter { $0.exitReason.isFailure }.count
        let doneCount = snapshot.recentExits.filter { !$0.exitReason.isFailure }.count
        var parts: [String] = [
            String(localized: "\(filteredCount) / \(snapshot.projects.count) 个项目", bundle: .module),
            String(localized: "\(snapshot.services.count) 个运行中", bundle: .module)
        ]
        if failureCount > 0 {
            parts.append(String(localized: "\(failureCount) 个异常", bundle: .module))
        }
        if doneCount > 0 {
            parts.append(String(localized: "\(doneCount) 个已完成", bundle: .module))
        }
        parts.append(String(localized: "\(scanDirectories.count) 个扫描目录", bundle: .module))
        parts.append(String(localized: "\(customServices.count) 个自定义", bundle: .module))
        return HStack {
            Text(parts.joined(separator: " · "))
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
            Spacer(minLength: 0)
        }
    }
}

private struct ProjectsSidebarRow: View {
    let selected: Bool
    let dotColor: Color?
    let isPinned: Bool
    let title: String
    let subtitle: String?
    let trailingBadge: String?
    let accentBadge: Bool
    var positiveBadge: Bool = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                } else if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                }
                VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                    Text(title)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: selected ? .semibold : .regular))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                            .foregroundStyle(FluidTheme.Ink.caption)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
                if let trailingBadge, !trailingBadge.isEmpty {
                    ServiceMicroBadge(text: trailingBadge, accent: accentBadge, positive: positiveBadge)
                }
            }
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(
                Capsule()
                    .fill(selected ? FluidTheme.Surface.sageTint : (isHovering ? FluidTheme.Surface.action : Color.clear))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ScriptLaunchChipView: View {
    let project: ProjectSummary
    let script: String
    let isDefault: Bool
    var viewModel: ServicesViewModel

    @State private var isHovering = false

    var body: some View {
        let isStarting = viewModel.isStarting(projectID: project.id, script: script)
        Button {
            viewModel.startService(project: project, script: script)
        } label: {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                ActiveSymbol(systemName: "play.fill", active: isStarting)
                    .font(.system(size: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE))
                Text(script)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: isDefault ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: FluidTheme.Dimension.SERVICES_SCRIPT_MAX_WIDTH, alignment: .leading)
                if isDefault {
                    Circle()
                        .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
                        .frame(width: FluidTheme.Dimension.SERVICES_DEFAULT_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DEFAULT_DOT_SIZE)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(FluidTheme.Ink.primary)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING + 1)
            .background(
                Capsule().fill(
                    (isDefault || isHovering) ? FluidTheme.Surface.sageTint : FluidTheme.Canvas.page
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .disabled(isStarting)
        .onHover { isHovering = $0 }
        .accessibilityLabel(isDefault ? String(localized: "\(script)（默认）", bundle: .module) : script)
        .help(String(localized: "\(script)（右键可设为默认命令）", bundle: .module))
        .contextMenu {
            Button(String(localized: "启动", bundle: .module)) {
                viewModel.startService(project: project, script: script)
            }
            Button(String(localized: "设为默认命令", bundle: .module)) {
                viewModel.setDefaultScript(script, for: project)
            }
        }
    }
}

private struct WorkbenchActionButton: View {
    let title: String
    let prominent: Bool
    let disabled: Bool
    let action: () -> Void
    @State private var isHovering = false

    init(_ title: String, prominent: Bool = false, disabled: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.prominent = prominent
        self.disabled = disabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                .foregroundStyle(
                    disabled
                        ? FluidTheme.Ink.disabled
                        : (prominent ? FluidTheme.ColorPalette.ON_BARK : FluidTheme.Ink.primary)
                )
                .lineLimit(1)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING + 2)
                .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING + 1)
                .background(
                    Capsule().fill(
                        prominent && !disabled
                            ? (isHovering ? FluidTheme.ColorPalette.BARK.opacity(0.90) : FluidTheme.ColorPalette.BARK)
                            : (isHovering && !disabled ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action)
                    )
                )
                .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(PressButtonStyle())
        .disabled(disabled)
        .onHover { isHovering = $0 }
    }
}

private struct WorkbenchToolbarButton: View {
    let systemName: String
    let title: String
    let isActive: Bool
    let isEnabled: Bool
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                Image(systemName: systemName)
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                Text(title)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                !isEnabled
                    ? FluidTheme.Ink.disabled
                    : (isActive || isHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
            )
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .frame(height: FluidTheme.Dimension.TOOLBAR_CONTROL_HEIGHT)
            .background(
                Capsule().fill(
                    isActive
                        ? FluidTheme.Surface.sageTint
                        : (isHovering && isEnabled ? FluidTheme.Surface.actionHover : FluidTheme.Surface.card)
                )
            )
            .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(PressButtonStyle())
        .disabled(!isEnabled)
        .onHover { isHovering = $0 }
        .help(help)
    }
}

private struct WorkbenchFilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected || isHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                .lineLimit(1)
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING + 1)
                .frame(height: FluidTheme.Dimension.TOOLBAR_CONTROL_HEIGHT - 4)
                .background {
                    if selected {
                        Capsule().fill(FluidTheme.Surface.sageTint)
                    } else if isHovering {
                        Capsule().fill(FluidTheme.Surface.action)
                    }
                }
                .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct RunnerFilterMenu: View {
    @Binding var selection: PackageManagerKind?
    @State private var isHovering = false

    private let options: [PackageManagerKind] = [.bun, .pnpm, .yarn, .npm, .custom]

    private var labelTitle: String {
        selection?.rawValue ?? String(localized: "全部运行器", bundle: .module)
    }

    var body: some View {
        Menu {
            Button {
                selection = nil
            } label: {
                if selection == nil {
                    Label(String(localized: "全部运行器", bundle: .module), systemImage: "checkmark")
                } else {
                    Text("全部运行器", bundle: .module)
                }
            }
            Divider()
            ForEach(options, id: \.self) { kind in
                Button {
                    selection = kind
                } label: {
                    if selection == kind {
                        Label(kind.rawValue, systemImage: "checkmark")
                    } else {
                        Text(kind.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                Text(labelTitle)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: selection == nil ? .regular : .medium))
                    .foregroundStyle(selection != nil || isHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                    .lineLimit(1)
                Spacer(minLength: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: FluidTheme.Dimension.SERVICES_COMPACT_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.caption)
            }
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .frame(minWidth: FluidTheme.Dimension.PROJECTS_PM_PICKER_WIDTH)
            .frame(height: FluidTheme.Dimension.TOOLBAR_CONTROL_HEIGHT)
            .background(
                Capsule()
                    .fill(isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Canvas.page)
            )
            .overlay(
                Capsule()
                    .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .onHover { isHovering = $0 }
        .accessibilityLabel(labelTitle)
    }
}
