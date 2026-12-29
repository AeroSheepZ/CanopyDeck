import SwiftUI
import CanopyDeckKit

/// 恢复默认的两段式确认窗口时长（秒）。超时未确认自动解除。
private let RESET_CONFIRMATION_WINDOW_SECONDS: TimeInterval = 5.0

/// 系统页：系统权限、后台服务、版本更新与恢复默认。
@MainActor
struct SettingsSystemForm: View {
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
        SettingsPage(title: String(localized: "系统", bundle: .module)) {
            SettingsCard(String(localized: "系统权限", bundle: .module)) {
                ForEach(PermissionType.presentedInSettings, id: \.id) { type in
                    SettingsRow(
                        type.displayName,
                        hint: type.explanation,
                        showsDivider: type.id != PermissionType.presentedInSettings.last?.id
                    ) {
                        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                            Text(permissionManager.isGranted(type) ? String(localized: "已授权", bundle: .module) : String(localized: "未授权", bundle: .module))
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: permissionManager.isGranted(type) ? .medium : .regular))
                                .foregroundStyle(permissionManager.isGranted(type) ? FluidTheme.Ink.success : FluidTheme.Ink.secondary)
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
                        SettingsRow(service.displayName, showsDivider: service.id != services.last?.id) {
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
                    if updateCenter.allowsAutomaticChecks {
                        SettingsRow(String(localized: "自动检查更新", bundle: .module)) {
                            Toggle("", isOn: Binding(
                                get: { updateCenter.automaticallyChecks },
                                set: { updateCenter.setAutomaticChecks($0) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }
                    }
                }
                SettingsRow(String(localized: "权限引导", bundle: .module)) {
                    SettingsActionButton(String(localized: "重新查看", bundle: .module)) {
                        PermissionOnboardingSession.shared.replaying = true
                    }
                }
                SettingsRow(String(localized: "恢复默认设置", bundle: .module), showsDivider: false) {
                    SettingsActionButton(
                        isResetArmed ? String(localized: "确认恢复", bundle: .module) : String(localized: "恢复", bundle: .module),
                        isDestructive: isResetArmed
                    ) {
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
