import AppKit
import CanopyDeckKit
import CanopyToolWire
import SwiftUI

/// 缓存本会话最近一次动态探测结果，避免再次打开「通用」页时出现空列表首帧闪跳。
@MainActor
private enum InstalledAppDiscoverySessionCache {
    static var terminals: [DiscoveredApp] = []
    static var editors: [DiscoveredApp] = []
    static var latestGeneration: UInt64 = 0
}

/// 通用偏好：启动、Dock、菜单栏显示样式、工具偏好、外观与语言。
@MainActor
struct SettingsPreferencesForm: View {
    var languageDraft: SettingsLanguageDraft
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var installedTerminals: [DiscoveredApp] = InstalledAppDiscoverySessionCache.terminals
    @State private var installedEditors: [DiscoveredApp] = InstalledAppDiscoverySessionCache.editors
    @State private var discoveryTask: Task<Void, Never>?

    private var metricStatuses: [StatusContribution] {
        kernel.statuses.filter(StatusRole.isIndicator)
    }

    private var isOpenInTerminalEnabled: Bool {
        kernel.isEnabled(BuiltInPluginIDs.openInTerminal)
    }

    private var otherPreferencePages: [PluginPreferencePage] {
        _ = settingsStore.settings.pluginOrder
        _ = settingsStore.settings.disabledPluginIDs
        return kernel.preferencePages.filter { page in
            page.pluginID != BuiltInPluginIDs.openInTerminal && kernel.isEnabled(page.pluginID)
        }
    }

    private var openInTerminalDisplayName: String {
        kernel.plugins.first { $0.id == BuiltInPluginIDs.openInTerminal }?.displayName
            ?? String(localized: "在终端打开", bundle: .module)
    }

    private var menuBarStyleHint: String {
        if metricStatuses.isEmpty {
            return String(localized: "暂无可作指标的已启用工具；开启「开发服务」后可按所选样式展示。", bundle: .module)
        }
        if metricStatuses.count == 1 {
            return String(localized: "空闲时仅保留图标；有运行中的开发服务时按所选样式展示。", bundle: .module)
        }
        return String(localized: "空闲时仅保留图标；存在活跃指标时按所选样式展示。", bundle: .module)
    }

    private var shouldShowMetricSourcePicker: Bool {
        settingsStore.settings.menuBarDisplayStyle != .iconOnly
            && (metricStatuses.count > 1 || settingsStore.settings.leadingStatusID != nil)
    }

