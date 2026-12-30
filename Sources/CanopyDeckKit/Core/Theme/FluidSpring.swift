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
        /// 菜单栏下拉面板宽度（完整容纳中文与英文全部 5 个内置工具标签不裁切）
        public static let POPOVER_WIDTH: CGFloat = 524.0
        /// 菜单栏气泡面板箭头宽度、高度与屏幕边缘安全间距（自定义自然有机风柔顺贝塞尔气泡）
        public static let POPOVER_ARROW_WIDTH: CGFloat = 24.0
        public static let POPOVER_ARROW_HEIGHT: CGFloat = 8.5
        public static let POPOVER_TOP_GAP: CGFloat = 2.0
        public static let POPOVER_SCREEN_MARGIN: CGFloat = 8.0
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
        public static let SERVICES_DEFAULT_DOT_SIZE: CGFloat = 4.0
        public static let SERVICES_INLINE_ICON_SIZE: CGFloat = 22.0
        public static let SERVICES_SCRIPT_SPACING: CGFloat = 4.0
        public static let SERVICES_COMPACT_ICON_FONT_SIZE: CGFloat = 9.0
        public static let SERVICES_PLAY_ICON_FONT_SIZE: CGFloat = 8.0
        public static let SERVICES_DELETE_CONFIRM_TIMEOUT_NS: UInt64 = 3_000_000_000
        public static let SERVICES_BADGE_MAX_WIDTH: CGFloat = 180.0
        public static let SERVICES_ROW_SCRIPT_BADGE_MAX_WIDTH: CGFloat = 136.0
        public static let SERVICES_SCRIPT_MAX_WIDTH: CGFloat = 220.0
        public static let SERVICES_DEFAULT_SCRIPT_MAX_WIDTH: CGFloat = 120.0
        public static let SERVICES_LOG_DISPLAY_LINE_MAX_CHARS: Int = 512
        public static let SERVICES_LOG_FOLLOW_INTERVAL_NS: UInt64 = 2_000_000_000
        public static let SERVICES_LOG_MAX_BUFFERED_LINES: Int = 200
        public static let SERVICES_SEARCH_INLINE_MATCH_LIMIT: Int = 6
        public static let SERVICES_DROPDOWN_PADDING: CGFloat = 8.0
        public static let TOOLTIP_HOVER_DELAY_NS: UInt64 = 220_000_000
        public static let TOOLTIP_OFFSET_Y: CGFloat = 6.0
        public static let TOOLTIP_HORIZONTAL_PADDING: CGFloat = 7.0
        public static let TOOLTIP_VERTICAL_PADDING: CGFloat = 3.0
        public static let TOOLTIP_MAX_WIDTH: CGFloat = 220.0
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
        public static let PROJECTS_WINDOW_MIN_WIDTH: CGFloat = 680.0
        public static let PROJECTS_WINDOW_MIN_HEIGHT: CGFloat = 420.0
        public static let PROJECTS_SIDEBAR_WIDTH: CGFloat = 256.0
        public static let PROJECTS_LOG_PREVIEW_MAX_HEIGHT: CGFloat = 180.0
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

    /// 颜色令牌（StyleKit 自然有机风：浅色暖米/亚麻/深棕/鼠尾草/陶土，深色暖大地配套）
    public enum ColorPalette {
        /// 暖米纸面画布：浅 `#faf6f1` / 深烘咖啡 `#1e1916`。
        public static let backgroundNSColor: NSColor = NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0.118, green: 0.098, blue: 0.086, alpha: 1)
                : NSColor(srgbRed: 0.980, green: 0.965, blue: 0.945, alpha: 1)
        })
        /// 亚麻次级底色：浅 `#e9e0d4` / 深暖褐 `#2a221d`。
        public static let linenNSColor: NSColor = NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0.165, green: 0.133, blue: 0.114, alpha: 1)
                : NSColor(srgbRed: 0.914, green: 0.878, blue: 0.831, alpha: 1)
        })
        public static let BACKGROUND = Color(nsColor: backgroundNSColor)
        /// 深棕主按钮与正文字色（浅 `#5c4033` / 深羊皮纸 `#f0e6d8`）。
        public static let BARK = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 1) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 1) }
        )
        /// 主按钮文字（浅暖米 `#faf6f1` / 深烘咖啡 `#1e1916`）。
        public static let ON_BARK = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.980, green: 0.965, blue: 0.945, alpha: 1) },
            dark: { NSColor(srgbRed: 0.118, green: 0.098, blue: 0.086, alpha: 1) }
        )
        /// 陶土橘强调色（浅 `#d4a373` / 深 `#d8ab7e`）：警告、异常与手作感小面积徽章。
        public static let ACCENT = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.831, green: 0.639, blue: 0.451, alpha: 1) },
            dark: { NSColor(srgbRed: 0.847, green: 0.671, blue: 0.494, alpha: 1) }
        )
        /// 图形与图表高对比陶土色（浅 `#935526` / 深 `#d8ab7e`）：即使在嵌套着色底/轨道上也满足 >= 3:1。
        public static let ACCENT_STRONG = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.576, green: 0.333, blue: 0.149, alpha: 1) },
            dark: { NSColor(srgbRed: 0.847, green: 0.671, blue: 0.494, alpha: 1) }
        )
        /// 破坏性主按钮填充色（浅 `#8d4820` / 深 `#d8ab7e`），搭配 `ON_BARK` 文字保持高对比。
        public static let DESTRUCTIVE = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.553, green: 0.282, blue: 0.125, alpha: 1) },
            dark: { NSColor(srgbRed: 0.847, green: 0.671, blue: 0.494, alpha: 1) }
        )
        /// 破坏性主按钮按下填充色（浅 `#733918` / 深 `#e4bd96`），搭配 `ON_BARK` 文字 >= 8:1。
        public static let DESTRUCTIVE_PRESSED = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.451, green: 0.224, blue: 0.094, alpha: 1) },
            dark: { NSColor(srgbRed: 0.894, green: 0.741, blue: 0.588, alpha: 1) }
        )
        /// 鼠尾草绿（浅 `#8b9d77` / 深 `#98ab83`）：运行中、已完成与自然成功语义。
        public static let RUNNING = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.545, green: 0.616, blue: 0.467, alpha: 1) },
            dark: { NSColor(srgbRed: 0.596, green: 0.671, blue: 0.514, alpha: 1) }
        )
        /// 高对比鼠尾草绿（浅 `#526340` / 深 `#a6ba90`）：圆点、聚焦框、拖拽条与主按钮按下态（图形 >= 3.3:1，按钮文字 >= 6:1）。
        public static let RUNNING_STRONG = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.322, green: 0.388, blue: 0.251, alpha: 1) },
            dark: { NSColor(srgbRed: 0.651, green: 0.729, blue: 0.565, alpha: 1) }
        )
    }

    /// 缩放比例
    public enum Scale {
        /// 紧凑文本自适应最小缩放比例
        public static let COMPACT_TEXT_MIN_SCALE: CGFloat = 0.85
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
        /// 菜单栏气泡展开时长（兼顾高频呼出响应与柔顺着落）
        public static let POPOVER_EXPAND_DURATION: TimeInterval = 0.20
        /// 菜单栏气泡收起时长（退出略快于进入，避免拖沓遮挡）
        public static let POPOVER_COLLAPSE_DURATION: TimeInterval = 0.14
        /// 菜单栏气泡切换工具页时的高度伸缩时长
        public static let POPOVER_RESIZE_DURATION: TimeInterval = 0.18
        /// 菜单栏气泡从箭头尖端展开/收起时的缩放起点与终点
        public static let POPOVER_OPEN_SCALE_X: CGFloat = 0.96
        public static let POPOVER_OPEN_SCALE_Y: CGFloat = 0.92
        public static let POPOVER_CLOSE_SCALE_X: CGFloat = 0.97
        public static let POPOVER_CLOSE_SCALE_Y: CGFloat = 0.94

        public static var popoverExpandTimingFunction: CAMediaTimingFunction {
            CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        }

        public static var popoverCollapseTimingFunction: CAMediaTimingFunction {
            CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
        }
    }

    /// 面板与设置页通用视觉度量
    public enum Panel {
        /// 菜单栏面板内边距与卡片外边距适当呼吸，对齐自然有机风大圆角纸感。
        public static let CARD_CORNER_RADIUS: CGFloat = 20.0
        public static let CARD_PADDING: CGFloat = 12.0
        public static let CARD_ROW_SPACING: CGFloat = 8.0
        public static let SECTION_SPACING: CGFloat = 6.0
        public static let SECTION_GAP: CGFloat = 12.0
        public static let ROW_DIVIDER_HEIGHT: CGFloat = 1.0
        public static let LIST_THUMB_SIZE: CGFloat = 28.0
        public static let ROW_HORIZONTAL_SPACING: CGFloat = 8.0
        public static let ROW_LABEL_SUB_SPACING: CGFloat = 3.0
        public static let CONTROL_CORNER_RADIUS: CGFloat = 14.0
        public static let ACTION_HORIZONTAL_PADDING: CGFloat = 8.0
        public static let ACTION_VERTICAL_PADDING: CGFloat = 3.0
        public static let ACTION_CHIP_VERTICAL_PADDING: CGFloat = 4.0
        public static let KEYCAP_SPACING: CGFloat = 2.0
        public static let KEYCAP_HORIZONTAL_PADDING: CGFloat = 5.0
        public static let PLUGIN_ICON_FONT_SIZE: CGFloat = 11.0
        public static let INPUT_HORIZONTAL_PADDING: CGFloat = 10.0
        public static let INPUT_VERTICAL_PADDING: CGFloat = 5.0
        public static let INPUT_CORNER_RADIUS: CGFloat = 12.0
        public static let INPUT_FIELD_WIDTH: CGFloat = 148.0

        public static let TEXT_PRIMARY_OPACITY: Double = 1.0
        public static let TEXT_DISABLED_OPACITY: Double = 0.36

        public static let GROUP_TITLE_FONT_SIZE: CGFloat = 12.0
        public static let ROW_LABEL_FONT_SIZE: CGFloat = 12.5
        public static let ROW_VALUE_FONT_SIZE: CGFloat = 11.5
        public static let ROW_HINT_FONT_SIZE: CGFloat = 10.5
        public static let PAGE_TITLE_FONT_SIZE: CGFloat = 22.0
        public static let PAGE_PADDING_HORIZONTAL: CGFloat = 22.0
        public static let PAGE_PADDING_TOP: CGFloat = 6.0
        public static let PAGE_PADDING_BOTTOM: CGFloat = 24.0
        public static let READOUT_VALUE_FONT_SIZE: CGFloat = 18.0
        public static let WAVE_CHART_HEIGHT: CGFloat = 36.0
        public static let FIGURE_LABEL_WIDTH: CGFloat = 28
        public static let METER_BAR_HEIGHT: CGFloat = 6
        public static let CORE_BAR_HEIGHT: CGFloat = 18
        public static let CORE_BAR_MIN_HEIGHT: CGFloat = 1
        public static let CORE_BAR_SPACING: CGFloat = 2
        public static let COMPACT_WAVE_HEIGHT: CGFloat = 16
        public static let FIGURE_NAME_WIDTH: CGFloat = 96
        public static let FIGURE_PERCENT_WIDTH: CGFloat = 36
        public static let WAVE_STROKE_WIDTH: CGFloat = 1.5
        public static let WAVE_FILL_PEAK_OPACITY: Double = 0.38
        public static let WAVE_FILL_FLOOR_OPACITY: Double = 0.02
    }

    /// 实心纸感页底色（拒绝冷灰与纯黑）
    public enum Canvas {
        public static let page = Color(nsColor: ColorPalette.backgroundNSColor)
        public static let subtlePane = Color(nsColor: ColorPalette.linenNSColor)
    }

    /// 实色暖棕墨色与语义文本色（在最深双层嵌套着色底上亦满足 WCAG AA >= 4.5:1）。
    public enum Ink {
        public static let primaryNSColor: NSColor = NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: Panel.TEXT_PRIMARY_OPACITY)
                : NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: Panel.TEXT_PRIMARY_OPACITY)
        })
        public static let captionNSColor: NSColor = NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0.863, green: 0.796, blue: 0.714, alpha: 1)
                : NSColor(srgbRed: 0.408, green: 0.302, blue: 0.251, alpha: 1)
        })
        public static let primary = Color(nsColor: primaryNSColor)
        /// 次级正文（浅 `#5e4437` / 深 `#e4d4c1`）：双层嵌套底最差 >= 4.97:1。
        public static let secondary = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.369, green: 0.267, blue: 0.216, alpha: 1) },
            dark: { NSColor(srgbRed: 0.894, green: 0.831, blue: 0.757, alpha: 1) }
        )
        /// 辅助说明与角标（浅 `#684d40` / 深 `#dccbb6`）：双层嵌套底最差 >= 4.55:1。
        public static let caption = Color(nsColor: captionNSColor)
        public static let disabled = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: Panel.TEXT_DISABLED_OPACITY) },
            dark: { NSColor(srgbRed: 0.851, green: 0.784, blue: 0.706, alpha: Panel.TEXT_DISABLED_OPACITY) }
        )
        /// 高对比暖陶错误/警示文本色（浅 `#7c3d19` / 深 `#f5cea5`）：双层嵌套底最差 >= 4.89:1。
        public static let error = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.486, green: 0.239, blue: 0.098, alpha: 1) },
            dark: { NSColor(srgbRed: 0.961, green: 0.808, blue: 0.647, alpha: 1) }
        )
        /// 高对比鼠尾草成功/已授权文本色（浅 `#3e512d` / 深 `#c2d9aa`）：双层嵌套底最差 >= 4.73:1。
        public static let success = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.243, green: 0.318, blue: 0.176, alpha: 1) },
            dark: { NSColor(srgbRed: 0.761, green: 0.851, blue: 0.667, alpha: 1) }
        )
    }

    /// 表面色令牌（Paper Card 使用亚麻实色与极柔棕影，发丝线浅 18%/深 14%，输入边框 20%）。
    public enum Surface {
        public static let selected = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.12) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 0.14) }
        )
        public static let sageTint = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.545, green: 0.616, blue: 0.467, alpha: 0.16) },
            dark: { NSColor(srgbRed: 0.596, green: 0.671, blue: 0.514, alpha: 0.20) }
        )
        public static let terracottaTint = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.831, green: 0.639, blue: 0.451, alpha: 0.18) },
            dark: { NSColor(srgbRed: 0.847, green: 0.671, blue: 0.494, alpha: 0.20) }
        )
        public static let hairline = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.18) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 0.14) }
        )
        public static let inputBorder = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.20) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 0.20) }
        )
        public static let card = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.914, green: 0.878, blue: 0.831, alpha: 1) },
            dark: { NSColor(srgbRed: 0.165, green: 0.133, blue: 0.114, alpha: 1) }
        )
        public static let faceCard = card
        public static let action = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.09) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 0.10) }
        )
        public static let actionHover = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.16) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 0.17) }
        )
        public static let meterTrack = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.14) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 0.14) }
        )
        public static let switchWell = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.08) },
            dark: { NSColor(srgbRed: 0.941, green: 0.902, blue: 0.847, alpha: 0.09) }
        )
        public static let paperShadow = FluidTheme.adaptiveColor(
            light: { NSColor(srgbRed: 0.361, green: 0.251, blue: 0.200, alpha: 0.08) },
            dark: { NSColor.clear }
        )
    }

    /// 字体与微纸纹辅助（零外部字体依赖：Georgia 与 Songti SC 仅含 Regular/Bold，按字重显式选择对应变体）。
    public enum Typography {
        public static func heading(size: CGFloat, weight: Font.Weight = .medium) -> Font {
            let usesBold: Bool = {
                switch weight {
                case .semibold, .bold, .heavy, .black: return true
                default: return false
                }
            }()
            let latinName = usesBold ? "Georgia-Bold" : "Georgia"
            let cjkName = usesBold ? "STSongti-SC-Bold" : "STSongti-SC-Regular"
            let nsWeight: NSFont.Weight = usesBold ? .bold : (weight == .light ? .light : .regular)
            let base = NSFont(name: latinName, size: size)
                ?? NSFont.systemFont(ofSize: size, weight: nsWeight)
            let descriptor = base.fontDescriptor.addingAttributes([
                NSFontDescriptor.AttributeName.cascadeList: [NSFontDescriptor(name: cjkName, size: size)]
            ])
            let resolved = NSFont(descriptor: descriptor, size: size) ?? base
            return Font(resolved)
        }
    }

    /// 内存生成的 128×128 可平铺非预乘单色纸纹噪点（浅色深棕颗粒，深色羊皮纸微光）。
    public enum Texture {
        public static let PAPER_TILE_SIZE = 128
        public static let PAPER_LIGHT_OPACITY: Double = 0.032
        public static let PAPER_DARK_OPACITY: Double = 0.025

        @MainActor
        public static let paperNoiseImageLight: NSImage = makeNoiseTile(r: 92, g: 64, b: 51)

        @MainActor
        public static let paperNoiseImageDark: NSImage = makeNoiseTile(r: 240, g: 230, b: 216)

        private static func makeNoiseTile(r: UInt8, g: UInt8, b: UInt8) -> NSImage {
            let side = PAPER_TILE_SIZE
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: side,
                pixelsHigh: side,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bitmapFormat: .alphaNonpremultiplied,
                bytesPerRow: side * 4,
                bitsPerPixel: 32
            )
            if let rep, let ptr = rep.bitmapData {
                var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
                for i in 0..<(side * side) {
                    seed ^= seed << 13
                    seed ^= seed >> 7
                    seed ^= seed << 17
                    let grain = UInt8(seed & 0xFF)
                    let base = i * 4
                    ptr[base] = r
                    ptr[base + 1] = g
                    ptr[base + 2] = b
                    ptr[base + 3] = grain
                }
            }
            let image = NSImage(size: NSSize(width: side, height: side))
            if let rep {
                image.addRepresentation(rep)
            }
            return image
        }
    }
}

