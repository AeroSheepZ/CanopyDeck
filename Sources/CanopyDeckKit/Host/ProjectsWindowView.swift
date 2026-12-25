import AppKit
import CanopyToolWire
import SwiftUI

/// L3 全量项目列表窗口内容（窗口本身归属 `MenuBarShell`，本视图复用 `ServicesViewModel` 与共享子视图）。
@MainActor
public struct ProjectsWindowView: View {
    var kernel: Kernel
    var settingsStore = SettingsStore.shared

    private enum RunFilter: Hashable, CaseIterable {
        case all
        case running
        case stopped

        var title: String {
            switch self {
            case .all: return String(localized: "全部", bundle: .module)
            case .running: return String(localized: "运行中", bundle: .module)
            case .stopped: return String(localized: "已停止", bundle: .module)
            }
        }
    }

    @State private var viewModel: ServicesViewModel
    @State private var query = ""
    @State private var runFilter: RunFilter = .all
    @State private var pmFilter: PackageManagerKind?
    @State private var showDirectoryBar = false
    @State private var editingCustomService: CustomServiceSheetRequest?

    private struct CustomServiceSheetRequest: Identifiable {
        let id = UUID()
        let spec: CustomServiceSpec?
    }

    public init(kernel: Kernel = .shared) {
        self.kernel = kernel
        _viewModel = State(initialValue: ServicesViewModel(kernel: kernel))
    }

    private var scanDirectories: [String] {
        settingsStore.settings.serviceScanDirectories
    }

    private var customServices: [CustomServiceSpec] {
        settingsStore.settings.customServices
    }

    private var snapshot: ServicesSnapshot {
        kernel.servicesSnapshot
    }

    private func computeViewData() -> (
        servicesByKey: [String: [ManagedService]],
        filteredProjects: [ProjectSummary],
        orphanServices: [ManagedService],
        invalidCustomEntries: [(index: Int, spec: CustomServiceSpec)]
    ) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let servicesByKey = Dictionary(grouping: snapshot.services, by: \.projectGroupKey)
        let projectIDs = Set(snapshot.projects.map(\.id))

        let filteredProjects = snapshot.projects.filter { project in
            if !needle.isEmpty && !project.matches(query: needle) {
                return false
            }
            let isRunning = servicesByKey[project.id] != nil
            switch runFilter {
            case .all:
                break
            case .running:
                if !isRunning { return false }
            case .stopped:
                if isRunning { return false }
            }
            if let pmFilter, project.packageManager != pmFilter {
                return false
            }
            return true
        }

        // 已不在扫描列表或自定义配置中的存活服务仍须露出，保证移除目录或删除条目后仍能查看与停止。
        let orphanServices: [ManagedService]
        if runFilter == .stopped {
            orphanServices = []
        } else {
            let loweredNeedle = needle.lowercased()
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
        let invalidCustomEntries = CustomServiceSpec.partitionList(customServices).invalid
        return (servicesByKey, filteredProjects, orphanServices, invalidCustomEntries)
    }

    public var body: some View {
        let data = computeViewData()
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                headerBar
                    .padding(FluidTheme.Panel.CARD_PADDING)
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
            .background(FluidTheme.ColorPalette.BACKGROUND)
            .zIndex(1)
            projectListBody(
                servicesByKey: data.servicesByKey,
                filteredProjects: data.filteredProjects,
                orphanServices: data.orphanServices,
                invalidCustomEntries: data.invalidCustomEntries
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            VStack(spacing: 0) {
                divider
                footerBar(filteredCount: data.filteredProjects.count)
                    .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                    .padding(.vertical, FluidTheme.Panel.SECTION_SPACING)
            }
            .background(FluidTheme.ColorPalette.BACKGROUND)
            .zIndex(1)
        }
        .background(FluidTheme.ColorPalette.BACKGROUND)
        .frame(
            minWidth: FluidTheme.Dimension.PROJECTS_WINDOW_MIN_WIDTH,
            minHeight: FluidTheme.Dimension.PROJECTS_WINDOW_MIN_HEIGHT
        )
        .onChange(of: snapshot.services) { _, services in
            viewModel.pruneStaleState(for: services)
        }
        .sheet(item: $editingCustomService) { request in
            CustomServiceEditorSheet(
                editingSpec: request.spec,
                runningServices: snapshot.services,
                settingsStore: settingsStore,
                onDismiss: { editingCustomService = nil },
                onSaved: { spec in
                    editingCustomService = nil
                    viewModel.showFeedback(
                        String(localized: "已保存自定义服务 \(spec.name)", bundle: .module),
                        isFailure: false
                    )
                }
            )
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(FluidTheme.Surface.hairline)
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }

    private var unavailableBanner: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                .foregroundStyle(FluidTheme.ColorPalette.ACCENT)
            Text("开发服务工具未启用或未运行，请在设置「工具」页检查状态。", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
            Spacer(minLength: 0)
        }
    }

