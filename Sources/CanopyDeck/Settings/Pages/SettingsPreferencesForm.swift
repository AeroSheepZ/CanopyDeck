import SwiftUI
import CanopyDeckKit

/// 通用偏好：启动、Dock、语言、菜单栏指标与外观。
@MainActor
struct SettingsPreferencesForm: View {
    var languageDraft: SettingsLanguageDraft
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared

    private var metricStatuses: [StatusContribution] {
        kernel.statuses.filter(StatusRole.isIndicator)
    }

    var body: some View {
        SettingsPage(title: String(localized: "通用", bundle: .module)) {
            if let loadError = settingsStore.lastLoadError {
                AssistantNoteBanner(
                    text: String(localized: "设置读取异常：\(loadError)", bundle: .module),
                    isFailure: true
                )
            }
            SettingsCard(String(localized: "启动与语言", bundle: .module)) {
                settingsToggle(String(localized: "登录时自动启动", bundle: .module), isOn: launchAtLoginBinding)
                settingsToggle(String(localized: "隐藏 Dock 图标", bundle: .module), isOn: hideDockIconBinding)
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
                        hint: String(localized: "未指定时按工具顺序取第一条可作指标的状态。", bundle: .module),
                        showsDivider: false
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
                    hint: String(localized: "菜单栏面板与主窗口共用此项。", bundle: .module),
                    showsDivider: false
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
            SettingsFootnote(text: String(localized: "隐藏 Dock 图标打开后，平时不在 Dock 显示。主窗口打开时会暂时出现，方便使用顶部菜单。", bundle: .module))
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
