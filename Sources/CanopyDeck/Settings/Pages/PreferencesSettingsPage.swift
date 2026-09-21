import SwiftUI
import CanopyDeckKit

/// 偏好设置页：交互时序、唤出行为与外观呈现
@MainActor
struct PreferencesSettingsPage: View {
    var settingsStore = SettingsStore.shared
    
    var body: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            interactionTimingCard
            summonBehaviorCard
            appearanceCard
        }
    }
    
    // MARK: - 交互时序
    
    private var interactionTimingCard: some View {
        SettingsCard("交互时序") {
            SettingsRow("悬停展开延迟", isEnabled: settingsStore.settings.enableHoverToExpand) {
                SettingsStepper(
                    value: settingsStore.binding(\.hoverExpandDelayMs),
                    range: SettingsLimits.HOVER_EXPAND_DELAY_MS,
                    step: SettingsLimits.HOVER_EXPAND_DELAY_STEP_MS,
                    unit: "ms"
                )
            }
            
            SettingsRowDivider()
            
            SettingsRow("收起宽限缓冲") {
                SettingsStepper(
                    value: settingsStore.binding(\.collapseDelayMs),
                    range: SettingsLimits.COLLAPSE_DELAY_MS,
                    step: SettingsLimits.COLLAPSE_DELAY_STEP_MS,
                    unit: "ms"
                )
            }
        }
    }
    
    // MARK: - 唤出行为
    
    private var summonBehaviorCard: some View {
        SettingsCard("唤出行为") {
            SettingsToggleRow(
                label: "碰顶自动展开",
                isOn: settingsStore.binding(\.enableHoverToExpand)
            )
            
            SettingsRowDivider()
            
            SettingsToggleRow(
                label: "外接平直屏顶部热区",
                isOn: settingsStore.binding(\.enableExternalHotZone)
            )
            
            SettingsRowDivider()
            
            SettingsRow("外接屏热区跨度", isEnabled: isExternalHotZoneActive) {
                SettingsStepper(
                    value: externalHotZoneSpanBinding,
                    range: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN,
                    step: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN_STEP,
                    unit: "pt"
                )
            }
        }
    }
    
    // MARK: - 外观呈现
    
    private var appearanceCard: some View {
        SettingsCard("外观") {
            SettingsToggleRow(
                label: "紧凑态展示插件内容",
                isOn: settingsStore.binding(\.showWingContent)
            )
            
            SettingsRowDivider()
            
            SettingsToggleRow(
                label: "降低动效",
                isOn: settingsStore.binding(\.isMotionReduced)
            )
        }
    }
    
    // MARK: - 派生绑定
    
    /// 外接屏热区仅在「自动展开」与「热区唤出」双双开启时才有意义
    private var isExternalHotZoneActive: Bool {
        settingsStore.settings.enableHoverToExpand && settingsStore.settings.enableExternalHotZone
    }
    
    /// 热区跨度为几何量（CGFloat），界面以整数点步进编辑
    private var externalHotZoneSpanBinding: Binding<Int> {
        Binding(
            get: { Int(settingsStore.settings.externalHotZoneSpan) },
            set: { settingsStore.set(\.externalHotZoneSpan, to: CGFloat($0)) }
        )
    }
}
