import CoreGraphics
import CanopyDeckKit

/// 刘海偏好的行表。只由设置窗口的视图页画。岛上不放这些行。
/// 耳翼总开关不单独成行。任一侧打开时写入 `showWingContent`，两侧都关时清掉。
@MainActor
enum NotchPreferenceCatalog {
    /// 只在物理刘海屏上生效的说明
    static let NOTCH_ONLY_HINT = String(localized: "仅对内建刘海屏生效", bundle: .module)
    /// 刘海外壳关掉时，设置窗口在这一页底下补的一句。
    static let SHELL_DISABLED_NOTE = String(localized: "刘海已关闭。这些设置会保留，重新打开后生效。", bundle: .module)
    /// 毫秒步进的单位。
    static let MILLISECONDS_UNIT = "ms"

    struct Section: Identifiable {
        let id: String
        let title: String
        let rows: [Row]
    }

    /// 这一行在什么屏幕形态下可以改
    enum Enablement {
        /// 任何屏幕都能改
        case always
        /// 只有物理刘海屏能改
        case notchedScreen
    }

    enum Row: Identifiable {
        case milliseconds(
            id: String,
            title: String,
            keyPath: WritableKeyPath<UserSettings, Int>,
            range: ClosedRange<Int>,
            step: Int
        )
        case toggle(
            id: String,
            title: String,
            hint: String?,
            keyPath: WritableKeyPath<UserSettings, Bool>,
            enablement: Enablement
        )

        var id: String {
            switch self {
            case .milliseconds(let id, _, _, _, _):
                return id
            case .toggle(let id, _, _, _, _):
                return id
            }
        }
    }

    static func sections() -> [Section] {
        [
        Section(id: "timing", title: String(localized: "交互时序", bundle: .module), rows: [
            .milliseconds(
                id: "hoverExpandDelayMs",
                title: String(localized: "悬停响应延迟", bundle: .module),
                keyPath: \.hoverExpandDelayMs,
                range: SettingsLimits.HOVER_EXPAND_DELAY_MS,
                step: SettingsLimits.HOVER_EXPAND_DELAY_STEP_MS
            ),
            .milliseconds(
                id: "collapseDelayMs",
                title: String(localized: "移出后多久收起", bundle: .module),
                keyPath: \.collapseDelayMs,
                range: SettingsLimits.COLLAPSE_DELAY_MS,
                step: SettingsLimits.COLLAPSE_DELAY_STEP_MS
            )
        ]),
        Section(id: "summon", title: String(localized: "唤出与收起", bundle: .module), rows: [
            .toggle(
                id: "enableClickOutsideToCollapse",
                title: String(localized: "点击岛外收起", bundle: .module),
                hint: String(localized: "仅展开态生效，只收起不打断底层点击", bundle: .module),
                keyPath: \.enableClickOutsideToCollapse,
                enablement: .always
            ),
            .toggle(
                id: "enableEscapeToCollapse",
                title: String(localized: "按 Esc 收起", bundle: .module),
                hint: nil,
                keyPath: \.enableEscapeToCollapse,
                enablement: .always
            )
        ]),
        Section(id: "appearance", title: String(localized: "耳翼", bundle: .module), rows: [
            .toggle(
                id: "showLeadingWingContent",
                title: String(localized: "左耳翼", bundle: .module),
                hint: NOTCH_ONLY_HINT,
                keyPath: \.showLeadingWingContent,
                enablement: .notchedScreen
            ),
            .toggle(
                id: "showTrailingWingContent",
                title: String(localized: "右耳翼", bundle: .module),
                hint: NOTCH_ONLY_HINT,
                keyPath: \.showTrailingWingContent,
                enablement: .notchedScreen
            )
        ])
        ]
    }

    /// 几何缺失按不适用处理，不把缺失猜成刘海屏。
    static func isNotchedScreen(displayID: CGDirectDisplayID, screenManager: ScreenManager) -> Bool {
        screenManager.geometry(for: displayID)?.hasPhysicalNotch == true
    }

    static func isEnabled(_ enablement: Enablement, isNotchedScreen: Bool) -> Bool {
        switch enablement {
        case .always:
            return true
        case .notchedScreen:
            return isNotchedScreen
        }
    }

    /// 界面上这一侧是否开着。总开关关掉时，两侧都显示为关。
    static func wingSideVisible(isLeading: Bool, settings: UserSettings) -> Bool {
        let side = isLeading ? settings.showLeadingWingContent : settings.showTrailingWingContent
        return settings.showWingContent && side
    }

    /// 打开一侧时，若总开关原先是关的，另一侧按界面上的关写入，避免把没显示的一侧一起打开。
    static func setWingSide(isLeading: Bool, visible: Bool, settings: inout UserSettings) {
        if visible {
            if !settings.showWingContent {
                if isLeading {
                    settings.showTrailingWingContent = false
                } else {
                    settings.showLeadingWingContent = false
                }
            }
            if isLeading {
                settings.showLeadingWingContent = true
            } else {
                settings.showTrailingWingContent = true
            }
            settings.showWingContent = true
        } else if isLeading {
            settings.showLeadingWingContent = false
            settings.showWingContent = settings.showWingContent && settings.showTrailingWingContent
        } else {
            settings.showTrailingWingContent = false
            settings.showWingContent = settings.showWingContent && settings.showLeadingWingContent
        }
    }
}
