import AppKit
import SwiftUI
import CanopyDeckKit

/// 独立设置窗口的尺寸。跟岛内面板的画幅无关。
enum SettingsWindowMetrics {
    static let WIDTH: CGFloat = 760
    static let HEIGHT: CGFloat = 520
    static let MIN_WIDTH: CGFloat = 640
    static let MIN_HEIGHT: CGFloat = 420
    static let SIDEBAR_IDEAL: CGFloat = 180
}

/// 设置窗口自己的侧栏项。插件的字段和快捷键不另开页，画在插件页里该插件下面。
private enum SettingsWindowPane: Hashable {
    case preferences
    case views
    case plugins
    case assistant
    case system
}

/// 恢复默认的两段式确认窗口时长（秒）。超时未确认自动解除。
private let RESET_CONFIRMATION_WINDOW_SECONDS: TimeInterval = 5.0

/// 菜单栏外壳的设置窗口。侧栏是偏好、视图、插件、助手和系统。
@MainActor
struct SettingsWindowView: View {
    var languageDraft: SettingsLanguageDraft
    var updateCenter = ShellUpdateCenter.shared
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
            sidebarButton(.preferences, title: String(localized: "偏好", bundle: .module), systemImage: "slider.horizontal.3")
            sidebarButton(.views, title: String(localized: "视图", bundle: .module), systemImage: "macwindow")
            sidebarButton(.plugins, title: String(localized: "插件", bundle: .module), systemImage: "puzzlepiece.extension")
            sidebarButton(.assistant, title: String(localized: "助手", bundle: .module), systemImage: "bubble.left.and.bubble.right")
            sidebarButton(.system, title: String(localized: "系统", bundle: .module), systemImage: "gearshape")
            Spacer(minLength: 0)
            if updateCenter.showsButton {
                Rectangle()
                    .fill(FluidTheme.Surface.hairline)
                    .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
                Button {
                    updateCenter.start()
                } label: {
                    sidebarButtonLabel(updateCenter.buttonTitle, systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                        .padding(.vertical, FluidTheme.Panel.CARD_ROW_SPACING)
                        .contentShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
                }
                .buttonStyle(PressButtonStyle())
            }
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
        case .views:
            SettingsViewsForm()
        case .plugins:
            SettingsPluginsForm()
        case .assistant:
            SettingsAssistantForm()
        case .system:
            SettingsSystemForm(languageDraft: languageDraft)
        }
    }
}

