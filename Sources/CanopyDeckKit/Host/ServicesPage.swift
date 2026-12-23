import AppKit
import CanopyToolWire
import Darwin
import Observation
import SwiftUI

/// 供 `ServicesPage` 与设置窗口共用的项目目录选择器。
@MainActor
public enum ServiceDirectoryPicker {
    /// 与 `ProjectScanner.canonicalPath` 保持一致，避免符号链接与 `/private` 前缀造成重复目录。
    private static func canonicalPath(_ rawPath: String) -> String {
        let expanded = (rawPath as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return "" }
        if let resolved = realpath(expanded, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    public static func chooseDirectory(using kernel: Kernel = .shared) -> String? {
        if let hook = kernel.hooks.chooseDirectory {
            return hook()
        }
        return chooseDirectoryDirect()
    }

    public static func chooseDirectoryDirect() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = String(localized: "添加目录", bundle: .module)
        panel.message = String(localized: "选择包含前端项目的目录（支持 Workspace，最多向下扫描 2 层）", bundle: .module)
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return nil }
        return url.path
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

/// 受管前端服务启动器 L2 面板：默认仅呈现「正在运行」与「最近活跃（最多 3 个项目）」，搜索展开全部项目与脚本。
struct ServicesPage: View {
    var kernel: Kernel
    var settingsStore = SettingsStore.shared

    private static let REFRESH_COMMAND_ID = "com.canopydeck.plugin.services.refresh"
    private static let ENSURE_COMMAND_ID = "com.canopydeck.plugin.services.ensure"
    private static let STOP_COMMAND_ID = "com.canopydeck.plugin.services.stop"
    private static let LOGS_COMMAND_ID = "com.canopydeck.plugin.services.logs"
    private static let OPEN_COMMAND_ID = "com.canopydeck.plugin.services.open"
    private static let LOG_PREVIEW_LINES = 40

    @State private var query = ""
    @State private var busyKeys: Set<String> = []
    @State private var expandedLogKey: String?
    @State private var logLinesByInstanceKey: [String: [String]] = [:]
    @State private var rowFeedback: String?
    @State private var rowFeedbackIsFailure = false
    @State private var feedbackToken = 0
    @State private var armedStopServiceKey: String?
    @State private var armToken = 0
    @State private var emptyStateHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var bodyHeight: CGFloat = 0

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
        let needle = trimmedQuery.lowercased()
        guard !needle.isEmpty else { return snapshot.projects }
        return snapshot.projects.filter { project in
            project.name.lowercased().contains(needle)
                || project.path.lowercased().contains(needle)
                || project.scripts.contains { $0.lowercased().contains(needle) }
        }
    }

    private static let LAUNCH_SCRIPT_NAMES: Set<String> = ["dev", "start", "serve", "preview"]

    private func hasLaunchScript(_ project: ProjectSummary) -> Bool {
        project.scripts.contains { script in
            let lowered = script.lowercased()
            return Self.LAUNCH_SCRIPT_NAMES.contains(lowered)
                || lowered.hasPrefix("dev:")
                || lowered.hasPrefix("start:")
                || lowered.hasPrefix("serve:")
                || lowered.hasPrefix("preview:")
        }
    }

    private var recentProjects: [ProjectSummary] {
        let runningPaths = Set(snapshot.services.map(\.projectPath))
        let idle = snapshot.projects.filter { !runningPaths.contains($0.path) }
        let sorted = idle.sorted { lhs, rhs in
            if lhs.lastUsedAt != rhs.lastUsedAt {
                return lhs.lastUsedAt > rhs.lastUsedAt
            }
            let lhsLaunch = hasLaunchScript(lhs)
            let rhsLaunch = hasLaunchScript(rhs)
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

    private func instanceKey(for service: ManagedService) -> String {
        "\(service.id):\(service.startedAt)"
    }

    private var isEmptyDirectory: Bool {
        // 移除全部扫描目录时只要仍有运行中服务，必须继续展示运行列表以保留停止入口。
        scanDirectories.isEmpty && snapshot.services.isEmpty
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
            let liveKeys = Set(services.map(instanceKey(for:)))
            if let expanded = expandedLogKey, !liveKeys.contains(expanded) {
                expandedLogKey = nil
            }
            if let armed = armedStopServiceKey, !liveKeys.contains(armed) {
                armedStopServiceKey = nil
                armToken += 1
            }
            logLinesByInstanceKey = logLinesByInstanceKey.filter { liveKeys.contains($0.key) }
        }
        .onDisappear {
            expandedLogKey = nil
            armedStopServiceKey = nil
            armToken += 1
        }
    }

    private var emptyDirectoryState: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: FluidTheme.Chrome.FINDER_TARGET_ICON_SIZE, weight: .regular))
                .foregroundStyle(FluidTheme.Ink.secondary)
            Text("尚未添加项目目录", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                .foregroundStyle(FluidTheme.Ink.primary)
            Text("添加后自动识别 package.json 与包管理器", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
                .multilineTextAlignment(.center)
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
                if let rowFeedback, !rowFeedback.isEmpty {
                    feedbackBanner(rowFeedback, isFailure: rowFeedbackIsFailure)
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

    private func feedbackBanner(_ message: String, isFailure: Bool) -> some View {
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
            Button {
                clearFeedback()
            } label: {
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
                spinning: busyKeys.contains("refresh"),
                disabled: busyKeys.contains("refresh")
            ) {
                refreshServices()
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
                    ? String(localized: "未在配置目录中找到前端项目", bundle: .module)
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
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                ForEach(filteredProjects) { project in
                    searchProjectRow(project)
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
        let isStopping = busyKeys.contains("stop:\(service.id)")
        let key = instanceKey(for: service)
        let logExpanded = expandedLogKey == key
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
                        microBadge(service.script, subtle: true)
                        if service.startedBy == .ai {
                            microBadge("AI", subtle: false)
                        }
                    }
                    Text(compactPath(service.projectPath))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 0)
                portActionButton(for: service)
                Button {
                    toggleLogs(for: service)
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
                    stopService(service)
                } label: {
                    ActiveSymbol(systemName: "stop.circle", active: isStopping)
                        .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.secondary)
                        .frame(width: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE, height: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
                .disabled(isStopping)
                .help(String(localized: "停止服务", bundle: .module))
            }

            if logExpanded {
                logPreviewBox(for: service)
            }
        }
        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.card)
        )
    }

