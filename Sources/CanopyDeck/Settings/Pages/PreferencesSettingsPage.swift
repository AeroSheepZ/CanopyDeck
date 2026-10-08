import SwiftUI
import CoreGraphics
import CanopyDeckKit

/// 偏好设置页：交互时序、唤出与收起通路、外观呈现
@MainActor
struct PreferencesSettingsPage: View {
    /// 本面板当前所在的屏幕（宿主注入，用于判定外接屏专属偏好是否适用）
    let displayID: CGDirectDisplayID
    
    var settingsStore = SettingsStore.shared
    var screenManager = ScreenManager.shared
    
    var body: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            interactionTimingCard
            summonAndCollapseCard
            appearanceCard
        }
    }
    
    // MARK: - 屏幕形态判定
    
    /// 外接屏专属偏好的适用范围说明
    private static let EXTERNAL_ONLY_HINT = "仅对外接平直屏生效"
    /// 刘海屏专属偏好的适用范围说明
    private static let NOTCH_ONLY_HINT = "仅对内建刘海屏生效"
    
    /// 本屏是否为无物理刘海的平直屏（外接屏专属偏好的适用前提）
    ///
    /// 几何缺失一律按「不适用」处理：拿不到本屏几何时不承诺任何外接屏偏好有效，
    /// 严禁把缺失几何猜测为平直屏（AGENTS.md 2.4）。
    private var isFlatExternalScreen: Bool {
        screenManager.geometry(for: displayID)?.hasPhysicalNotch == false
    }
    
    /// 本屏是否有物理刘海。几何缺失按不适用处理，耳翼开关真实禁用。
    private var isNotchedScreen: Bool {
        screenManager.geometry(for: displayID)?.hasPhysicalNotch == true
    }
    
    private var isWingContentEditable: Bool {
        isNotchedScreen && settingsStore.settings.showWingContent
    }
    
    // MARK: - 交互时序
    
    private var interactionTimingCard: some View {
        SettingsCard("交互时序") {
            SettingsRow("悬停响应延迟") {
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
    
    // MARK: - 唤出与收起
    
    private var summonAndCollapseCard: some View {
        SettingsCard("唤出与收起") {
            // 悬停唤出不再有独立总开关（AGENTS.md 3.2 I1）：默认即「悬停 + 点击」混合通路
            SettingsToggleRow(
                label: "点击岛外收起",
                hint: "仅展开态生效，只收起不打断底层点击",
                isOn: settingsStore.binding(\.enableClickOutsideToCollapse)
            )
            
            SettingsRowDivider()
            
            SettingsToggleRow(
                label: "按 Esc 收起",
                isOn: settingsStore.binding(\.enableEscapeToCollapse)
            )
            
            SettingsRowDivider()
            
            // 以下两项只在平直外接屏上参与判定：刘海屏整条顶边恒为唤出区，
            // 唤出区开关与跨度对内置屏没有任何作用，故置灰并真实禁用
            SettingsToggleRow(
                label: "外接屏顶部唤出区",
                hint: Self.EXTERNAL_ONLY_HINT + "，鼠标移到屏幕顶部中央即可唤出",
                isEnabled: isFlatExternalScreen,
                isOn: settingsStore.binding(\.enableExternalHotZone)
            )
            
            SettingsRowDivider()
            
            SettingsRow("外接屏唤出区跨度", hint: Self.EXTERNAL_ONLY_HINT, isEnabled: isExternalHotZoneEditable) {
                SettingsStepper(
                    value: settingsStore.integerBinding(
                        \.externalHotZoneSpan,
                        range: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN
                    ),
                    range: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN,
                    step: SettingsLimits.EXTERNAL_HOT_ZONE_SPAN_STEP,
                    unit: "pt",
                    isEnabled: isExternalHotZoneEditable
                )
            }
            
            SettingsRowDivider()
            
            SettingsRow("外接屏唤出区高度", hint: Self.EXTERNAL_ONLY_HINT, isEnabled: isExternalHotZoneEditable) {
                SettingsStepper(
                    value: settingsStore.integerBinding(
                        \.externalHotZoneDepth,
                        range: SettingsLimits.EXTERNAL_HOT_ZONE_DEPTH
                    ),
                    range: SettingsLimits.EXTERNAL_HOT_ZONE_DEPTH,
                    step: SettingsLimits.EXTERNAL_HOT_ZONE_DEPTH_STEP,
                    unit: "pt",
                    isEnabled: isExternalHotZoneEditable
                )
            }
        }
    }
    
    // MARK: - 外观呈现
    
    private var appearanceCard: some View {
        SettingsCard("外观") {
            SettingsToggleRow(
                label: "紧凑态耳翼槽位",
                hint: "开启后按内容自动伸缩，无内容一侧收拢至刘海宽。" + Self.NOTCH_ONLY_HINT,
                isEnabled: isNotchedScreen,
                isOn: settingsStore.binding(\.showWingContent)
            )
            
            SettingsRowDivider()
            
            // 左右子开关：总开关关闭或本屏无刘海时一并失效（见 AGENTS.md 3.3）
            SettingsToggleRow(
                label: "左耳翼",
                hint: Self.NOTCH_ONLY_HINT,
                isEnabled: isWingContentEditable,
                isOn: settingsStore.binding(\.showLeadingWingContent)
            )
            
            SettingsRowDivider()
            
            SettingsToggleRow(
                label: "右耳翼",
                hint: Self.NOTCH_ONLY_HINT,
                isEnabled: isWingContentEditable,
                isOn: settingsStore.binding(\.showTrailingWingContent)
            )
        }
    }
    
    // MARK: - 派生绑定
    
    /// 唤出区可编辑的前提：本屏确为平直屏，且唤出区本身已启用
    private var isExternalHotZoneEditable: Bool {
        isFlatExternalScreen && settingsStore.settings.enableExternalHotZone
    }
}
