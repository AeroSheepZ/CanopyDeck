import AppKit
import SwiftUI
import CanopyDeckKit

/// 独立设置窗口的尺寸。
enum SettingsWindowMetrics {
    static let WIDTH: CGFloat = 760
    static let HEIGHT: CGFloat = 520
    static let MIN_WIDTH: CGFloat = 640
    static let MIN_HEIGHT: CGFloat = 420
    static let SIDEBAR_IDEAL: CGFloat = 180
}

/// 设置窗口侧栏项：通用、工具、助手、系统。
private enum SettingsWindowPane: Hashable {
    case preferences
    case tools
    case assistant
    case system
}

/// 恢复默认的两段式确认窗口时长（秒）。超时未确认自动解除。
private let RESET_CONFIRMATION_WINDOW_SECONDS: TimeInterval = 5.0

/// 菜单栏外壳的设置窗口。
@MainActor
struct SettingsWindowView: View {
    var languageDraft: SettingsLanguageDraft
    var onboarding = PermissionOnboardingSession.shared
    @State private var selection: SettingsWindowPane = .preferences
    @State private var titlebarInset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: titlebarInset)
                .frame(maxWidth: .infinity)
            Group {
                if onboarding.shows {
                    PermissionOnboardingView()
                } else {
                    settingsSplit
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // 窗体材质由 AppKit NSVisualEffectView 托底（含标题带）；这里保持透明以免盖住。
        .background(Color.clear)
        .background(WindowTitlebarProbe(inset: $titlebarInset))
        .frame(
            minWidth: SettingsWindowMetrics.MIN_WIDTH,
            minHeight: SettingsWindowMetrics.MIN_HEIGHT
        )
    }

    private var settingsSplit: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(FluidTheme.Surface.hairline)
                .frame(width: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
                .frame(maxHeight: .infinity)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            sidebarButton(.preferences, title: String(localized: "通用", bundle: .module), systemImage: "slider.horizontal.3")
            sidebarButton(.tools, title: String(localized: "工具", bundle: .module), systemImage: "square.grid.2x2")
            sidebarButton(.assistant, title: String(localized: "助手", bundle: .module), systemImage: "bubble.left.and.bubble.right")
            sidebarButton(.system, title: String(localized: "系统", bundle: .module), systemImage: "gearshape")
            Spacer(minLength: 0)
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .frame(width: SettingsWindowMetrics.SIDEBAR_IDEAL)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(FluidTheme.Surface.card)
    }

    private func sidebarButton(_ pane: SettingsWindowPane, title: String, systemImage: String) -> some View {
        let selected = selection == pane
        return Button {
            selection = pane
        } label: {
            sidebarButtonLabel(title, systemImage: systemImage, selected: selected)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                .padding(.vertical, FluidTheme.Panel.CARD_ROW_SPACING)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                            .fill(FluidTheme.Surface.selected)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
        }
        .buttonStyle(PressButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sidebarButtonLabel(_ title: String, systemImage: String, selected: Bool = false) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .preferences:
            SettingsPreferencesForm(languageDraft: languageDraft)
        case .tools:
            SettingsToolsForm()
        case .assistant:
            SettingsAssistantForm()
        case .system:
            SettingsSystemForm(languageDraft: languageDraft)
        }
    }
}

/// 通用偏好：启动、Dock、语言、菜单栏指标与外观。
@MainActor
private struct SettingsPreferencesForm: View {
    var languageDraft: SettingsLanguageDraft
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared

    private var metricStatuses: [StatusContribution] {
        kernel.statuses.filter(StatusRole.isIndicator)
    }