    @ViewBuilder
    private func portActionButton(for service: ManagedService) -> some View {
        if let firstPort = service.ports.first {
            let label = ":\(firstPort.port)"
            Button {
                openService(service)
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
                    openService(service)
                }
                Button(String(localized: "拷贝地址", bundle: .module)) {
                    copyURL(firstPort.openURL)
                }
            }
        } else {
            Text("启动中", bundle: .module)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
        }
    }

    private func logPreviewBox(for service: ManagedService) -> some View {
        let key = instanceKey(for: service)
        let lines = logLinesByInstanceKey[key] ?? []
        let loading = busyKeys.contains("logs:\(key)")
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack {
                Text(loading ? String(localized: "读取中…", bundle: .module) : String(localized: "日志尾", bundle: .module))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.caption)
                Spacer(minLength: 0)
                Button {
                    loadLogs(for: service)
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
                    Text(lines.joined(separator: "\n"))
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: FluidTheme.Dimension.SERVICES_LOG_PREVIEW_MAX_HEIGHT)
            }
        }
        .padding(FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
        .background(
            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                .fill(FluidTheme.Surface.switchWell)
        )
    }

    private func recentProjectRow(_ project: ProjectSummary) -> some View {
        let primaryScript = project.scripts.first
        let key = primaryScript.map { "start:\(project.path):\($0)" } ?? ""
        let isStarting = !key.isEmpty && busyKeys.contains(key)
        return HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                    Text(project.name)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .regular))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    microBadge(project.packageManager.rawValue, subtle: true)
                }
                Text(compactPath(project.path))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
            if let primaryScript {
                Button {
                    startService(project: project, script: primaryScript)
                } label: {
                    HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                        ActiveSymbol(systemName: "play.fill", active: isStarting)
                            .font(.system(size: FluidTheme.Dimension.SERVICES_COMPACT_ICON_FONT_SIZE, weight: .semibold))
                        Text(primaryScript)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                            .lineLimit(1)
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
    }

    private func searchProjectRow(_ project: ProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            VStack(alignment: .leading, spacing: FluidTheme.Chrome.FACE_CARD_LINE_SPACING) {
                HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                    Text(project.name)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                        .lineLimit(1)
                    microBadge(project.packageManager.rawValue, subtle: true)
                    Spacer(minLength: 0)
                }
                Text(compactPath(project.path))
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING) {
                    ForEach(project.scripts, id: \.self) { script in
                        let running = snapshot.services.first { $0.projectPath == project.path && $0.script == script }
                        let startKey = "start:\(project.path):\(script)"
                        let isStarting = busyKeys.contains(startKey)
                        let isStopping = running.map { busyKeys.contains("stop:\($0.id)") } ?? false
                        let armed = running.map { armedStopServiceKey == instanceKey(for: $0) } ?? false
                        Button {
                            if let running {
                                handleConfirmedSearchStop(running)
                            } else {
                                startService(project: project, script: script)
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
                                            .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE - 1))
                                    }
                                } else {
                                    ActiveSymbol(systemName: "play.fill", active: isStarting)
                                        .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE - 1))
                                }
                                Text(script)
                                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: running != nil ? .semibold : .regular))
                                    .lineLimit(1)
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
                        .disabled(isStarting || isStopping)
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
    }

    private func microBadge(_ text: String, subtle: Bool) -> some View {
        Text(text)
            .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE, weight: .medium, design: .monospaced))
            .foregroundStyle(subtle ? FluidTheme.Ink.caption : FluidTheme.ColorPalette.ACCENT)
            .padding(.horizontal, FluidTheme.Dimension.SERVICES_BADGE_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Dimension.SERVICES_BADGE_VERTICAL_PADDING)
            .background(
                RoundedRectangle(cornerRadius: FluidTheme.Dimension.SERVICES_BADGE_CORNER_RADIUS, style: .continuous)
                    .fill(subtle ? FluidTheme.Surface.switchWell : FluidTheme.ColorPalette.ACCENT.opacity(FluidTheme.Dimension.SERVICES_AI_BADGE_OPACITY))
            )
    }

    private func compactPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home + "/") {
            return "~/" + path.dropFirst(home.count + 1)
        }
        return path
    }

    private func handleConfirmedSearchStop(_ service: ManagedService) {
        let key = instanceKey(for: service)
        if armedStopServiceKey == key {
            armedStopServiceKey = nil
            armToken += 1
            stopService(service)
            return
        }
        armedStopServiceKey = key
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
                armedStopServiceKey = nil
            }
        }
    }

    private func refreshServices() {
        busyKeys.insert("refresh")
        Task {
            let result = await kernel.performCommand(Self.REFRESH_COMMAND_ID, silent: true)
            busyKeys.remove("refresh")
            if result.isFailure {
                showFeedback(result.message, isFailure: true)
            }
        }
    }

    private func startService(project: ProjectSummary, script: String) {
        let key = "start:\(project.path):\(script)"
        busyKeys.insert(key)
        Task {
            let result = await kernel.performCommand(
                Self.ENSURE_COMMAND_ID,
                paths: [project.path, script, ServiceStarter.user.rawValue],
                silent: true
            )
            busyKeys.remove(key)
            showFeedback(result.message, isFailure: result.isFailure)
        }
    }

    private func stopService(_ service: ManagedService) {
        armedStopServiceKey = nil
        armToken += 1
        let stopKey = "stop:\(service.id)"
        let logKey = instanceKey(for: service)
        busyKeys.insert(stopKey)
        Task {
            let result = await kernel.performCommand(
                Self.STOP_COMMAND_ID,
                paths: [service.id],
                silent: true
            )
            busyKeys.remove(stopKey)
            if !result.isFailure && expandedLogKey == logKey {
                expandedLogKey = nil
            }
            showFeedback(result.message, isFailure: result.isFailure)
        }
    }

    private func openService(_ service: ManagedService) {
        Task {
            let result = await kernel.performCommand(Self.OPEN_COMMAND_ID, paths: [service.id], silent: true)
            if result.isFailure {
                showFeedback(result.message, isFailure: true)
            }
        }
    }

    private func copyURL(_ urlText: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlText, forType: .string)
        showFeedback(String(localized: "已拷贝地址", bundle: .module), isFailure: false)
    }

    private func toggleLogs(for service: ManagedService) {
        let key = instanceKey(for: service)
        if expandedLogKey == key {
            expandedLogKey = nil
            return
        }
        expandedLogKey = key
        loadLogs(for: service)
    }

    private func loadLogs(for service: ManagedService) {
        let key = instanceKey(for: service)
        let busyKey = "logs:\(key)"
        busyKeys.insert(busyKey)
        Task {
            let result = await kernel.performCommand(
                Self.LOGS_COMMAND_ID,
                paths: [service.id, String(Self.LOG_PREVIEW_LINES)],
                silent: true
            )
            busyKeys.remove(busyKey)
            if let tail = result.serviceLogs {
                logLinesByInstanceKey[key] = tail.lines
            } else if result.isFailure {
                showFeedback(result.message, isFailure: true)
            }
        }
    }

    private func showFeedback(
        _ message: String,
        isFailure: Bool,
        duration: TimeInterval = FluidTheme.Timing.TOAST_DISPLAY_DURATION
    ) {
        guard !message.isEmpty else { return }
        rowFeedback = message
        rowFeedbackIsFailure = isFailure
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

    private func clearFeedback() {
        rowFeedback = nil
        rowFeedbackIsFailure = false
    }
}