    private var headerBar: some View {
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

            Picker("", selection: $runFilter) {
                ForEach(RunFilter.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: FluidTheme.Dimension.PROJECTS_STATE_FILTER_WIDTH)

            Picker("", selection: $pmFilter) {
                Text("全部运行器", bundle: .module).tag(PackageManagerKind?.none)
                Text("bun").tag(Optional(PackageManagerKind.bun))
                Text("pnpm").tag(Optional(PackageManagerKind.pnpm))
                Text("yarn").tag(Optional(PackageManagerKind.yarn))
                Text("npm").tag(Optional(PackageManagerKind.npm))
                Text("custom").tag(Optional(PackageManagerKind.custom))
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: FluidTheme.Dimension.PROJECTS_PM_PICKER_WIDTH)

            Button {
                editingCustomService = CustomServiceSheetRequest(spec: nil)
            } label: {
                HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                    Image(systemName: "plus")
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                    Text("自定义", bundle: .module)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                }
                .foregroundStyle(viewModel.isServiceAvailable ? FluidTheme.Ink.secondary : FluidTheme.Ink.disabled)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                .background(
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                        .fill(FluidTheme.Surface.card)
                )
            }
            .buttonStyle(PressButtonStyle())
            .disabled(!viewModel.isServiceAvailable)
            .help(String(localized: "添加自定义服务", bundle: .module))

            Button {
                showDirectoryBar.toggle()
            } label: {
                HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                    Image(systemName: "folder")
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                    Text("目录", bundle: .module)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                }
                .foregroundStyle(showDirectoryBar ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                .background(
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                        .fill(showDirectoryBar ? FluidTheme.Surface.selected : FluidTheme.Surface.card)
                )
            }
            .buttonStyle(PressButtonStyle())

            Button {
                viewModel.refreshServices()
            } label: {
                let disabled = viewModel.busyKeys.contains("refresh") || !viewModel.isServiceAvailable
                ActiveSymbol(systemName: "arrow.clockwise", active: viewModel.busyKeys.contains("refresh"))
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                    .foregroundStyle(disabled ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
                    .frame(
                        width: FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE,
                        height: FluidTheme.Chrome.POPOVER_ICON_BUTTON_SIZE
                    )
                    .background(FluidTheme.Surface.card)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
            }
            .buttonStyle(PressButtonStyle())
            .disabled(viewModel.busyKeys.contains("refresh") || !viewModel.isServiceAvailable)
            .help(String(localized: "刷新服务", bundle: .module))
        }
    }