/// 跟视图和插件无关的平台偏好。语言只在这一页改，重启也只在这一行。
@MainActor
private struct SettingsPreferencesForm: View {
    var languageDraft: SettingsLanguageDraft
    var settingsStore = SettingsStore.shared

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
            SettingsFootnote(text: String(localized: "打开后，平时不在 Dock 显示。设置窗口打开时会暂时出现，方便使用顶部菜单。", bundle: .module))
        }
    }

    private var languageDraftBinding: Binding<AppLanguagePreference> {
        Binding(
            get: { languageDraft.selection },
            set: { languageDraft.selection = $0 }
        )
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

/// 视图页。命令面板、菜单栏、刘海和外观。召唤在命令面板下，指标选择在菜单栏下。
@MainActor
private struct SettingsViewsForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    var screenManager = ScreenManager.shared
    @State private var shortcutError: String?

    private var metricStatuses: [StatusContribution] {
        kernel.statuses.filter(StatusRole.isIndicator)
    }

    private var isNotchedScreen: Bool {
        let displayID = NSScreen.main?.displayID ?? CGMainDisplayID()
        return NotchPreferenceCatalog.isNotchedScreen(displayID: displayID, screenManager: screenManager)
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

    var body: some View {
        SettingsPage {
            SettingsCard(String(localized: "命令面板", bundle: .module)) {
                settingsToggle(
                    String(localized: "显示命令面板", bundle: .module),
                    hint: String(localized: "关掉后，召唤和菜单栏左键不再打开它。直接执行的快捷键和本机助手仍可用。", bundle: .module),
                    isOn: enabledBinding(ShellID.palette)
                )
                launcherShortcutRow
            }
            SettingsCard(String(localized: "菜单栏", bundle: .module)) {
                settingsToggle(
                    String(localized: "指标", bundle: .module),
                    hint: String(localized: "不关掉菜单栏图标。关掉后，图标旁不再显示指标。左键仍打开命令面板。右键可以重新启用。", bundle: .module),
                    isOn: enabledBinding(ShellID.menuBar)
                )
                leadingStatusRow
            }
            SettingsCard(String(localized: "刘海", bundle: .module)) {
                settingsToggle(
                    String(localized: "显示刘海", bundle: .module),
                    hint: String(localized: "关掉后，屏幕上不再显示刘海。召唤快捷键仍打开命令面板。", bundle: .module),
                    isOn: enabledBinding(ShellID.notch)
                )
                if !kernel.isEnabled(ShellID.notch) {
                    SettingsFootnote(text: NotchPreferenceCatalog.SHELL_DISABLED_NOTE)
                }
                ForEach(NotchPreferenceCatalog.sections()) { section in
                    SettingsInsetLabel(section.title)
                    ForEach(section.rows) { row in
                        notchRow(row)
                    }
                }
            }
            SettingsCard(String(localized: "外观", bundle: .module)) {
                SettingsRow(
                    String(localized: "界面外观", bundle: .module),
                    hint: String(localized: "命令面板、刘海与设置窗口共用此项。岛中心仍用黑盖住物理刘海。浅色时耳翼是外观色，不再向中心渐变。", bundle: .module)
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
        }
    }

    private var launcherShortcutRow: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            SettingsRow(String(localized: "召唤快捷键", bundle: .module), hint: String(localized: "打开命令面板的搜索。不展开刘海。", bundle: .module)) {
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    ShortcutCaptureControl(shortcut: settingsStore.settings.launcherShortcut) { raw in
                        commitLauncherShortcut(raw)
                    }
                    SettingsActionButton(String(localized: "默认", bundle: .module)) {
                        shortcutError = nil
                        settingsStore.set(\.launcherShortcut, to: UserSettings.DEFAULT_LAUNCHER_SHORTCUT)
                    }
                }
            }
            if let shortcutError {
                Text(shortcutError)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var leadingStatusRow: some View {
        if !metricStatuses.isEmpty {
            SettingsRow(String(localized: "菜单栏图标和左耳翼", bundle: .module), hint: String(localized: "没选时用插件顺序里第一条可作指标的状态。刘海开着时，左耳翼显示同一条。", bundle: .module)) {
                Picker("", selection: leadingStatusBinding) {
                    Text("按插件顺序", bundle: .module).tag(String?.none)
                    ForEach(metricStatuses) { status in
                        Text(statusChoiceTitle(status)).tag(Optional(status.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
        }
    }

    private func commitLauncherShortcut(_ raw: String) {
        if let conflict = Kernel.shared.shortcutConflict(raw: raw, ignoringCommandID: nil) {
            shortcutError = String(localized: "已被\(conflict)占用", bundle: .module)
            return
        }
        shortcutError = nil
        settingsStore.set(\.launcherShortcut, to: raw)
    }

    private func enabledBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { kernel.isEnabled(id) },
            set: { kernel.setEnabled($0, id: id) }
        )
    }

    private func settingsToggle(_ label: String, hint: String? = nil, isOn: Binding<Bool>) -> some View {
        SettingsRow(label, hint: hint) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var leadingStatusBinding: Binding<String?> {
        Binding(
            get: {
                guard let id = SettingsStore.shared.settings.leadingStatusID,
                      let status = kernel.statuses.first(where: { $0.id == id }),
                      StatusRole.isIndicator(status) else {
                    return nil
                }
                return id
            },
            set: {
                SettingsStore.shared.set(\.leadingStatusID, to: $0)
                kernel.alignUnchosenFocus()
            }
        )
    }

    /// 菜单标题只用稳定的名字。短指标会随采样变，写进菜单会把这一行撑来撑去。
    private func statusChoiceTitle(_ status: StatusContribution) -> String {
        let name = kernel.plugins.first { $0.id == status.ownerID }?.displayName ?? status.ownerID
        let siblings = metricStatuses.filter { $0.ownerID == status.ownerID }
        let headline = status.text.replacingOccurrences(of: "\n", with: " ")
        if siblings.count > 1, !headline.isEmpty, headline != name {
            return "\(name) · \(headline)"
        }
        return name
    }

    @ViewBuilder
    private func notchRow(_ row: NotchPreferenceCatalog.Row) -> some View {
        switch row {
        case .toggle(let id, let title, let hint, let keyPath, let enablement):
            let enabled = NotchPreferenceCatalog.isEnabled(enablement, isNotchedScreen: isNotchedScreen)
            let isOn = wingBinding(id: id, keyPath: keyPath)
            SettingsRow(title, hint: hint, isEnabled: enabled) {
                Toggle("", isOn: isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!enabled)
            }
        }
    }

    private func wingBinding(id: String, keyPath: WritableKeyPath<UserSettings, Bool>) -> Binding<Bool> {
        switch id {
        case "showLeadingWingContent":
            return wingSideBinding(isLeading: true)
        case "showTrailingWingContent":
            return wingSideBinding(isLeading: false)
        default:
            return settingsStore.binding(keyPath)
        }
    }

    private func wingSideBinding(isLeading: Bool) -> Binding<Bool> {
        Binding(
            get: {
                NotchPreferenceCatalog.wingSideVisible(isLeading: isLeading, settings: settingsStore.settings)
            },
            set: { visible in
                settingsStore.update { settings in
                    NotchPreferenceCatalog.setWingSide(isLeading: isLeading, visible: visible, settings: &settings)
                }
            }
        )
    }
}

/// 插件页。已安装是顺序、开关和快捷键。发现是公开仓库和按地址安装。
@MainActor
private struct SettingsPluginsForm: View {
    private enum Segment: Hashable {
        case installed
        case discover
    }

    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var segment = Segment.installed
    @State private var expandedPluginID: String?
    @State private var toolActivity = ExternalToolActivity()

    private var tools: [any CanopyPlugin] {
        _ = settingsStore.settings.pluginOrder
        return kernel.orderedPlugins().filter { !$0.isViewport && !$0.isService }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            pluginsSegmentBar
                .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                .padding(.top, FluidTheme.Panel.CARD_PADDING)
                .padding(.bottom, FluidTheme.Panel.NAVIGATION_SPACING)
            ScrollView {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_GAP) {
                    switch segment {
                    case .installed:
                        installedPlugins
                    case .discover:
                        ExternalToolInstallSection(activity: toolActivity)
                    }
                }
                .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
                .padding(.bottom, FluidTheme.Panel.CARD_PADDING)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.clear)
    }

    /// 分段留在滚动外面，列表很长时仍能切回已安装。
    private var pluginsSegmentBar: some View {
        HStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            pluginsSegmentButton(.installed, title: String(localized: "已安装", bundle: .module))
            pluginsSegmentButton(.discover, title: String(localized: "发现", bundle: .module))
            Spacer(minLength: 0)
        }
    }

    private func pluginsSegmentButton(_ segment: Segment, title: String) -> some View {
        let selected = self.segment == segment
        return Button {
            self.segment = segment
        } label: {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? FluidTheme.Ink.primary : FluidTheme.Ink.secondary)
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

    private var installedPlugins: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            SettingsFootnote(text: String(localized: "随应用带上的和从 GitHub 装上的都在这里。排在前面的，在命令面板里也排在前面。菜单栏图标和左耳翼显示哪一条，在「视图」里选。", bundle: .module))
            if tools.isEmpty {
                SettingsFootnote(text: String(localized: "没有插件", bundle: .module))
            } else {
                pluginRows(tools)
            }
            StrandedExternalTools(activity: toolActivity)
        }
    }

    @ViewBuilder
    private func pluginRows(_ plugins: [any CanopyPlugin]) -> some View {
        ForEach(plugins, id: \.id) { plugin in
            if plugin.id != plugins.first?.id {
                SettingsDivider()
            }
            PluginSettingsCard(
                plugin: plugin,
                isExpanded: expandedPluginID == plugin.id,
                activity: toolActivity,
                toggleExpanded: {
                    expandedPluginID = expandedPluginID == plugin.id ? nil : plugin.id
                }
            )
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

/// 同一张插件卡片里的小节名。不另开页面。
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

/// 助手页。现在只放 MCP。命令按插件分组。
@MainActor
private struct SettingsAssistantForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared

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

    var body: some View {
        SettingsPage {
            SettingsCard("MCP") {
                SettingsFootnote(text: String(localized: "本机助手通过 MCP 连接后，只能列出并执行这里打开的命令。关掉只影响助手，不影响命令面板和快捷键。插件页里停用的工具不会出现在这里。", bundle: .module))
                if groups.isEmpty {
                    SettingsFootnote(text: String(localized: "没有可以交给助手的命令", bundle: .module))
                } else {
                    ForEach(groups, id: \.plugin.id) { group in
                        SettingsInsetLabel(group.plugin.displayName)
                        ForEach(group.commands) { command in
                            SettingsRow(command.title) {
                                Toggle("", isOn: agentBinding(command.id))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                            }
                        }
                    }
                }
            }
        }
    }

    private func agentBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !settingsStore.settings.mcpHiddenCommandIDs.contains(id) },
            set: { visible in
                settingsStore.update { settings in
                    if visible {
                        settings.mcpHiddenCommandIDs.remove(id)
                    } else {
                        settings.mcpHiddenCommandIDs.insert(id)
                    }
                }
            }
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
                if AppVersion.isRelease {
                    SettingsRow(String(localized: "更新", bundle: .module)) {
                        updateRowControl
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
                    SettingsFootnote(text: String(localized: "语言跟打开这扇窗口时不一样。到「偏好」点「重启 Canopy」才会换上。直接关窗会回到当时的语言。", bundle: .module))
                }
            }
        }
        .task(id: isResetArmed) {
            guard isResetArmed else { return }
            try? await Task.sleep(for: .seconds(RESET_CONFIRMATION_WINDOW_SECONDS))
            isResetArmed = false
        }
    }

    /// 检查、结果和安装都留在这一行，不往下面插入说明。
    @ViewBuilder
    private var updateRowControl: some View {
        switch updateCenter.phase {
        case .checking:
            SettingsActionButton(String(localized: "正在检查", bundle: .module), systemImage: "arrow.triangle.2.circlepath", spins: true) {}
                .disabled(true)
        case .available, .downloading, .failed:
            SettingsActionButton(updateCenter.buttonTitle) {
                updateCenter.start()
            }
        case .idle:
            switch updateCenter.manualCheck {
            case .none:
                SettingsActionButton(String(localized: "检查更新", bundle: .module)) {
                    updateCenter.check()
                }
            case .current:
                updateStatus(String(localized: "已是最新", bundle: .module), actionTitle: String(localized: "再查一次", bundle: .module))
            case .unavailable:
                updateStatus(String(localized: "暂时无法检查更新", bundle: .module), actionTitle: String(localized: "重试", bundle: .module))
            }
        }
    }

    private func updateStatus(_ text: String, actionTitle: String) -> some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Text(text)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(1)
            SettingsActionButton(actionTitle) {
                updateCenter.check()
            }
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
        // 语言草稿与仓储对齐。跟打开窗口时不一样时，这一行下面说明要到偏好页重启；关窗未重启会滚回 baseline。
        languageDraft.syncSelectionFromStore()
    }

    private func serviceEnabled(_ id: String) -> Binding<Bool> {
        Binding(
            get: { kernel.isEnabled(id) },
            set: { kernel.setEnabled($0, id: id) }
        )
    }
}

/// 分类卡片里的一行。没有自己的字段或快捷键时只留启用开关。
@MainActor
private struct PluginSettingsCard: View {
    var plugin: any CanopyPlugin
    var isExpanded: Bool
    var activity: ExternalToolActivity
    var toggleExpanded: () -> Void
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var shortcutErrors: [String: String] = [:]

    private static let openShortcutErrorKey = "plugin-open"

    private var pluginID: String { plugin.id }

    private var page: PluginPreferencePage? {
        kernel.preferencePages.first { $0.pluginID == pluginID }
    }

    private var commands: [CommandContribution] {
        kernel.commands.filter { $0.ownerID == pluginID && $0.listed }
    }

    private var isPluginEnabled: Bool {
        kernel.isEnabled(pluginID)
    }

    /// 依赖的服务没开着。工具现在不跑，但开关仍表示偏好。
    private var blockedServiceName: String? {
        let missing = plugin.serviceDependencies.first { serviceID in
            !kernel.isEnabled(serviceID) || !kernel.plugins.contains { $0.id == serviceID }
        }
        guard let missing else { return nil }
        return kernel.plugins.first { $0.id == missing }?.displayName ?? missing
    }

    private var hasDetails: Bool {
        page != nil || !commands.isEmpty || installedExternalTool != nil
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

    /// 这条工具行就是这份外部安装。标识被内置插件占用时不挂到那一行上。
    private var installedExternalTool: InstalledExternalTool? {
        guard (plugin as? ExternalToolPlugin)?.isRepositoryInstall == true else { return nil }
        return settingsStore.settings.installedExternalTools.first { $0.id == pluginID }
    }

    private var permissionNote: String {
        guard let tool = installedExternalTool else { return "" }
        if tool.permissions.isEmpty { return String(localized: "没有声明系统权限", bundle: .module) }
        let permissions = tool.permissions
            .map { PermissionType(rawValue: $0)?.displayName ?? $0 }
            .joined(separator: "、")
        return String(localized: "权限：\(permissions)", bundle: .module)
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
            HStack(alignment: .firstTextBaseline, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(plugin.displayName)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                if installedExternalTool != nil {
                    Text("GitHub")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                }
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        if let tool = installedExternalTool {
            SettingsInsetLabel(String(localized: "来源", bundle: .module))
            SettingsRow(
                tool.repository,
                hint: {
                    let shortCommit = String(tool.commit.prefix(InstalledExternalTool.COMMIT_PREFIX_LENGTH))
                    return String(localized: "提交 \(shortCommit)", bundle: .module)
                }()
            ) {
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    SettingsActionButton(activity.updatingID == tool.id ? String(localized: "正在更新", bundle: .module) : String(localized: "更新", bundle: .module)) {
                        activity.update(tool, noteOnCard: false)
                    }
                    .disabled(activity.busy)
                    SettingsActionButton(String(localized: "卸载", bundle: .module)) {
                        kernel.uninstallExternal(id: tool.id)
                    }
                    .disabled(activity.busy)
                }
            }
            SettingsFootnote(text: permissionNote)
            if activity.rowNoteID == tool.id, let rowNote = activity.rowNote {
                SettingsFootnote(text: rowNote)
            }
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
            SettingsFootnote(text: String(localized: "「打开」和「打开页面」只在命令面板里打开这个工具。「直接执行」只做那一件事。「关闭」是不用这个快捷键，「默认」改回插件原来的按键。", bundle: .module))
            SettingsRow(String(localized: "打开", bundle: .module), hint: String(localized: "只展开这个插件的主页面", bundle: .module)) {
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