    var body: some View {
        SettingsPage {
            SettingsCard(String(localized: "通用", bundle: .module)) {
                settingsToggle(String(localized: "登录时自动启动", bundle: .module), isOn: launchAtLoginBinding)
                settingsToggle(String(localized: "隐藏 Dock 图标", bundle: .module), isOn: hideDockIconBinding)
                SettingsRow(
                    String(localized: "语言", bundle: .module),
                    hint: String(localized: "更改后需重新打开应用才会生效；关闭设置且未重启则恢复原语言。", bundle: .module)
                ) {
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        Picker("", selection: languageDraftBinding) {
                            ForEach(AppLanguagePreference.allCases) { option in
                                Text(option.menuTitle).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        if languageDraft.needsRelaunch {
                            SettingsActionButton(
                                String(localized: "重启 Canopy", bundle: .module),
                                isProminent: true
                            ) {
                                languageDraft.commitAndRelaunch()
                            }
                        }
                    }
                }
            }
            if !metricStatuses.isEmpty {
                SettingsCard(String(localized: "菜单栏", bundle: .module)) {
                    SettingsRow(
                        String(localized: "显示短指标", bundle: .module),
                        hint: String(localized: "关掉后只在菜单栏保留图标，左键仍打开下拉面板。", bundle: .module)
                    ) {
                        Toggle("", isOn: settingsStore.binding(\.showMenuBarMetric))
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    SettingsRow(
                        String(localized: "指标来源", bundle: .module),
                        hint: String(localized: "未指定时按工具顺序取第一条可作指标的状态。", bundle: .module)
                    ) {
                        Picker("", selection: leadingStatusBinding) {
                            Text("按工具顺序", bundle: .module).tag(String?.none)
                            ForEach(metricStatuses) { status in
                                Text(statusChoiceTitle(status)).tag(Optional(status.id))
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }
            SettingsCard(String(localized: "外观", bundle: .module)) {
                SettingsRow(
                    String(localized: "界面外观", bundle: .module),
                    hint: String(localized: "菜单栏面板与设置窗口共用此项。", bundle: .module)
                ) {
                    Picker("", selection: appearanceBinding) {
                        ForEach(AppAppearancePreference.allCases) { option in
                            Text(option.menuTitle).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
            SettingsFootnote(text: String(localized: "隐藏 Dock 图标打开后，平时不在 Dock 显示。设置窗口打开时会暂时出现，方便使用顶部菜单。", bundle: .module))
        }
    }

    private var languageDraftBinding: Binding<AppLanguagePreference> {
        Binding(
            get: { languageDraft.selection },
            set: { languageDraft.selection = $0 }
        )
    }

    private var appearanceBinding: Binding<AppAppearancePreference> {
        Binding(
            get: { settingsStore.settings.appAppearance },
            set: { newValue in
                settingsStore.set(\.appAppearance, to: newValue)
                AppPresentation.notifyAppearanceDidChange()
            }
        )
    }

    private var leadingStatusBinding: Binding<String?> {
        Binding(
            get: {
                guard let id = settingsStore.settings.leadingStatusID,
                      let status = kernel.statuses.first(where: { $0.id == id }),
                      StatusRole.isIndicator(status) else {
                    return nil
                }
                return id
            },
            set: {
                settingsStore.set(\.leadingStatusID, to: $0)
                kernel.alignUnchosenFocus()
            }
        )
    }

    private func statusChoiceTitle(_ status: StatusContribution) -> String {
        let name = kernel.plugins.first { $0.id == status.ownerID }?.displayName ?? status.ownerID
        let siblings = metricStatuses.filter { $0.ownerID == status.ownerID }
        let headline = status.text.replacingOccurrences(of: "\n", with: " ")
        if siblings.count > 1, !headline.isEmpty, headline != name {
            return "\(name) · \(headline)"
        }
        return name
    }

    private func settingsToggle(_ label: String, isOn: Binding<Bool>) -> some View {
        SettingsRow(label) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.settings.launchAtLogin },
            set: { newValue in
                settingsStore.set(\.launchAtLogin, to: newValue)
                LoginItemManager.applyCurrentSetting()
            }
        )
    }

    private var hideDockIconBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.settings.hideDockIcon },
            set: { newValue in
                settingsStore.set(\.hideDockIcon, to: newValue)
                AppActivation.apply()
            }
        )
    }
}

/// 工具页：内置工具的启停、顺序、偏好与快捷键。
@MainActor
private struct SettingsToolsForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var expandedPluginID: String?

    private var tools: [any CanopyPlugin] {
        _ = settingsStore.settings.pluginOrder
        return kernel.orderedPlugins().filter { !$0.isViewport && !$0.isService }
    }

    var body: some View {
        SettingsPage {
            SettingsCard(String(localized: "内置工具", bundle: .module)) {
                SettingsFootnote(text: String(localized: "排在前面的工具，在菜单栏面板的切换条里也排在前面。", bundle: .module))
                if tools.isEmpty {
                    SettingsFootnote(text: String(localized: "没有工具", bundle: .module))
                } else {
                    ForEach(tools, id: \.id) { plugin in
                        if plugin.id != tools.first?.id {
                            SettingsDivider()
                        }
                        PluginSettingsCard(
                            plugin: plugin,
                            isExpanded: expandedPluginID == plugin.id,
                            toggleExpanded: {
                                expandedPluginID = expandedPluginID == plugin.id ? nil : plugin.id
                            }
                        )
                    }
                }
            }
        }
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(FluidTheme.Surface.hairline)
            .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
    }
}

/// 同一张工具卡片里的小节名。
struct SettingsInsetLabel: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
            .foregroundStyle(FluidTheme.Ink.secondary)
    }
}

/// 助手页：CLI / Skill 安装状态、主流 Agent 集成及可调用命令权限控制。
@MainActor
private struct SettingsAssistantForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var cliStatus: AssistantCLILinker.LinkStatus = .notLinked
    @State private var localBinOnPATH = true
    @State private var probedLoginPATH: String?
    @State private var probeGeneration = 0
    @State private var bundledSkillDir: URL?
    @State private var agentSnapshots: [AssistantAgentSnapshot] = []
    @State private var cliNote: (text: String, isFailure: Bool)?
    @State private var agentNote: (text: String, isFailure: Bool)?

    private var groups: [(plugin: any CanopyPlugin, commands: [CommandContribution])] {
        _ = settingsStore.settings.pluginOrder
        _ = settingsStore.settings.disabledPluginIDs
        return kernel.orderedPlugins().compactMap { plugin in
            guard kernel.isEnabled(plugin.id) else { return nil }
            let commands = kernel.commands.filter { $0.ownerID == plugin.id && $0.listed }
            guard !commands.isEmpty else { return nil }
            return (plugin, commands)
        }
    }

    private var cliPath: String {
        executablePath(named: "canopy")
    }

    private var mcpPath: String {
        executablePath(named: "CanopyMCP")
    }

    private var isMCPReadyForCopy: Bool {
        AssistantCLILinker.isUsableExecutable(at: mcpPath)
    }

    private var isCLIReadyForCopy: Bool {
        AssistantCLILinker.isUsableExecutable(at: cliPath)
    }

    private var isSkillTranslocated: Bool {
        if cliStatus == .appTranslocated { return true }
        if agentSnapshots.contains(where: { $0.skillStatus == .appTranslocated }) { return true }
        return bundledSkillDir?.path.contains("/AppTranslocation/") == true
    }

    private var skillFileURL: URL? {
        guard let bundledSkillDir else { return nil }
        let fileURL = bundledSkillDir.appendingPathComponent("SKILL.md", isDirectory: false)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    private var pendingDetectedSkillTargets: [AssistantAgentSnapshot] {
        guard bundledSkillDir != nil, !isSkillTranslocated else { return [] }
        return agentSnapshots.filter {
            $0.detected && ($0.skillStatus == .notInstalled || $0.skillStatus == .dangling)
        }
    }

    private var quickCommands: [(command: String, summary: String)] {
        [
            ("canopy status", String(localized: "读取当前状态摘要", bundle: .module)),
            ("canopy services ensure <project> <script>", String(localized: "幂等启动或复用前端服务", bundle: .module)),
            ("canopy ports", String(localized: "列出监听端口与受管服务", bundle: .module)),
        ]
    }

    private func executablePath(named name: String) -> String {
        Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent(name)
            .path ?? ""
    }

    var body: some View {
        SettingsPage {
            cliAndSkillCard
            agentIntegrationCard
            commandPermissionsCard
        }
        .onAppear {
            refreshState(probeShell: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshState(probeShell: true)
        }
    }

    private var cliAndSkillCard: some View {
        SettingsCard(String(localized: "命令行与 Skill", bundle: .module)) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                SettingsFootnote(text: String(localized: "管理随应用分发的 CLI、MCP 与内置 SKILL.md，不改动 shell 启动文件。", bundle: .module))
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                AssistantPillButton(String(localized: "刷新", bundle: .module)) {
                    refreshState(probeShell: true)
                }
            }
            if let cliNote {
                AssistantNoteBanner(text: cliNote.text, isFailure: cliNote.isFailure)
            }
            cliRow
            if !localBinOnPATH {
                pathHintRow
            }
            SettingsDivider()
            mcpRow
            SettingsDivider()
            skillRow
            SettingsDivider()
            SettingsInsetLabel(String(localized: "常用命令", bundle: .module))
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                ForEach(quickCommands, id: \.command) { item in
                    HStack(alignment: .top, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                            Text(item.command)
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                                .foregroundStyle(FluidTheme.Ink.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .textSelection(.enabled)
                            Text(item.summary)
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundStyle(FluidTheme.Ink.caption)
                                .lineLimit(1)
                        }
                        Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                        AssistantPillButton(String(localized: "拷贝", bundle: .module)) {
                            copyCLINote(item.command, note: String(localized: "已拷贝命令", bundle: .module))
                        }
                    }
                }
            }
        }
    }

