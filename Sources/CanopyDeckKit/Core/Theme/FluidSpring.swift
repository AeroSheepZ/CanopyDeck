import AppKit
import SwiftUI

/// CanopyDeck 核心视觉度量与动画曲线常量
public enum FluidTheme {
    /// 按视图有效外观在深浅两套 NSColor 之间切换。
    private static func adaptiveColor(light: @escaping () -> NSColor, dark: @escaping () -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? dark() : light()
        }))
    }

    /// 核心尺寸
    public enum Dimension {
        /// 菜单栏下拉面板宽度（容纳全部 5 个工具标签与路径副标题不裁切）
        public static let POPOVER_WIDTH: CGFloat = 420.0
        /// 菜单栏面板内容区首次布局前的默认估算高度
        public static let POPOVER_INITIAL_CONTENT_HEIGHT: CGFloat = 148.0
        /// 菜单栏面板内容区最小高度
        public static let POPOVER_MIN_CONTENT_HEIGHT: CGFloat = 76.0
        /// 菜单栏面板内容区最大高度（超出后内部滚动）
        public static let POPOVER_MAX_CONTENT_HEIGHT: CGFloat = 400.0
        /// 列表面板空态提示的最小高度
        public static let POPOVER_EMPTY_HINT_HEIGHT: CGFloat = 76.0
        /// 暂存架为空时的内容区高度
        public static let POPOVER_SHELF_EMPTY_BODY_HEIGHT: CGFloat = 136.0
        /// 开发服务默认展示的最近活跃项目上限
        public static let SERVICES_RECENT_PROJECT_LIMIT: Int = 3
        /// 开发服务日志预览最大高度
        public static let SERVICES_LOG_PREVIEW_MAX_HEIGHT: CGFloat = 96.0
        /// 开发服务错误横幅最大高度
        public static let SERVICES_ERROR_MAX_HEIGHT: CGFloat = 120.0
        /// 开发服务状态圆点尺寸
        public static let SERVICES_DOT_SIZE: CGFloat = 6.0
        public static let SERVICES_SMALL_DOT_SIZE: CGFloat = 5.0
        /// 开发服务微徽章度量
        public static let SERVICES_BADGE_FONT_SIZE: CGFloat = 9.0
        public static let SERVICES_BADGE_HORIZONTAL_PADDING: CGFloat = 4.0
        public static let SERVICES_BADGE_VERTICAL_PADDING: CGFloat = 1.0
        public static let SERVICES_BADGE_CORNER_RADIUS: CGFloat = 3.0
        public static let SERVICES_AI_BADGE_OPACITY: Double = 0.16
        public static let SERVICES_INLINE_ICON_SIZE: CGFloat = 22.0
        public static let SERVICES_SCRIPT_SPACING: CGFloat = 4.0
        public static let SERVICES_COMPACT_ICON_FONT_SIZE: CGFloat = 9.0
        public static let SERVICES_PLAY_ICON_FONT_SIZE: CGFloat = 8.0
        public static let SERVICES_DELETE_CONFIRM_TIMEOUT_NS: UInt64 = 3_000_000_000
        public static let SERVICES_BADGE_MAX_WIDTH: CGFloat = 180.0
        public static let SERVICES_SCRIPT_MAX_WIDTH: CGFloat = 220.0
        public static let SERVICES_SPLIT_LABEL_MAX_WIDTH: CGFloat = 120.0
        public static let SERVICES_SPLIT_CHEVRON_WIDTH: CGFloat = 20.0
        public static let SERVICES_LOG_DISPLAY_LINE_MAX_CHARS: Int = 512
        public static let SERVICES_LOG_FOLLOW_INTERVAL_NS: UInt64 = 2_000_000_000
        public static let SERVICES_LOG_MAX_BUFFERED_LINES: Int = 200
        public static let SERVICES_SEARCH_INLINE_MATCH_LIMIT: Int = 6
        public static let SERVICES_DROPDOWN_PADDING: CGFloat = 8.0
        public static let TOOLTIP_HOVER_DELAY_NS: UInt64 = 220_000_000
        public static let TOOLTIP_OFFSET_Y: CGFloat = 6.0
        public static let TOOLTIP_HORIZONTAL_PADDING: CGFloat = 7.0
        public static let TOOLTIP_VERTICAL_PADDING: CGFloat = 3.0
        /// 统一 L3 主工作台窗口度量
        public static let MAIN_WINDOW_WIDTH: CGFloat = 960.0
        public static let MAIN_WINDOW_HEIGHT: CGFloat = 620.0
        public static let MAIN_WINDOW_MIN_WIDTH: CGFloat = 840.0
        public static let MAIN_WINDOW_MIN_HEIGHT: CGFloat = 520.0
        public static let MAIN_NAV_SIDEBAR_WIDTH: CGFloat = 176.0
        public static let PROJECTS_LIST_WIDTH: CGFloat = 224.0
        public static let SETTINGS_CONTENT_MAX_WIDTH: CGFloat = 640.0
        public static let TOOLBAR_CONTROL_HEIGHT: CGFloat = 26.0
        /// 全量项目列表窗口（L3）度量
        public static let PROJECTS_WINDOW_WIDTH: CGFloat = 820.0
        public static let PROJECTS_WINDOW_HEIGHT: CGFloat = 560.0
        public static let PROJECTS_WINDOW_MIN_WIDTH: CGFloat = 680.0
        public static let PROJECTS_WINDOW_MIN_HEIGHT: CGFloat = 420.0
        public static let PROJECTS_SIDEBAR_WIDTH: CGFloat = 256.0
        public static let PROJECTS_LOG_PREVIEW_MAX_HEIGHT: CGFloat = 180.0
        public static let PROJECTS_STATE_FILTER_WIDTH: CGFloat = 228.0
        public static let PROJECTS_PM_PICKER_WIDTH: CGFloat = 104.0
        public static let CUSTOM_SERVICE_SHEET_WIDTH: CGFloat = 460.0
        public static let CUSTOM_SERVICE_SHEET_MAX_HEIGHT: CGFloat = 340.0
        /// 网页内嵌面板默认高度
        public static let LAUNCHER_EXPANDED_HEIGHT: CGFloat = 320.0
        /// 轻提示最大宽度
        public static let TOAST_EXPANDED_WIDTH: CGFloat = 480.0
        /// 提示同时留下的条数。更新的在前，更旧的丢掉
        public static let MESSAGE_MAX_COUNT: Int = 4
        /// 屏幕底部一行提示距可见区域底边的空隙
        public static let MESSAGE_HUD_SCREEN_MARGIN: CGFloat = 24.0
        /// 屏幕底部一行提示的高度
        public static let MESSAGE_HUD_HEIGHT: CGFloat = 36.0
        /// 芯片条按住移动超过这段距离才横向滚动
        public static let CHIP_STRIP_DRAG_SLOP: CGFloat = 4.0
    }

    /// 圆角度量
    public enum CornerRadius {
        /// 底部轻提示圆角
        public static let EXTENDED_BOTTOM: CGFloat = 24.0
    }

    /// 颜色令牌
    public enum ColorPalette {
        /// 工作台底色：浅近白 / 深极深炭灰，恒不透明，确保卡片与侧栏分层清晰。
        public static let backgroundNSColor: NSColor = NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? NSColor(calibratedRed: 0.055, green: 0.055, blue: 0.062, alpha: 1) : NSColor(calibratedWhite: 0.96, alpha: 1)
        })
        public static let BACKGROUND = Color(nsColor: backgroundNSColor)
        /// 琥珀主操作上的字色
        public static let ON_ACCENT = Color.black
        /// 品牌强调色（琥珀），唯一出处。只用于警示和主操作。
        public static let ACCENT = Color(red: 0.95, green: 0.65, blue: 0.2)
        /// 运行中状态点语义色。
        public static let RUNNING = Color(red: 0.25, green: 0.78, blue: 0.45)
    }

    /// 缩放比例
    public enum Scale {
        /// 紧凑文本自适应最小缩放比例
        public static let COMPACT_TEXT_MIN_SCALE: CGFloat = 0.85
        /// 按下时轻微缩放确认
        public static let PRESS_ACK: CGFloat = 0.96
    }

    /// 工具页与面板内通用视觉度量
    public enum Chrome {
        public static let PLUGIN_ICON_NAME_SPACING: CGFloat = 6.0
        public static let WING_COMPACT_STATUS_SPACING: CGFloat = 3.0
        public static let WING_STATUS_HORIZONTAL_PADDING: CGFloat = 6.0
        public static let WING_STATUS_VERTICAL_PADDING: CGFloat = 2.5
        public static let COMPACT_STATUS_ICON_FONT_SIZE: CGFloat = 11.0
        public static let COMPACT_STATUS_TEXT_FONT_SIZE: CGFloat = 8.0
        public static let COMPACT_STATUS_ICON_SPACING: CGFloat = 2.0
        public static let COMPACT_STATUS_LINE_SPACING: CGFloat = 0.0
        public static let COMPACT_STATUS_LINE_HEIGHT: CGFloat = 9.0
        public static let FACE_COMPACT_LOGO_CORNER_RADIUS: CGFloat = 4.0
        public static let FACE_STATUS_TEXT_FONT_SIZE: CGFloat = 9.0
        public static let FACE_CARD_SPACING: CGFloat = 8.0
        public static let FACE_CARD_ITEM_SPACING: CGFloat = 6.0
        public static let FACE_CARD_LINE_SPACING: CGFloat = 1.0
        public static let FACE_CARD_CAPTION_FONT_SIZE: CGFloat = 9.0
        public static let FACE_CARD_TITLE_FONT_SIZE: CGFloat = 11.0
        public static let FACE_CARD_PADDING: CGFloat = 8.0
        public static let CHIP_TITLE_MAX_WIDTH: CGFloat = 88.0
        public static let CHIP_METRIC_SLOT_WIDTH: CGFloat = 64.0
        public static let FINDER_TARGET_ICON_SIZE: CGFloat = 24.0
        public static let FINDER_TARGET_ROW_ICON_SIZE: CGFloat = 16.0
        public static let FINDER_TARGET_MAX_VISIBLE: Int = 4
        public static let BRAND_LOGO_DEFAULT_SIZE: CGFloat = 24.0
        public static let BRAND_LOGO_DEFAULT_CORNER_RADIUS: CGFloat = 6.0
        /// 菜单栏面板顶栏图标按钮点击区边长
        public static let POPOVER_ICON_BUTTON_SIZE: CGFloat = 24.0
    }

    /// 时序常量
    public enum Timing {
        /// 轻提示停留时长
        public static let TOAST_DISPLAY_DURATION: TimeInterval = 2.0
        /// 访达目标页可见时，两次读取之间的间隔
        public static let FINDER_TARGET_REFRESH_INTERVAL: TimeInterval = 2.0
        /// 按下反馈时长
        public static let PRESS_ACK_DURATION: TimeInterval = 0.12
        /// 拖离浮动暂存架且未放下时的延迟收起时间
        public static let SHELF_CLOSE_DELAY: TimeInterval = 0.45
    }

    /// 面板与设置页通用视觉度量
    public enum Panel {
        public static let CARD_CORNER_RADIUS: CGFloat = 8.0
        public static let CARD_PADDING: CGFloat = 10.0
        public static let CARD_ROW_SPACING: CGFloat = 8.0
        public static let SECTION_SPACING: CGFloat = 6.0
        public static let SECTION_GAP: CGFloat = 10.0
        public static let NAVIGATION_SPACING: CGFloat = 8.0
        public static let ROW_DIVIDER_HEIGHT: CGFloat = 1.0
        public static let LIST_THUMB_SIZE: CGFloat = 28.0
        public static let ROW_HORIZONTAL_SPACING: CGFloat = 6.0
        public static let ROW_LABEL_SUB_SPACING: CGFloat = 3.0
        public static let CONTROL_CORNER_RADIUS: CGFloat = 6.0
        public static let ACTION_HORIZONTAL_PADDING: CGFloat = 6.0
        public static let ACTION_VERTICAL_PADDING: CGFloat = 2.0
        public static let ACTION_CHIP_VERTICAL_PADDING: CGFloat = 3.0
        public static let KEYCAP_SPACING: CGFloat = 2.0
        public static let KEYCAP_HORIZONTAL_PADDING: CGFloat = 4.0
        public static let PLUGIN_ICON_FONT_SIZE: CGFloat = 11.0
        public static let INPUT_HORIZONTAL_PADDING: CGFloat = 8.0
        public static let INPUT_VERTICAL_PADDING: CGFloat = 4.0
        public static let INPUT_CORNER_RADIUS: CGFloat = 4.0
        public static let INPUT_FIELD_WIDTH: CGFloat = 140.0

        public static let CARD_BACKGROUND_OPACITY: Double = 0.06
        public static let DIVIDER_OPACITY: Double = 0.1
        public static let TEXT_PRIMARY_OPACITY: Double = 0.9
        public static let TEXT_SECONDARY_OPACITY: Double = 0.6
        public static let TEXT_TERTIARY_OPACITY: Double = 0.5
        public static let TEXT_DISABLED_OPACITY: Double = 0.35
        public static let ACTION_BACKGROUND_OPACITY: Double = 0.12

        public static let GROUP_TITLE_FONT_SIZE: CGFloat = 11.0
        public static let ROW_LABEL_FONT_SIZE: CGFloat = 12.0
        public static let ROW_VALUE_FONT_SIZE: CGFloat = 11.0
        public static let ROW_HINT_FONT_SIZE: CGFloat = 10.0
        public static let PAGE_TITLE_FONT_SIZE: CGFloat = 15.0
        public static let PAGE_PADDING_HORIZONTAL: CGFloat = 20.0
        public static let PAGE_PADDING_VERTICAL: CGFloat = 16.0
        public static let READOUT_VALUE_FONT_SIZE: CGFloat = 16.0
        public static let WAVE_CHART_HEIGHT: CGFloat = 36.0
        public static let FIGURE_LABEL_WIDTH: CGFloat = 28
        public static let METER_BAR_HEIGHT: CGFloat = 6
        public static let CORE_BAR_HEIGHT: CGFloat = 18
        public static let CORE_BAR_MIN_HEIGHT: CGFloat = 1
        public static let CORE_BAR_SPACING: CGFloat = 2
        public static let COMPACT_WAVE_HEIGHT: CGFloat = 16
        public static let METER_TRACK_OPACITY: Double = 0.12
        public static let FIGURE_NAME_WIDTH: CGFloat = 96
        public static let FIGURE_PERCENT_WIDTH: CGFloat = 36
        public static let WAVE_STROKE_WIDTH: CGFloat = 1.5
        public static let WAVE_FILL_PEAK_OPACITY: Double = 0.38
        public static let WAVE_FILL_FLOOR_OPACITY: Double = 0.02

        public static let ACCENT_COLOR = ColorPalette.ACCENT
    }

    /// 实心页底回退色
    public enum Canvas {
        public static let page = FluidTheme.adaptiveColor(
            light: { NSColor(calibratedWhite: 0.96, alpha: 1) },
            dark: { NSColor(calibratedRed: 0.055, green: 0.055, blue: 0.062, alpha: 1) }
        )
        public static let subtlePane = FluidTheme.adaptiveColor(
            light: { NSColor(calibratedWhite: 0.935, alpha: 1) },
            dark: { NSColor(calibratedRed: 0.075, green: 0.075, blue: 0.085, alpha: 1) }
        )
    }

    /// 四档墨色
    public enum Ink {
        public static let primary = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.TEXT_PRIMARY_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.TEXT_PRIMARY_OPACITY) }
        )
        public static let secondary = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.TEXT_SECONDARY_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.TEXT_SECONDARY_OPACITY) }
        )
        public static let caption = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.TEXT_TERTIARY_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.TEXT_TERTIARY_OPACITY) }
        )
        public static let disabled = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.TEXT_DISABLED_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.TEXT_DISABLED_OPACITY) }
        )
    }

    /// 表面色令牌
    public enum Surface {
        public static let selected = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(0.12) },
            dark: { NSColor.white.withAlphaComponent(0.12) }
        )
        public static let hairline = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.DIVIDER_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.DIVIDER_OPACITY) }
        )
        public static let card = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.CARD_BACKGROUND_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.CARD_BACKGROUND_OPACITY) }
        )
        public static let faceCard = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(0.06) },
            dark: { NSColor.white.withAlphaComponent(0.06) }
        )
        public static let action = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.ACTION_BACKGROUND_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.ACTION_BACKGROUND_OPACITY) }
        )
        public static let meterTrack = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.METER_TRACK_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.METER_TRACK_OPACITY) }
        )
        public static let switchWell = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(0.1) },
            dark: { NSColor.white.withAlphaComponent(0.1) }
        )
    }
}