/// 在暖米画布上铺一层极淡可平铺纸纹噪点，仅作为材质层，不影响点击命中。
public struct PaperGrainOverlay: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        Image(nsImage: colorScheme == .dark ? FluidTheme.Texture.paperNoiseImageDark : FluidTheme.Texture.paperNoiseImageLight)
            .resizable(resizingMode: .tile)
            .opacity(colorScheme == .dark ? FluidTheme.Texture.PAPER_DARK_OPACITY : FluidTheme.Texture.PAPER_LIGHT_OPACITY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 自然有机风鹅卵石微不规则徽标轮廓（对角轻微不对称，避免机械等半径几何感，小字号仍保持清晰易读）。
public struct OrganicBlobShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let maxR = min(w, h) / 2
        guard maxR > 0 else { return Path() }
        let tl = maxR
        let tr = maxR * 0.78
        let br = maxR
        let bl = maxR * 0.84

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + tr),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - br, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - bl),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + tl, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

public extension View {
    /// 暖米纸面画布 + 极淡纸纹噪点。
    func organicPaperCanvas() -> some View {
        background {
            ZStack {
                FluidTheme.Canvas.page
                PaperGrainOverlay()
            }
        }
    }

    /// 亚麻纸卡容器（无描边，仅在浅色态挂极柔棕影）。
    func organicPaperCard(cornerRadius: CGFloat = FluidTheme.Panel.CARD_CORNER_RADIUS) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(FluidTheme.Surface.card)
                .shadow(color: FluidTheme.Surface.paperShadow, radius: 12, x: 0, y: 5)
        }
    }

    /// 自然有机风输入容器：暖米底 + 1px 深棕 20% 描边；聚焦转鼠尾草描边与外露 3pt 柔环，不改变尺寸。
    func organicInputField(
        focused: Bool,
        cornerRadius: CGFloat = FluidTheme.Panel.CONTROL_CORNER_RADIUS
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(FluidTheme.Canvas.page)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    focused ? FluidTheme.ColorPalette.RUNNING_STRONG : FluidTheme.Surface.inputBorder,
                    lineWidth: 1
                )
            }
            .background {
                if focused {
                    // 居中描边内半被不透明底遮挡，lineWidth 6 确保外侧完整露满 3pt 柔环。
                    shape
                        .stroke(FluidTheme.ColorPalette.RUNNING.opacity(0.28), lineWidth: 6)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// 共享自然有机风胶囊按钮样式：主按钮深棕底暖米字、悬停微亮、按下切换鼠尾草，无位移。
public struct OrganicHandmadeButtonStyle: ButtonStyle {
    public let isProminent: Bool
    public let isHovering: Bool
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat

    public init(
        isProminent: Bool,
        isHovering: Bool,
        horizontalPadding: CGFloat = FluidTheme.Panel.CARD_PADDING + 2,
        verticalPadding: CGFloat = FluidTheme.Panel.INPUT_VERTICAL_PADDING
    ) {
        self.isProminent = isProminent
        self.isHovering = isHovering
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        let fill: Color = {
            if isProminent {
                if configuration.isPressed { return FluidTheme.ColorPalette.RUNNING_STRONG }
                return isHovering ? FluidTheme.ColorPalette.BARK.opacity(0.90) : FluidTheme.ColorPalette.BARK
            }
            if configuration.isPressed { return FluidTheme.Surface.selected }
            return isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action
        }()
        return configuration.label
            .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
            .foregroundStyle(isProminent ? FluidTheme.ColorPalette.ON_BARK : FluidTheme.Ink.primary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
    }
}