    private var cliRow: some View {
        let badge = cliBadge(cliStatus)
        let linkURL = AssistantCLILinker.defaultLinkURL()
        let revealURL = (cliStatus == .conflict || cliStatus == .linked || cliStatus == .dangling)
            ? existingRevealURL(for: linkURL)
            : nil
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("canopy")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                AssistantStatusPill(label: badge.label, color: badge.color)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                if cliStatus == .notLinked {
                    AssistantPillButton(String(localized: "安装", bundle: .module), isProminent: true) {
                        linkCLI()
                    }
                } else if cliStatus == .dangling {
                    AssistantPillButton(String(localized: "修复", bundle: .module), isProminent: true) {
                        linkCLI()
                    }
                } else if cliStatus == .linked {
                    AssistantPillButton(String(localized: "卸载", bundle: .module)) {
                        unlinkCLI()
                    }
                }
                if let revealURL {
                    AssistantPillButton(String(localized: "打开目录", bundle: .module)) {
                        NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                    }
                }
                AssistantPillButton(String(localized: "拷贝路径", bundle: .module), isEnabled: isCLIReadyForCopy) {
                    copyCLINote(cliPath, note: String(localized: "已拷贝 CLI 路径", bundle: .module))
                }
            }
            Text(cliRowDetail)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: cliStatus == .conflict || cliStatus == .appTranslocated || cliStatus == .missingExecutable ? .default : .monospaced))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var cliRowDetail: String {
        switch cliStatus {
        case .conflict:
            return String(localized: "检测到 ~/.local/bin/canopy 指向其他程序或无法访问，未自动覆盖", bundle: .module)
        case .appTranslocated:
            return String(localized: "请先将 CanopyDeck 移入「应用程序」后再安装", bundle: .module)
        case .missingExecutable:
            return String(localized: "未找到随应用分发的 canopy 可执行文件，请使用完整应用包运行", bundle: .module)
        default:
            return PathDisplay.compact(AssistantCLILinker.defaultLinkURL().path)
        }
    }

    private var pathHintRow: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Text(String(localized: "~/.local/bin 尚未加入登录 PATH", bundle: .module))
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.ColorPalette.ACCENT)
            Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            AssistantPillButton(String(localized: "拷贝 export", bundle: .module)) {
                copyCLINote(
                    AssistantCLILinker.PATH_EXPORT_COMMAND,
                    note: String(localized: "已拷贝 PATH 导出命令", bundle: .module)
                )
            }
        }
    }

    private var mcpRow: some View {
        let translocated = cliStatus == .appTranslocated || mcpPath.contains("/AppTranslocation/")
        let badge: (label: String, color: Color) = translocated
            ? (String(localized: "临时目录", bundle: .module), FluidTheme.ColorPalette.ACCENT)
            : (isMCPReadyForCopy
                ? (String(localized: "可用", bundle: .module), FluidTheme.ColorPalette.RUNNING)
                : (String(localized: "缺失", bundle: .module), FluidTheme.ColorPalette.ACCENT))
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("CanopyMCP")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                AssistantStatusPill(label: badge.label, color: badge.color)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                AssistantPillButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
                    copyMCPConfig(scope: .cli)
                }
                AssistantPillButton(String(localized: "拷贝路径", bundle: .module), isEnabled: isMCPReadyForCopy) {
                    copyCLINote(mcpPath, note: String(localized: "已拷贝 MCP 路径", bundle: .module))
                }
            }
            Text(mcpPath.isEmpty ? String(localized: "未找到随应用分发的 CanopyMCP 可执行文件", bundle: .module) : mcpPath)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: mcpPath.isEmpty ? .default : .monospaced))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var skillRow: some View {
        let badge: (label: String, color: Color) = isSkillTranslocated
            ? (String(localized: "临时目录", bundle: .module), FluidTheme.ColorPalette.ACCENT)
            : (skillFileURL != nil
                ? (String(localized: "已内置", bundle: .module), FluidTheme.ColorPalette.RUNNING)
                : (String(localized: "缺失", bundle: .module), FluidTheme.ColorPalette.ACCENT))
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("SKILL.md")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                AssistantStatusPill(label: badge.label, color: badge.color)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                if let fileURL = skillFileURL, !isSkillTranslocated {
                    AssistantPillButton(String(localized: "打开目录", bundle: .module)) {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                    AssistantPillButton(String(localized: "拷贝路径", bundle: .module)) {
                        copyCLINote(fileURL.path, note: String(localized: "已拷贝 SKILL.md 路径", bundle: .module))
                    }
                }
            }
            Text(
                isSkillTranslocated
                    ? String(localized: "请先将 CanopyDeck 移入「应用程序」后再安装", bundle: .module)
                    : (skillFileURL.map { PathDisplay.compact($0.path) } ?? String(localized: "当前未从包含内置 SKILL.md 的应用包运行", bundle: .module))
            )
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: (skillFileURL != nil && !isSkillTranslocated) ? .monospaced : .default))
            .foregroundStyle(FluidTheme.Ink.caption)
            .lineLimit(2)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
    }

    private var agentIntegrationCard: some View {
        let canBatchInstall = !pendingDetectedSkillTargets.isEmpty
        return SettingsCard(String(localized: "Agent 集成", bundle: .module)) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                SettingsFootnote(text: String(localized: "Skill 以软链安装，仅移除指向当前应用的链接；MCP 仅写入 Cursor / Gemini 的合法 JSON，Claude / Codex 复制官方命令。", bundle: .module))
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    Spacer(minLength: 0)
                    AssistantPillButton(
                        String(localized: "安装至已检测", bundle: .module),
                        isProminent: canBatchInstall,
                        isEnabled: canBatchInstall
                    ) {
                        installDetectedSkills()
                    }
                    AssistantPillButton(String(localized: "刷新", bundle: .module)) {
                        refreshState(probeShell: true)
                    }
                }
            }
            if let agentNote {
                AssistantNoteBanner(text: agentNote.text, isFailure: agentNote.isFailure)
            }
            ForEach(agentSnapshots) { snapshot in
                if snapshot.id != agentSnapshots.first?.id {
                    SettingsDivider()
                }
                agentRow(snapshot)
            }
        }
    }

    private func agentRow(_ snapshot: AssistantAgentSnapshot) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text(snapshot.displayName)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.primary)
                if snapshot.detected {
                    AssistantStatusPill(
                        label: String(localized: "已检测到", bundle: .module),
                        color: FluidTheme.ColorPalette.RUNNING
                    )
                }
                Spacer(minLength: 0)
            }
            agentSkillSubRow(snapshot)
            agentMCPSubRow(snapshot)
        }
    }

    private func agentSkillSubRow(_ snapshot: AssistantAgentSnapshot) -> some View {
        let badge = skillBadge(snapshot.skillStatus)
        let revealURL = existingRevealURL(for: snapshot.skillLinkURL)
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("Skill")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                    .frame(width: FluidTheme.Panel.FIGURE_PERCENT_WIDTH, alignment: .leading)
                AssistantStatusPill(label: badge.label, color: badge.color)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                if snapshot.skillStatus == .notInstalled {
                    AssistantPillButton(String(localized: "安装", bundle: .module)) {
                        installSkill(snapshot.id)
                    }
                } else if snapshot.skillStatus == .dangling {
                    AssistantPillButton(String(localized: "修复", bundle: .module)) {
                        installSkill(snapshot.id)
                    }
                } else if snapshot.skillStatus == .installed {
                    AssistantPillButton(String(localized: "卸载", bundle: .module)) {
                        uninstallSkill(snapshot.id)
                    }
                }
                if let revealURL {
                    AssistantPillButton(String(localized: "打开目录", bundle: .module)) {
                        NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                    }
                }
            }
            Text(PathDisplay.compact(snapshot.skillLinkURL.path))
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: .monospaced))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, FluidTheme.Panel.FIGURE_PERCENT_WIDTH + FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                .textSelection(.enabled)
        }
    }

    private func agentMCPSubRow(_ snapshot: AssistantAgentSnapshot) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("MCP")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                    .frame(width: FluidTheme.Panel.FIGURE_PERCENT_WIDTH, alignment: .leading)
                switch snapshot.mcpMode {
                case .jsonConfig:
                    let badge = mcpBadge(snapshot.mcpStatus)
                    AssistantStatusPill(label: badge.label, color: badge.color)
                    Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                    if snapshot.mcpStatus == .notConfigured {
                        AssistantPillButton(String(localized: "安装", bundle: .module)) {
                            installMCP(snapshot.id)
                        }
                    } else if snapshot.mcpStatus == .configured {
                        AssistantPillButton(String(localized: "卸载", bundle: .module)) {
                            uninstallMCP(snapshot.id)
                        }
                    }
                    if let configURL = snapshot.mcpConfigURL,
                       let revealURL = existingRevealURL(for: configURL) {
                        AssistantPillButton(String(localized: "打开目录", bundle: .module)) {
                            NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                        }
                    }
                    AssistantPillButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
                        copyMCPConfig(scope: .agents)
                    }
                case .cliCommand:
                    if snapshot.mcpStatus == .missingExecutable || snapshot.mcpStatus == .appTranslocated {
                        let badge = mcpBadge(snapshot.mcpStatus)
                        AssistantStatusPill(label: badge.label, color: badge.color)
                    } else {
                        Text(cliMCPHint(snapshot.id))
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                            .lineLimit(1)
                    }
                    Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                    if let command = AssistantAgentIntegration.mcpAddCommand(for: snapshot.id, mcpPath: mcpPath) {
                        AssistantPillButton(String(localized: "拷贝命令", bundle: .module), isEnabled: isMCPReadyForCopy) {
                            copyAgentNote(
                                command,
                                note: String(localized: "已拷贝 \(snapshot.displayName) MCP 添加命令", bundle: .module)
                            )
                        }
                    }
                    if snapshot.id == .codex {
                        AssistantPillButton(String(localized: "拷贝 TOML", bundle: .module), isEnabled: isMCPReadyForCopy) {
                            copyAgentNote(
                                AssistantAgentIntegration.codexTOMLSnippet(mcpPath: mcpPath),
                                note: String(localized: "已拷贝 Codex TOML 配置", bundle: .module)
                            )
                        }
                    } else if snapshot.id == .claude {
                        AssistantPillButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
                            copyMCPConfig(scope: .agents)
                        }
                    }
                case .copyJSON:
                    if snapshot.mcpStatus == .missingExecutable || snapshot.mcpStatus == .appTranslocated {
                        let badge = mcpBadge(snapshot.mcpStatus)
                        AssistantStatusPill(label: badge.label, color: badge.color)
                    } else {
                        Text(String(localized: "标准 mcpServers JSON", bundle: .module))
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                            .lineLimit(1)
                    }
                    Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                    AssistantPillButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
                        copyMCPConfig(scope: .agents)
                    }
                }
            }
            if let detail = mcpRowDetail(snapshot) {
                Text(detail.text)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: detail.isMonospaced ? .monospaced : .default))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .padding(.leading, FluidTheme.Panel.FIGURE_PERCENT_WIDTH + FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                    .textSelection(.enabled)
            }
        }
    }

    private func mcpRowDetail(_ snapshot: AssistantAgentSnapshot) -> (text: String, isMonospaced: Bool)? {
        let pathSuffix = snapshot.mcpConfigURL.map { " (\(PathDisplay.compact($0.path)))" } ?? ""
        switch snapshot.mcpStatus {
        case .appTranslocated:
            return (String(localized: "请先将 CanopyDeck 移入「应用程序」后再安装", bundle: .module), false)
        case .missingExecutable:
            return (String(localized: "未找到随应用分发的 CanopyMCP 可执行文件", bundle: .module), false)
        case .conflict:
            return (String(localized: "存在其他或含自定义参数（args/env/disabled）的 canopydeck 条目，未自动覆盖", bundle: .module) + pathSuffix, false)
        case .invalidConfig:
            return (String(localized: "配置文件不是合法 JSON（或含注释/过大/无权限），请检查后重试", bundle: .module) + pathSuffix, false)
        case .symlinkedConfig:
            return (String(localized: "配置文件是软链（如 dotfiles 托管），请手动合并 JSON", bundle: .module) + pathSuffix, false)
        case .notConfigured, .configured:
            return snapshot.mcpConfigURL.map { (PathDisplay.compact($0.path), true) }
        case .copyCommand, .copyJSON:
            return nil
        }
    }

    private var commandPermissionsCard: some View {
        SettingsCard(String(localized: "开放命令权限", bundle: .module)) {
            SettingsFootnote(text: String(localized: "同时控制 canopy CLI 与 CanopyMCP 可见并可执行的命令。关闭不影响菜单栏面板和快捷键；工具页停用的工具不会出现。", bundle: .module))
            if groups.isEmpty {
                SettingsFootnote(text: String(localized: "没有可以交给助手的命令", bundle: .module))
            } else {
                ForEach(groups, id: \.plugin.id) { group in
                    SettingsInsetLabel(group.plugin.displayName)
                    ForEach(group.commands) { command in
                        let missingPrereqs = !kernel.arePrerequisitesAllowed(for: command.id, settings: settingsStore.settings)
                        let hint = assistantCommandHint(command, missingPrereqs: missingPrereqs)
                        SettingsRow(
                            command.title,
                            hint: hint
                        ) {
                            Toggle("", isOn: agentBinding(command))
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }
                }
            }
        }
    }

    private enum NoteScope {
        case cli
        case agents
    }

    private func refreshState(probeShell: Bool = false) {
        cliStatus = AssistantCLILinker.status(cliPath: cliPath)
        localBinOnPATH = AssistantCLILinker.isLocalBinOnPATH(additionalPATH: probedLoginPATH)
        bundledSkillDir = AssistantCLILinker.resolveBundledSkillDirectory()
        agentSnapshots = AssistantAgentIntegration.snapshots(mcpPath: mcpPath, bundledSkillDir: bundledSkillDir)
        if probeShell {
            probeGeneration += 1
            let generation = probeGeneration
            Task { @MainActor in
                let probed = await Task.detached(priority: .utility) {
                    AssistantCLILinker.probeLoginShellPATH()
                }.value
                // 忽略已过期探测，且瞬态 nil 不覆盖此前已成功探测到的登录 PATH。
                guard generation == probeGeneration, let probed else { return }
                probedLoginPATH = probed
                localBinOnPATH = AssistantCLILinker.isLocalBinOnPATH(additionalPATH: probed)
            }
        }
    }

    private func cliMCPHint(_ agent: AssistantAgentID) -> String {
        switch agent {
        case .claude:
            return String(localized: "推荐用 claude mcp add 写入", bundle: .module)
        case .codex:
            return String(localized: "推荐用 codex mcp add 或 TOML 写入", bundle: .module)
        case .universal, .cursor, .gemini:
            return ""
        }
    }

    private func cliBadge(_ status: AssistantCLILinker.LinkStatus) -> (label: String, color: Color) {
        switch status {
        case .linked:
            return (String(localized: "已链接", bundle: .module), FluidTheme.ColorPalette.RUNNING)
        case .dangling:
            return (String(localized: "失效", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .conflict:
            return (String(localized: "冲突", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .missingExecutable:
            return (String(localized: "缺失", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .appTranslocated:
            return (String(localized: "临时目录", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .notLinked:
            return (String(localized: "未链接", bundle: .module), FluidTheme.Ink.caption)
        }
    }

    private func skillBadge(_ status: AssistantSkillStatus) -> (label: String, color: Color) {
        switch status {
        case .installed:
            return (String(localized: "已安装", bundle: .module), FluidTheme.ColorPalette.RUNNING)
        case .dangling:
            return (String(localized: "失效", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .conflict:
            return (String(localized: "冲突", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .appTranslocated:
            return (String(localized: "临时目录", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .unavailable:
            return (String(localized: "不可用", bundle: .module), FluidTheme.Ink.caption)
        case .notInstalled:
            return (String(localized: "未安装", bundle: .module), FluidTheme.Ink.caption)
        }
    }

    private func mcpBadge(_ status: AssistantMCPStatus) -> (label: String, color: Color) {
        switch status {
        case .configured:
            return (String(localized: "已配置", bundle: .module), FluidTheme.ColorPalette.RUNNING)
        case .conflict:
            return (String(localized: "冲突", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .invalidConfig:
            return (String(localized: "配置异常", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .symlinkedConfig:
            return (String(localized: "软链只读", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .missingExecutable:
            return (String(localized: "缺失", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .appTranslocated:
            return (String(localized: "临时目录", bundle: .module), FluidTheme.ColorPalette.ACCENT)
        case .notConfigured:
            return (String(localized: "未配置", bundle: .module), FluidTheme.Ink.caption)
        case .copyCommand, .copyJSON:
            return (String(localized: "手动配置", bundle: .module), FluidTheme.Ink.caption)
        }
    }

    /// 优先选中链接或文件本身（含悬空软链）；不存在时退回已存在的父目录。
    private func existingRevealURL(for url: URL) -> URL? {
        if (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil {
            return url
        }
        let parent = url.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: parent.path) {
            return parent
        }
        return nil
    }

    private func assistantCommandHint(_ command: CommandContribution, missingPrereqs: Bool) -> String? {
        if command.requiresExplicitAssistantOptIn {
            return String(localized: "默认关闭，开启后允许本机助手调用", bundle: .module)
        }
        if missingPrereqs {
            return String(localized: "需同时开启前置命令（启动或复用服务、停止服务）才会对本机助手生效", bundle: .module)
        }
        return nil
    }

    private func copyCLINote(_ value: String, note: String) {
        PasteboardHelper.copy(value)
        cliNote = (note, false)
    }

    private func copyAgentNote(_ value: String, note: String) {
        PasteboardHelper.copy(value)
        agentNote = (note, false)
    }

    private func copyMCPConfig(scope: NoteScope) {
        guard isMCPReadyForCopy, let text = AssistantCLILinker.mcpConfigJSON(mcpPath: mcpPath) else {
            let note = (String(localized: "生成 MCP 配置失败", bundle: .module), true)
            switch scope {
            case .cli: cliNote = note
            case .agents: agentNote = note
            }
            return
        }
        switch scope {
        case .cli:
            copyCLINote(text, note: String(localized: "已拷贝 MCP JSON 配置", bundle: .module))
        case .agents:
            copyAgentNote(text, note: String(localized: "已拷贝 MCP JSON 配置", bundle: .module))
        }
    }

    private func linkCLI() {
        switch AssistantCLILinker.linkCLI(cliPath: cliPath) {
        case .success(let outcome):
            switch outcome {
            case .created, .alreadyLinked:
                cliNote = (String(localized: "已链接至 ~/.local/bin/canopy", bundle: .module), false)
            case .repairedDangling:
                cliNote = (String(localized: "已修复失效软链并链接至 ~/.local/bin/canopy", bundle: .module), false)
            }
        case .failure(let error):
            cliNote = (error.localizedDescription, true)
        }
        refreshState()
    }

    private func unlinkCLI() {
        switch AssistantCLILinker.uninstallCLI(cliPath: cliPath) {
        case .success:
            cliNote = (String(localized: "已卸载 ~/.local/bin/canopy", bundle: .module), false)
        case .failure(let error):
            cliNote = (error.localizedDescription, true)
        }
        refreshState()
    }

    private func installDetectedSkills() {
        let targets = pendingDetectedSkillTargets
        guard !targets.isEmpty else { return }
        var okCount = 0
        var failures: [String] = []
        for target in targets {
            switch AssistantAgentIntegration.installSkill(for: target.id, bundledSkillDir: bundledSkillDir) {
            case .success:
                okCount += 1
            case .failure(let error):
                failures.append(String(localized: "\(target.displayName): \(error.localizedDescription)", bundle: .module))
            }
        }
        if failures.isEmpty {
            agentNote = (String(localized: "已安装或确认 \(okCount) 个已检测 Agent 的 Skill", bundle: .module), false)
        } else {
            let joined = failures.joined(separator: String(localized: "; ", bundle: .module))
            agentNote = (String(localized: "成功 \(okCount) 个，失败 \(failures.count) 个：\(joined)", bundle: .module), true)
        }
        refreshState()
    }

    private func installSkill(_ agent: AssistantAgentID) {
        switch AssistantAgentIntegration.installSkill(for: agent, bundledSkillDir: bundledSkillDir) {
        case .success(let message):
            agentNote = (message, false)
        case .failure(let error):
            agentNote = (error.localizedDescription, true)
        }
        refreshState()
    }

    private func uninstallSkill(_ agent: AssistantAgentID) {
        switch AssistantAgentIntegration.uninstallSkill(for: agent, bundledSkillDir: bundledSkillDir) {
        case .success(let message):
            agentNote = (message, false)
        case .failure(let error):
            agentNote = (error.localizedDescription, true)
        }
        refreshState()
    }

    private func installMCP(_ agent: AssistantAgentID) {
        switch AssistantAgentIntegration.installJSONMCP(for: agent, mcpPath: mcpPath) {
        case .success(let message):
            agentNote = (message, false)
        case .failure(let error):
            agentNote = (error.localizedDescription, true)
        }
        refreshState()
    }

    private func uninstallMCP(_ agent: AssistantAgentID) {
        switch AssistantAgentIntegration.uninstallJSONMCP(for: agent, mcpPath: mcpPath) {
        case .success(let message):
            agentNote = (message, false)
        case .failure(let error):
            agentNote = (error.localizedDescription, true)
        }
        refreshState()
    }

    private func agentBinding(_ command: CommandContribution) -> Binding<Bool> {
        Binding(
            get: { kernel.isCommandAllowedForAssistant(command, settings: settingsStore.settings) },
            set: { visible in
                settingsStore.update { settings in
                    if command.requiresExplicitAssistantOptIn {
                        if visible {
                            settings.assistantAllowedCommandIDs.insert(command.id)
                        } else {
                            settings.assistantAllowedCommandIDs.remove(command.id)
                        }
                    } else {
                        if visible {
                            settings.assistantHiddenCommandIDs.remove(command.id)
                        } else {
                            settings.assistantHiddenCommandIDs.insert(command.id)
                        }
                    }
                }
            }
        )
    }
}

/// 助手页紧凑状态圆点徽章。
private struct AssistantStatusPill: View {
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
            Circle()
                .fill(color)
                .frame(
                    width: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE,
                    height: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE
                )
            Text(label)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// 助手页带轻背景胶囊的操作按钮，提升多操作并行时的可点击辨识度。
private struct AssistantPillButton: View {
    let title: String
    let isProminent: Bool
    let isEnabled: Bool
    let action: () -> Void

    init(
        _ title: String,
        isProminent: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isProminent = isProminent
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundStyle(
                    !isEnabled
                        ? FluidTheme.Ink.disabled
                        : (isProminent ? FluidTheme.ColorPalette.ON_ACCENT : FluidTheme.Ink.primary)
                )
                .lineLimit(1)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING)
                .background(
                    Capsule()
                        .fill(isProminent && isEnabled ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Surface.action)
                )
                .contentShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(PressButtonStyle())
        .disabled(!isEnabled)
    }
}

/// 助手页就地操作反馈条（错误可选择文本便于复制排查）。
private struct AssistantNoteBanner: View {
    let text: String
    let isFailure: Bool

    var body: some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundStyle(isFailure ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.secondary)
            .textSelection(.enabled)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                    .fill(FluidTheme.Surface.switchWell)
            )
    }
}

@MainActor
private struct SettingsSystemForm: View {
    var languageDraft: SettingsLanguageDraft
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    var permissionManager = PermissionManager.shared
    var updateCenter = ShellUpdateCenter.shared
    @State private var isResetArmed = false

    private var services: [any CanopyPlugin] {
        kernel.plugins.filter(\.isService)
    }

    var body: some View {
        SettingsPage {
            SettingsCard(String(localized: "系统权限", bundle: .module)) {
                ForEach(PermissionType.presentedInSettings, id: \.id) { type in
                    SettingsRow(type.displayName, hint: type.explanation) {
                        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                            Text(permissionManager.isGranted(type) ? String(localized: "已授权", bundle: .module) : String(localized: "未授权", bundle: .module))
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundStyle(FluidTheme.Ink.caption)
                            if !permissionManager.isGranted(type) {
                                SettingsActionButton(String(localized: "申请授权", bundle: .module)) {
                                    permissionManager.request(type)
                                }
                            }
                            SettingsActionButton(String(localized: "系统设置", bundle: .module)) {
                                PermissionManager.openSystemSettings(for: type)
                            }
                        }
                    }
                }
            }
            if !services.isEmpty {
                SettingsCard(String(localized: "服务", bundle: .module)) {
                    SettingsFootnote(text: String(localized: "给别的工具提供能力。关掉后，依赖它的工具会一起停。", bundle: .module))
                    ForEach(services, id: \.id) { service in
                        SettingsRow(service.displayName) {
                            Toggle("", isOn: serviceEnabled(service.id))
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }
                }
            }
            SettingsCard(String(localized: "关于", bundle: .module)) {
                SettingsRow(String(localized: "版本", bundle: .module)) {
                    Text(AppVersion.fullDescription)
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.caption)
                }
                if updateCenter.isAvailable {
                    SettingsRow(String(localized: "更新", bundle: .module)) {
                        SettingsActionButton(String(localized: "检查更新…", bundle: .module)) {
                            updateCenter.check()
                        }
                    }
                    SettingsRow(String(localized: "自动检查更新", bundle: .module)) {
                        Toggle("", isOn: Binding(
                            get: { updateCenter.automaticallyChecks },
                            set: { updateCenter.setAutomaticChecks($0) }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }
                }
                SettingsRow(String(localized: "权限引导", bundle: .module)) {
                    SettingsActionButton(String(localized: "重新查看", bundle: .module)) {
                        PermissionOnboardingSession.shared.replaying = true
                    }
                }
                SettingsRow(String(localized: "恢复默认设置", bundle: .module)) {
                    SettingsActionButton(isResetArmed ? String(localized: "确认恢复", bundle: .module) : String(localized: "恢复", bundle: .module), isProminent: isResetArmed) {
                        performResetToggle()
                    }
                }
                if languageDraft.needsRelaunch {
                    SettingsFootnote(text: String(localized: "语言跟打开这扇窗口时不一样。到「通用」点「重启 Canopy」才会换上。直接关窗会回到当时的语言。", bundle: .module))
                }
            }
        }
        .task(id: isResetArmed) {
            guard isResetArmed else { return }
            try? await Task.sleep(for: .seconds(RESET_CONFIRMATION_WINDOW_SECONDS))
            isResetArmed = false
        }
    }

    private func performResetToggle() {
        guard isResetArmed else {
            isResetArmed = true
            return
        }
        isResetArmed = false
        settingsStore.resetToDefaults()
        LoginItemManager.applyCurrentSetting()
        AppActivation.apply()
        AppPresentation.applyAfterRestoreDefaults()
        languageDraft.syncSelectionFromStore()
    }

    private func serviceEnabled(_ id: String) -> Binding<Bool> {
        Binding(
            get: { kernel.isEnabled(id) },
            set: { kernel.setEnabled($0, id: id) }
        )
    }
}

/// 工具卡片行。没有偏好或快捷键时只留启用开关。
@MainActor
private struct PluginSettingsCard: View {
    var plugin: any CanopyPlugin
    var isExpanded: Bool
    var toggleExpanded: () -> Void
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var shortcutErrors: [String: String] = [:]

    private static let openShortcutErrorKey = "plugin-open"
    private static let servicesPluginID = "com.canopydeck.plugin.services"

    private var pluginID: String { plugin.id }

    private var isServicesPlugin: Bool { pluginID == Self.servicesPluginID }

    private var page: PluginPreferencePage? {
        kernel.preferencePages.first { $0.pluginID == pluginID }
    }

    private var commands: [CommandContribution] {
        kernel.commands.filter { $0.ownerID == pluginID && $0.listed && !$0.requiresParameters }
    }

    private var isPluginEnabled: Bool {
        kernel.isEnabled(pluginID)
    }

    private var blockedServiceName: String? {
        let missing = plugin.serviceDependencies.first { serviceID in
            !kernel.isEnabled(serviceID) || !kernel.plugins.contains { $0.id == serviceID }
        }
        guard let missing else { return nil }
        return kernel.plugins.first { $0.id == missing }?.displayName ?? missing
    }

    private var hasDetails: Bool {
        isServicesPlugin || page != nil || !commands.isEmpty
    }

    private var showsOpenShortcut: Bool {
        page != nil || !commands.isEmpty
    }

    private var openShortcut: String {
        settingsStore.settings.pluginOpenShortcuts[pluginID] ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            header
            if let blockedServiceName {
                SettingsFootnote(text: String(localized: "依赖的服务「\(blockedServiceName)」已关闭，现在不运行。开关仍是启用偏好：可以关掉，不能在服务关闭时打开。", bundle: .module))
            }
            if isExpanded, hasDetails {
                details
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if hasDetails {
                Button(action: toggleExpanded) {
                    headerLabel
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
            } else {
                headerLabel
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            }
            if showsOrderControls {
                orderControls
            }
            Toggle("", isOn: enabledBinding)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!PluginEnableSwitch.allowsToggle(
                    preferenceEnabled: isPluginEnabled,
                    serviceBlocked: blockedServiceName != nil
                ))
        }
    }

    private var showsOrderControls: Bool {
        kernel.canMovePlugin(pluginID, earlier: true) || kernel.canMovePlugin(pluginID, earlier: false)
    }

    private var orderControls: some View {
        HStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            orderButton(systemName: "chevron.up", label: String(localized: "上移", bundle: .module), earlier: true)
            orderButton(systemName: "chevron.down", label: String(localized: "下移", bundle: .module), earlier: false)
        }
    }

    private func orderButton(systemName: String, label: String, earlier: Bool) -> some View {
        let enabled = kernel.canMovePlugin(pluginID, earlier: earlier)
        return Button {
            kernel.movePlugin(pluginID, earlier: earlier)
        } label: {
            Image(systemName: systemName)
                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                .foregroundStyle(enabled ? FluidTheme.Ink.secondary : FluidTheme.Ink.disabled)
                .frame(width: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE + FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private var headerLabel: some View {
        HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if hasDetails {
                Image(systemName: "chevron.right")
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE)
            }
            Text(plugin.displayName)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.primary)
        }
    }

    @ViewBuilder
    private var details: some View {
        if isServicesPlugin {
            serviceDirectoriesSection
        }
        if let page {
            SettingsInsetLabel(String(localized: "偏好", bundle: .module))
            ForEach(page.fields) { field in
                fieldRow(field)
                    .disabled(!isPluginEnabled)
            }
            if !isPluginEnabled {
                SettingsFootnote(text: String(localized: "已停用。打开开关后，下面的设置才会生效。", bundle: .module))
            }
        }
        if showsOpenShortcut {
            SettingsInsetLabel(String(localized: "快捷键", bundle: .module))
            SettingsFootnote(text: String(localized: "「打开」和「打开页面」会打开菜单栏面板并切到这个工具。「直接执行」只做那一件事。「关闭」是不用这个快捷键，「默认」改回工具原来的按键。", bundle: .module))
            SettingsRow(String(localized: "打开", bundle: .module), hint: String(localized: "只展开这个工具的页面", bundle: .module)) {
                shortcutControls(
                    shortcut: openShortcut,
                    errorKey: Self.openShortcutErrorKey,
                    onCommit: commitOpenShortcut,
                    onClear: { setOpenShortcut("") },
                    onReset: { setOpenShortcut(nil) }
                )
            }
        }
        if !commands.isEmpty {
            ForEach(commands) { command in
                SettingsRow(command.title, hint: command.showsPage ? String(localized: "打开页面", bundle: .module) : String(localized: "直接执行", bundle: .module)) {
                    shortcutControls(
                        shortcut: kernel.effectiveShortcut(for: command) ?? "",
                        errorKey: command.id,
                        onCommit: { commitShortcut($0, command: command) },
                        onClear: { setOverride("", command: command) },
                        onReset: { setOverride(nil, command: command) }
                    )
                }
            }
        }
    }

    private func shortcutControls(
        shortcut: String,
        errorKey: String,
        onCommit: @escaping (String) -> Void,
        onClear: @escaping () -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .trailing, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                ShortcutCaptureControl(shortcut: shortcut, placeholder: String(localized: "无", bundle: .module)) { raw in
                    onCommit(raw)
                }
                SettingsActionButton(String(localized: "关闭", bundle: .module)) {
                    shortcutErrors[errorKey] = nil
                    onClear()
                }
                SettingsActionButton(String(localized: "默认", bundle: .module)) {
                    shortcutErrors[errorKey] = nil
                    onReset()
                }
            }
            if let error = shortcutErrors[errorKey] {
                Text(error)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.red)
            }
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: {
                PluginEnableSwitch.showsOn(
                    preferenceEnabled: kernel.isEnabled(pluginID),
                    serviceBlocked: blockedServiceName != nil
                )
            },
            set: { kernel.setEnabled($0, id: pluginID) }
        )
    }

    private func commitOpenShortcut(_ raw: String) {
        if let conflict = kernel.shortcutConflict(raw: raw, ignoringPluginOpenID: pluginID) {
            shortcutErrors[Self.openShortcutErrorKey] = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutErrors[Self.openShortcutErrorKey] = nil
        setOpenShortcut(raw)
    }

    private func setOpenShortcut(_ raw: String?) {
        settingsStore.update { settings in
            if let raw {
                settings.pluginOpenShortcuts[pluginID] = raw
            } else {
                settings.pluginOpenShortcuts.removeValue(forKey: pluginID)
            }
        }
    }

    private func commitShortcut(_ raw: String, command: CommandContribution) {
        if let conflict = kernel.shortcutConflict(raw: raw, ignoringCommandID: command.id) {
            shortcutErrors[command.id] = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutErrors[command.id] = nil
        setOverride(raw, command: command)
    }

    private func setOverride(_ raw: String?, command: CommandContribution) {
        let key = UserSettings.commandShortcutKey(pluginID: command.ownerID, commandID: command.id)
        settingsStore.update { settings in
            if let raw {
                settings.commandShortcutOverrides[key] = raw
            } else {
                settings.commandShortcutOverrides.removeValue(forKey: key)
            }
        }
    }

    @ViewBuilder
    private var serviceDirectoriesSection: some View {
        let directories = settingsStore.settings.serviceScanDirectories
        SettingsInsetLabel(String(localized: "扫描目录", bundle: .module))
        SettingsFootnote(text: String(localized: "默认不自动扫描任何目录。添加后自动识别 package.json、Workspace 与包管理器。", bundle: .module))
        if directories.isEmpty {
            SettingsRow(String(localized: "尚未添加目录", bundle: .module)) {
                SettingsActionButton(String(localized: "添加目录…", bundle: .module), isProminent: true) {
                    ServiceDirectoryPicker.chooseDirectoryAsync { path in
                        if let path {
                            ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                        }
                    }
                }
            }
        } else {
            ForEach(directories, id: \.self) { directory in
                SettingsRow(directory) {
                    SettingsActionButton(String(localized: "移除", bundle: .module)) {
                        ServiceDirectoryPicker.removeDirectory(directory, from: settingsStore)
                    }
                }
            }
            SettingsRow("") {
                SettingsActionButton(String(localized: "添加目录…", bundle: .module)) {
                    ServiceDirectoryPicker.chooseDirectoryAsync { path in
                        if let path {
                            ServiceDirectoryPicker.addDirectory(path, to: settingsStore)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: PluginPreferenceField) -> some View {
        switch field {
        case .toggle(let id, let label, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Toggle("", isOn: boolBinding(fieldID: id, defaultValue: defaultValue))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!isPluginEnabled)
            }
        case .stepper(let id, let label, let min, let max, let step, let defaultValue):
            let binding = numberBinding(fieldID: id, defaultValue: defaultValue)
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Stepper(value: binding, in: min...max, step: step) {
                    Text(numberText(binding.wrappedValue))
                        .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                        .foregroundStyle(FluidTheme.Ink.caption)
                }
                .disabled(!isPluginEnabled)
            }
        case .text(let id, let label, let placeholder, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                TextField("", text: textBinding(fieldID: id, defaultValue: defaultValue), prompt: Text(placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
                    .disabled(!isPluginEnabled)
            }
        case .secure(let id, let label, let placeholder):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                SecureField("", text: secureBinding(fieldID: id), prompt: Text(placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
                    .disabled(!isPluginEnabled)
            }
        case .picker(let id, let label, let options, let defaultValue):
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Picker("", selection: selectionBinding(fieldID: id, options: options, defaultValue: defaultValue)) {
                    ForEach(options) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .labelsHidden()
                .disabled(!isPluginEnabled)
            }
        }
    }

    private func storedValue(_ fieldID: String) -> PluginPreferenceValue? {
        settingsStore.pluginPreferences(for: pluginID)[fieldID]
    }

    private func boolBinding(fieldID: String, defaultValue: Bool) -> Binding<Bool> {
        Binding(
            get: {
                if case .bool(let value) = storedValue(fieldID) { return value }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .bool($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func numberBinding(fieldID: String, defaultValue: Double) -> Binding<Double> {
        Binding(
            get: {
                if case .number(let value) = storedValue(fieldID) { return value }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .number($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func textBinding(fieldID: String, defaultValue: String) -> Binding<String> {
        Binding(
            get: {
                if case .text(let value) = storedValue(fieldID) { return value }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .text($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func secureBinding(fieldID: String) -> Binding<String> {
        Binding(
            get: {
                if case .secure(let value) = storedValue(fieldID) { return value }
                return ""
            },
            set: { settingsStore.setPluginPreference(value: .secure($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func selectionBinding(
        fieldID: String,
        options: [PluginPreferenceOption],
        defaultValue: String
    ) -> Binding<String> {
        Binding(
            get: {
                if case .selection(let value) = storedValue(fieldID),
                   options.contains(where: { $0.value == value }) {
                    return value
                }
                return defaultValue
            },
            set: { settingsStore.setPluginPreference(value: .selection($0), forPluginID: pluginID, fieldID: fieldID) }
        )
    }

    private func numberText(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(value)
    }
}

/// 标题藏起来之后，交通灯那一条仍占的高度。内容从它下面开始。
private struct WindowTitlebarProbe: NSViewRepresentable {
    @Binding var inset: CGFloat

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.onInset = { value in
            guard inset != value else { return }
            inset = value
        }
        return view
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.onInset = { value in
            guard inset != value else { return }
            inset = value
        }
    }

    final class Probe: NSView {
        var onInset: ((CGFloat) -> Void)?
        private var last: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            publish()
        }

        override func layout() {
            super.layout()
            publish()
        }

        private func publish() {
            guard let window else { return }
            let band = window.frame.height - window.contentLayoutRect.height
            guard last != band else { return }
            last = band
            let report = onInset
            DispatchQueue.main.async {
                report?(band)
            }
        }
    }
}