    private var staleLeadingStatusID: String? {
        guard let id = settingsStore.settings.leadingStatusID,
              !metricStatuses.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    var body: some View {
        SettingsPage(title: String(localized: "通用", bundle: .module)) {
            if let loadError = settingsStore.lastLoadError {
                AssistantNoteBanner(
                    text: String(localized: "设置读取异常：\(loadError)", bundle: .module),
                    isFailure: true
                )
            }
            SettingsCard(String(localized: "启动与常驻", bundle: .module)) {
                settingsToggle(String(localized: "登录时自动启动", bundle: .module), isOn: launchAtLoginBinding)
                SettingsRow(
                    String(localized: "隐藏 Dock 图标", bundle: .module),
                    hint: String(localized: "平时不在 Dock 显示；主窗口打开时会暂时出现，方便使用顶部菜单。", bundle: .module),
                    showsDivider: false
                ) {
                    Toggle("", isOn: hideDockIconBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            SettingsCard(String(localized: "菜单栏", bundle: .module)) {
                SettingsRow(
                    String(localized: "菜单栏样式", bundle: .module),
                    hint: menuBarStyleHint,
                    showsDivider: shouldShowMetricSourcePicker
                ) {
                    SettingsCapsuleTabs(
                        options: MenuBarDisplayStyle.allCases,
                        selection: settingsStore.binding(\.menuBarDisplayStyle),
                        title: { $0.menuTitle }
                    )
                }
                if shouldShowMetricSourcePicker {
                    SettingsRow(
                        String(localized: "指标来源", bundle: .module),
                        hint: String(localized: "未指定时按工具顺序取第一条可作指标的状态。", bundle: .module),
                        showsDivider: false
                    ) {
                        Picker("", selection: leadingStatusBinding) {
                            Text("按工具顺序", bundle: .module).tag(String?.none)
                            ForEach(metricStatuses) { status in
                                Text(statusChoiceTitle(status)).tag(Optional(status.id))
                            }
                            if let staleID = staleLeadingStatusID {
                                Text(staleStatusChoiceTitle(staleID)).tag(Optional(staleID))
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }
            if isOpenInTerminalEnabled || !otherPreferencePages.isEmpty {
                SettingsCard(String(localized: "工具偏好", bundle: .module)) {
                    if isOpenInTerminalEnabled {
                        SettingsInsetLabel(openInTerminalDisplayName)
                        InstalledAppPickerRow(
                            label: String(localized: "终端", bundle: .module),
                            pluginID: BuiltInPluginIDs.openInTerminal,
                            fieldID: InstalledAppDiscovery.TERMINAL_FIELD_ID,
                            discoveredApps: installedTerminals,
                            defaultSelection: InstalledAppDiscovery.defaultTerminalBundleID(from: installedTerminals),
                            showsDivider: true,
                            onDidSelectCustomApp: refreshInstalledAppsAsync
                        )
                        InstalledAppPickerRow(
                            label: String(localized: "编辑器", bundle: .module),
                            pluginID: BuiltInPluginIDs.openInTerminal,
                            fieldID: InstalledAppDiscovery.EDITOR_FIELD_ID,
                            discoveredApps: installedEditors,
                            defaultSelection: InstalledAppDiscovery.defaultEditorBundleID(from: installedEditors),
                            showsDivider: false,
                            onDidSelectCustomApp: refreshInstalledAppsAsync
                        )
                        SettingsFootnote(text: String(localized: "自动检测本机已安装应用，也可手动选择其他应用。", bundle: .module))
                        if !otherPreferencePages.isEmpty {
                            SettingsDivider()
                        }
                    }
                    ForEach(otherPreferencePages) { page in
                        let isLastPage = page.id == otherPreferencePages.last?.id
                        SettingsInsetLabel(page.title)
                        ForEach(page.fields) { field in
                            PluginPreferenceFieldRow(
                                pluginID: page.pluginID,
                                field: field,
                                isPluginEnabled: true,
                                showsDivider: !(isLastPage && field.id == page.fields.last?.id)
                            )
                        }
                    }
                }
            }
            SettingsCard(String(localized: "外观与语言", bundle: .module)) {
                SettingsRow(
                    String(localized: "界面外观", bundle: .module),
                    hint: String(localized: "菜单栏面板与主窗口共用此项。", bundle: .module)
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
                SettingsRow(
                    String(localized: "语言", bundle: .module),
                    hint: String(localized: "更改后需重新打开应用才会生效；关闭设置且未重启则恢复原语言。", bundle: .module),
                    showsDivider: false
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
        }
        .onAppear {
            refreshInstalledAppsAsync()
        }
        .onChange(of: isOpenInTerminalEnabled) { _, enabled in
            if enabled {
                refreshInstalledAppsAsync()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshInstalledAppsAsync()
        }
        .onDisappear {
            discoveryTask?.cancel()
            discoveryTask = nil
        }
    }

    private func refreshInstalledAppsAsync() {
        guard isOpenInTerminalEnabled else { return }
        discoveryTask?.cancel()
        InstalledAppDiscoverySessionCache.latestGeneration &+= 1
        let generation = InstalledAppDiscoverySessionCache.latestGeneration
        discoveryTask = Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> ([DiscoveredApp], [DiscoveredApp]) in
                let terminals = InstalledAppDiscovery.discoverTerminals()
                let editors = InstalledAppDiscovery.discoverEditors(excludingTerminals: Set(terminals.map(\.bundleID)))
                return (terminals, editors)
            }.value
            guard !Task.isCancelled, generation == InstalledAppDiscoverySessionCache.latestGeneration else { return }
            installedTerminals = result.0
            installedEditors = result.1
            InstalledAppDiscoverySessionCache.terminals = result.0
            InstalledAppDiscoverySessionCache.editors = result.1
            discoveryTask = nil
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
            get: { settingsStore.settings.leadingStatusID },
            set: {
                settingsStore.set(\.leadingStatusID, to: $0)
                kernel.alignUnchosenFocus()
            }
        )
    }

    private func staleStatusChoiceTitle(_ id: String) -> String {
        let matchedPlugin = kernel.plugins
            .filter { id == $0.id || id.hasPrefix($0.id + ".") }
            .max { $0.id.count < $1.id.count }
        let name: String
        if let matchedPlugin {
            name = matchedPlugin.displayName
        } else if id.isEmpty {
            name = String(localized: "无效来源", bundle: .module)
        } else {
            name = id
        }
        return String(localized: "\(name)（当前不可用）", bundle: .module)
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