    private func actionButton(_ title: String, prominent: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                .foregroundStyle(prominent ? FluidTheme.ColorPalette.ON_ACCENT : FluidTheme.Ink.primary)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING)
                .background(
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                        .fill(prominent ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Surface.action)
                )
        }
        .buttonStyle(PressButtonStyle())
        .disabled(disabled)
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
    private func projectListBody(
        servicesByKey: [String: [ManagedService]],
        filteredProjects: [ProjectSummary],
        orphanServices: [ManagedService],
        invalidCustomEntries: [(index: Int, spec: CustomServiceSpec)]
    ) -> some View {
        if !viewModel.isServiceAvailable && snapshot.services.isEmpty && snapshot.projects.isEmpty && invalidCustomEntries.isEmpty {
            Text("开发服务工具未启用或未运行，请在设置「工具」页检查状态。", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if ServicesViewModel.hasNoConfiguredEntries(
            scanDirectories: scanDirectories,
            customServices: customServices,
            runningServices: snapshot.services
        ) {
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
        } else if filteredProjects.isEmpty && orphanServices.isEmpty && invalidCustomEntries.isEmpty {
            Text("没有匹配的项目", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                    if !orphanServices.isEmpty {
                        Text("运行中（未在当前配置）", bundle: .module)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                            .foregroundStyle(FluidTheme.Ink.caption)
                        ForEach(orphanServices) { service in
                            orphanServiceCard(service)
                        }
                    }
                    if !invalidCustomEntries.isEmpty {
                        Text("无效或重复的自定义服务", bundle: .module)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                            .foregroundStyle(FluidTheme.Ink.caption)
                        ForEach(invalidCustomEntries, id: \.index) { entry in
                            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                                Text(entry.spec.name.isEmpty ? entry.spec.id : entry.spec.name)
                                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                                    .foregroundStyle(FluidTheme.Ink.primary)
                                    .lineLimit(1)
                                Text(entry.spec.workingDirectory)
                                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                                    .foregroundStyle(FluidTheme.Ink.caption)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                                Spacer(minLength: 0)
                                Button {
                                    if case .blockedRunning(let message) = CustomServiceEditorLogic.deleteByIndex(
                                        at: entry.index,
                                        specID: entry.spec.id,
                                        runningServices: snapshot.services,
                                        settingsStore: settingsStore
                                    ) {
                                        viewModel.showFeedback(message, isFailure: true)
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                                        .foregroundStyle(FluidTheme.Ink.secondary)
                                }
                                .buttonStyle(PressButtonStyle())
                                .help(String(localized: "删除自定义服务", bundle: .module))
                            }
                            .padding(FluidTheme.Panel.CARD_PADDING)
                            .background(
                                RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
                                    .fill(FluidTheme.Surface.card)
                            )
                        }
                    }
                    ForEach(filteredProjects) { project in
                        projectCard(project, runningServices: servicesByKey[project.id] ?? [])
                    }
                }
                .padding(FluidTheme.Panel.CARD_PADDING)
            }
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func orphanServiceCard(_ service: ManagedService) -> some View {
        let key = ServicesViewModel.instanceKey(for: service)
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Circle()
                    .fill(FluidTheme.ColorPalette.RUNNING)
                    .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                Text(service.projectName)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
                    .layoutPriority(0.5)
                ServiceMicroBadge(text: service.packageManager.rawValue, accent: false)
                if service.startedBy == .ai {
                    ServiceMicroBadge(text: "AI", accent: true)
                }
                Spacer(minLength: 0)
                Text(PathDisplay.compact(service.projectPath))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(minWidth: FluidTheme.Panel.FIGURE_NAME_WIDTH, alignment: .trailing)
                    .help(service.projectPath)
            }
            runningScriptBar(service)
            if viewModel.expandedLogKey == key {
                ServiceLogPreviewBox(
                    viewModel: viewModel,
                    service: service,
                    maxHeight: FluidTheme.Dimension.PROJECTS_LOG_PREVIEW_MAX_HEIGHT
                )
            }
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        )
        .contextMenu {
            ServiceProjectContextMenu(viewModel: viewModel, path: service.projectPath, includeRevealInFinder: true)
        }
    }

    private func projectCard(_ project: ProjectSummary, runningServices: [ManagedService]) -> some View {
        let isRunning = !runningServices.isEmpty
        let hasAIStarter = runningServices.contains { $0.startedBy == .ai }
        let expandedService = runningServices.first {
            ServicesViewModel.instanceKey(for: $0) == viewModel.expandedLogKey
        }
        let runningByScript = Dictionary(
            runningServices.map { ($0.script, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                if isRunning {
                    Circle()
                        .fill(FluidTheme.ColorPalette.RUNNING)
                        .frame(width: FluidTheme.Dimension.SERVICES_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DOT_SIZE)
                }
                Text(project.name)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
                    .layoutPriority(0.5)
                if let pkg = project.packageName, pkg != project.name {
                    ServiceMicroBadge(text: pkg, accent: false)
                }
                ServiceMicroBadge(text: project.packageManager.rawValue, accent: false)
                if hasAIStarter {
                    ServiceMicroBadge(text: "AI", accent: true)
                }
                Spacer(minLength: 0)
                Text(PathDisplay.compact(project.path))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(minWidth: FluidTheme.Panel.FIGURE_NAME_WIDTH, alignment: .trailing)
                    .help(project.path)
                if let customID = project.customServiceID,
                   let spec = customServices.first(where: { $0.id == customID }) {
                    let isActiveOrStarting = !runningServices.isEmpty
                        || project.scripts.contains { viewModel.isStarting(projectID: project.id, script: $0) }
                    Button {
                        editingCustomService = CustomServiceSheetRequest(spec: spec)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                            .foregroundStyle(isActiveOrStarting ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
                    }
                    .buttonStyle(PressButtonStyle())
                    .disabled(isActiveOrStarting)
                    .help(
                        isActiveOrStarting
                            ? String(localized: "请先停止该服务再编辑", bundle: .module)
                            : String(localized: "编辑自定义服务", bundle: .module)
                    )
                    Button {
                        if case .blockedRunning(let message) = CustomServiceEditorLogic.delete(
                            spec,
                            runningServices: snapshot.services,
                            isStarting: isActiveOrStarting,
                            settingsStore: settingsStore
                        ) {
                            viewModel.showFeedback(message, isFailure: true)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                            .foregroundStyle(isActiveOrStarting ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
                    }
                    .buttonStyle(PressButtonStyle())
                    .disabled(isActiveOrStarting)
                    .help(
                        isActiveOrStarting
                            ? String(localized: "请先停止该服务再删除", bundle: .module)
                            : String(localized: "删除自定义服务", bundle: .module)
                    )
                }
            }

            if !runningServices.isEmpty {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    ForEach(runningServices) { service in
                        runningScriptBar(service)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                    ForEach(project.scripts, id: \.self) { script in
                        let running = runningByScript[script]
                        let isStarting = viewModel.isStarting(projectID: project.id, script: script)
                        let isBusy = running.map { viewModel.isServiceBusy($0) } ?? false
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
                                    Image(systemName: armed ? "exclamationmark.circle.fill" : "stop.fill")
                                        .font(.system(size: FluidTheme.Dimension.SERVICES_COMPACT_ICON_FONT_SIZE))
                                        .foregroundStyle(armed ? FluidTheme.ColorPalette.ACCENT : FluidTheme.ColorPalette.RUNNING)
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
                            .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING)
                            .background(
                                RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                                    .fill(running != nil ? FluidTheme.Surface.selected : FluidTheme.Surface.action)
                            )
                        }
                        .buttonStyle(PressButtonStyle())
                        .disabled(isStarting || isBusy)
                    }
                }
            }

            if let expandedService {
                ServiceLogPreviewBox(
                    viewModel: viewModel,
                    service: expandedService,
                    maxHeight: FluidTheme.Dimension.PROJECTS_LOG_PREVIEW_MAX_HEIGHT
                )
            }
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        )
        .contextMenu {
            ServiceProjectContextMenu(viewModel: viewModel, path: project.path, includeRevealInFinder: true)
        }
    }

    private func runningScriptBar(_ service: ManagedService) -> some View {
        let key = ServicesViewModel.instanceKey(for: service)
        let isStopping = viewModel.busyKeys.contains("stop:\(service.id)")
        let isRestarting = viewModel.busyKeys.contains("restart:\(service.id)")
        let busy = viewModel.isServiceBusy(service)
        let logExpanded = viewModel.expandedLogKey == key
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
                        .help(port.openURL)
                }
                .buttonStyle(PressButtonStyle())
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
            Button {
                viewModel.toggleLogs(for: service)
            } label: {
                Image(systemName: logExpanded ? "doc.text.fill" : "doc.text")
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                    .foregroundStyle(logExpanded ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
            }
            .buttonStyle(PressButtonStyle())
            .help(String(localized: "查看日志尾", bundle: .module))
            Button {
                viewModel.restartService(service)
            } label: {
                ActiveSymbol(systemName: "arrow.triangle.2.circlepath", active: isRestarting)
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                    .foregroundStyle(busy ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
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
            }
            .buttonStyle(PressButtonStyle())
            .disabled(busy)
            .help(String(localized: "停止服务", bundle: .module))
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING + 1)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.switchWell)
        )
    }

    private func footerBar(filteredCount: Int) -> some View {
        HStack {
            Text(
                String(
                    localized: "\(filteredCount) / \(snapshot.projects.count) 个项目 · \(snapshot.services.count) 个运行中 · \(scanDirectories.count) 个扫描目录 · \(customServices.count) 个自定义",
                    bundle: .module
                )
            )
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.caption)
            Spacer(minLength: 0)
        }
    }
}
