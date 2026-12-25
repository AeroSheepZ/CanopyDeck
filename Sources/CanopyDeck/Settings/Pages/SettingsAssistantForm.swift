import AppKit
import SwiftUI
import CanopyDeckKit

/// 助手页：CLI / Skill 安装状态、主流 Agent 集成及可调用命令权限控制。
@MainActor
struct SettingsAssistantForm: View {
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
            ("canopy services ensure <project> <script>", String(localized: "幂等启动或复用开发服务", bundle: .module)),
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
        SettingsPage(title: String(localized: "助手", bundle: .module)) {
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
                SettingsActionButton(String(localized: "刷新", bundle: .module)) {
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
                        SettingsActionButton(String(localized: "拷贝", bundle: .module)) {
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
                    SettingsActionButton(String(localized: "安装", bundle: .module), isProminent: true) {
                        linkCLI()
                    }
                } else if cliStatus == .dangling {
                    SettingsActionButton(String(localized: "修复", bundle: .module), isProminent: true) {
                        linkCLI()
                    }
                } else if cliStatus == .linked {
                    SettingsActionButton(String(localized: "卸载", bundle: .module)) {
                        unlinkCLI()
                    }
                }
                if let revealURL {
                    SettingsActionButton(String(localized: "打开目录", bundle: .module)) {
                        NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                    }
                }
                SettingsActionButton(String(localized: "拷贝路径", bundle: .module), isEnabled: isCLIReadyForCopy) {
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
            SettingsActionButton(String(localized: "拷贝 export", bundle: .module)) {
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
                SettingsActionButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
                    copyMCPConfig(scope: .cli)
                }
                SettingsActionButton(String(localized: "拷贝路径", bundle: .module), isEnabled: isMCPReadyForCopy) {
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
                    SettingsActionButton(String(localized: "打开目录", bundle: .module)) {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                    SettingsActionButton(String(localized: "拷贝路径", bundle: .module)) {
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
                    SettingsActionButton(
                        String(localized: "安装至已检测", bundle: .module),
                        isProminent: canBatchInstall,
                        isEnabled: canBatchInstall
                    ) {
                        installDetectedSkills()
                    }
                    SettingsActionButton(String(localized: "刷新", bundle: .module)) {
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
                    SettingsActionButton(String(localized: "安装", bundle: .module)) {
                        installSkill(snapshot.id)
                    }
                } else if snapshot.skillStatus == .dangling {
                    SettingsActionButton(String(localized: "修复", bundle: .module)) {
                        installSkill(snapshot.id)
                    }
                } else if snapshot.skillStatus == .installed {
                    SettingsActionButton(String(localized: "卸载", bundle: .module)) {
                        uninstallSkill(snapshot.id)
                    }
                }
                if let revealURL {
                    SettingsActionButton(String(localized: "打开目录", bundle: .module)) {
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
                        SettingsActionButton(String(localized: "安装", bundle: .module)) {
                            installMCP(snapshot.id)
                        }
                    } else if snapshot.mcpStatus == .configured {
                        SettingsActionButton(String(localized: "卸载", bundle: .module)) {
                            uninstallMCP(snapshot.id)
                        }
                    }
                    if let configURL = snapshot.mcpConfigURL,
                       let revealURL = existingRevealURL(for: configURL) {
                        SettingsActionButton(String(localized: "打开目录", bundle: .module)) {
                            NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                        }
                    }
                    SettingsActionButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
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
                        SettingsActionButton(String(localized: "拷贝命令", bundle: .module), isEnabled: isMCPReadyForCopy) {
                            copyAgentNote(
                                command,
                                note: String(localized: "已拷贝 \(snapshot.displayName) MCP 添加命令", bundle: .module)
                            )
                        }
                    }
                    if snapshot.id == .codex {
                        SettingsActionButton(String(localized: "拷贝 TOML", bundle: .module), isEnabled: isMCPReadyForCopy) {
                            copyAgentNote(
                                AssistantAgentIntegration.codexTOMLSnippet(mcpPath: mcpPath),
                                note: String(localized: "已拷贝 Codex TOML 配置", bundle: .module)
                            )
                        }
                    } else if snapshot.id == .claude {
                        SettingsActionButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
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
                    SettingsActionButton(String(localized: "拷贝 JSON", bundle: .module), isEnabled: isMCPReadyForCopy) {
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
                            hint: hint,
                            showsDivider: command.id != group.commands.last?.id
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
