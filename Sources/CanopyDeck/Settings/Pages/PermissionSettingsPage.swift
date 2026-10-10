import SwiftUI
import CanopyDeckKit

/// 恢复默认设置的两段式确认窗口时长（秒），超时未确认自动解除待确认状态
let RESET_CONFIRMATION_WINDOW_SECONDS: TimeInterval = 5.0

/// 系统设置页：权限状态、通用选项与关于信息
@MainActor
struct PermissionSettingsPage: View {
    var settingsStore = SettingsStore.shared
    var permissionManager = PermissionManager.shared
    
    @State private var isResetArmed = false
    
    var body: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            permissionsCard
            generalCard
            aboutCard
        }
    }
    
    // MARK: - 系统权限
    
    private var permissionsCard: some View {
        // 只呈现当前版本真正消费的权限：无消费点的权限不得索取授权，也不占用面板篇幅
        let presentedTypes = PermissionType.presentedInSettings
        
        return SettingsCard("系统权限") {
            ForEach(Array(presentedTypes.enumerated()), id: \.element.id) { index, type in
                if index > 0 {
                    SettingsRowDivider()
                }
                PermissionStatusRow(
                    type: type,
                    isGranted: permissionManager.isGranted(type)
                ) {
                    permissionManager.request(type)
                }
            }
        }
    }
    
    // MARK: - 通用
    
    private var generalCard: some View {
        SettingsCard("通用") {
            SettingsToggleRow(
                label: "登录时自动启动",
                isOn: launchAtLoginBinding
            )
            SettingsRowDivider()
            SettingsToggleRow(
                label: "隐藏 Dock 图标",
                hint: "关闭后图标常驻 Dock。打开后只在设置窗口显示期间出现。",
                isOn: hideDockIconBinding
            )
        }
    }
    
    // MARK: - 关于
    
    private var aboutCard: some View {
        SettingsCard("关于") {
            SettingsRow("版本") {
                Text(AppVersion.fullDescription)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
            
            SettingsRowDivider()
            
            SettingsRow("恢复默认设置") {
                SettingsActionButton(
                    isResetArmed ? "确认恢复" : "恢复默认",
                    isProminent: isResetArmed
                ) {
                    performResetToggle()
                }
            }
        }
        .task(id: isResetArmed) {
            // 待确认状态超时自动解除，避免误触后长期处于待执行态
            guard isResetArmed else { return }
            try? await Task.sleep(for: .seconds(RESET_CONFIRMATION_WINDOW_SECONDS))
            isResetArmed = false
        }
    }
    
    // MARK: - 行为
    
    /// 两段式恢复默认：首次点击进入待确认态，二次点击才真正重置
    private func performResetToggle() {
        guard isResetArmed else {
            isResetArmed = true
            return
        }
        isResetArmed = false
        settingsStore.resetToDefaults()
        // 登录启动项属系统侧状态，偏好重置后必须同步回系统，避免界面与系统实际状态不一致
        LoginItemManager.applyCurrentSetting()
        AppActivation.apply()
    }
    
    /// 登录启动开关：写入偏好后立即向系统注册/注销（设置与系统状态单一闭环）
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
