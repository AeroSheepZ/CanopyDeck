import AppKit
import SwiftUI

/// CanopyDeck 核心视觉度量与动画曲线常量
public enum FluidTheme {
    /// 按视图有效外观在深浅两套 NSColor 之间切换。岛与工作台均跟窗口 `appAppearance`。
    private static func adaptiveColor(light: @escaping () -> NSColor, dark: @escaping () -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? dark() : light()
        }))
    }

    /// 核心尺寸
    public enum Dimension {
        /// 默认紧凑态高度（无刘海屏幕回退）
        public static let DEFAULT_STATUS_BAR_HEIGHT: CGFloat = 24.0
        /// 展开态默认高度（可由插件自适应扩展）
        public static let DEFAULT_EXTENDED_HEIGHT: CGFloat = 136.0
        /// 紧凑态默认最小宽度
        public static let COMPACT_MIN_WIDTH: CGFloat = 160.0
        /// 展开态默认宽度
        public static let DEFAULT_EXTENDED_WIDTH: CGFloat = 380.0
        /// 物理刘海硬件下方的呼吸间距（内容安全避让）
        public static let NOTCH_CONTENT_SPACING: CGFloat = 8.0
        /// 展开态黑只盖住物理刘海，左右各这一小段过渡到外观色。
        /// 从胶囊外缘一直淡到刘海会把整条菜单栏涂灰。
        public static let EXPANDED_NOTCH_SHOULDER: CGFloat = 28.0
        /// 外接平直屏吸顶展开卡片顶部安全边距
        public static let FLAT_CONTENT_TOP_PADDING: CGFloat = 10.0
        /// 紧凑态在物理刘海两翼延伸的单侧耳翼跨度
        /// 取值依据：最宽单侧紧凑内容是上下叠放的网络速率，加上符号、喇叭弧退让、两侧留白和少量余量。
        /// 短指标贴在外侧。跨度按这两行留够，网络才不会被省略。
        public static let EAR_WING_SPAN: CGFloat = 64.0
        /// 耳翼内容与「岛体可见外边缘」及「物理刘海边缘」的统一留白
        /// 取值依据：内容两侧留白必须等宽（到边 == 到刘海）且跨紧凑/展开两态恒定，视觉才统一。
        /// 度量基准是**可见体边缘**而非标称胶囊框——底座轮廓的主竖边位于
        /// `CornerRadius.topEarRadius(hasPhysicalNotch:)` 之后，布局必须先退掉该喇叭弧半径再留白，
        /// 否则留白会被喇叭弧整体吃掉（紧凑态曾因此实际留白为 0，展开态 8 只兑现 3）。
        public static let WING_CONTENT_PADDING: CGFloat = 4.0
        /// 展开态卡片内容水平内边距
        public static let EXPANDED_HORIZONTAL_PADDING: CGFloat = 14.0
        /// 展开态卡片底部内边距
        public static let EXPANDED_BOTTOM_PADDING: CGFloat = 12.0
        /// 平直外接屏展开态顶部控制栏高度
        public static let FLAT_HEADER_HEIGHT: CGFloat = 30.0
        /// 轻提示展开宽度。按一行路径能读完来取，且低于视口上限
        public static let TOAST_EXPANDED_WIDTH: CGFloat = 480.0
        /// 轻提示展开高度。要盖住状态栏带、刘海下方呼吸间距、一行正文和展开态底部内边距
        public static let TOAST_EXPANDED_HEIGHT: CGFloat = 112.0
        /// 提示高度上限。短内容按内容收拢，超过后在这一块里面滚动。紧凑胶囊向下长时也不超过它
        public static let MESSAGE_MAX_HEIGHT: CGFloat = 220.0
        /// 提示同时留下的条数。更新的在前，更旧的丢掉
        public static let MESSAGE_MAX_COUNT: Int = 4
        /// 没有刘海且甲板没开时，屏幕底部一行提示距可见区域底边的空隙
        public static let MESSAGE_HUD_SCREEN_MARGIN: CGFloat = 24.0
        /// 屏幕底部一行提示的高度。一行正文加上上下留白
        public static let MESSAGE_HUD_HEIGHT: CGFloat = 36.0
        /// 启动器与无主槽声明的插件页展开宽度。低于视口上限，并与常见插件主槽同宽，避免进出插件时岛体横跳
        public static let LAUNCHER_EXPANDED_WIDTH: CGFloat = 440.0
        /// 启动器展开高度。实况滚动区用它，且不得大于 `VIEWPORT_HEIGHT`
        public static let LAUNCHER_EXPANDED_HEIGHT: CGFloat = 320.0
        /// 实况页底栏高度。上下留白与 `Chrome.FACE_CARD_PADDING` 相同，中间放下一行按钮。
        /// 岛展开页和菜单栏甲板都有这一截。
        public static let DECK_FOOTER_HEIGHT: CGFloat =
            FluidTheme.Chrome.FACE_CARD_PADDING * 2
            + FluidTheme.Panel.ROW_LABEL_FONT_SIZE
            + FluidTheme.Panel.CARD_ROW_SPACING
        /// 实况页总高，含底栏。岛展开胶囊和甲板窗口都取它
        public static let DECK_PAGE_HEIGHT: CGFloat = LAUNCHER_EXPANDED_HEIGHT + DECK_FOOTER_HEIGHT
        /// 菜单栏气泡甲板顶部尖角高度（指向状态项）。面板总高 = `DECK_PAGE_HEIGHT` + 本值。
        public static let DECK_BUBBLE_TIP_HEIGHT: CGFloat = 10.0
        /// 气泡尖角底边宽
        public static let DECK_BUBBLE_TIP_WIDTH: CGFloat = 18.0
        /// 气泡尖角顶点与状态项底边之间的空隙
        public static let DECK_BUBBLE_STATUS_GAP: CGFloat = 2.0
        /// 一张常驻摘要的高度上限。插件交来的内容更高时由宿主裁掉，避免一张卡片占满启动器。
        public static let LAUNCHER_CARD_MAX_HEIGHT: CGFloat = 72.0
        /// 常驻吸顶视口最大宽度（充裕容纳展开后的实况页）
        public static let MAX_VIEWPORT_WIDTH: CGFloat = 640.0
        /// 常驻吸顶视口固定高度。要盖住展开后的实况页，并为弹簧形变预留过冲余量。
        /// 视口底沿同时是 `InteractionMonitor` 的 CPU 熔断阈值，必须盖住岛内最高展开页
        /// （`DECK_PAGE_HEIGHT`），否则光标在页内下移会被误判为移出而收起。
        /// 该约束有用例钉死（`IslandLayoutEngineTests.testFuseThresholdCoversTallestExpandedSurface`）
        public static let VIEWPORT_HEIGHT: CGFloat = 560.0
        /// 岛体底座描边线宽
        public static let BORDER_LINE_WIDTH: CGFloat = 1.0
        /// 芯片条按住移动超过这段距离才横向滚动。没超过的按下仍是点击，用来切换芯片。
        public static let CHIP_STRIP_DRAG_SLOP: CGFloat = 4.0
    }
    
    /// 圆角度量
    public enum CornerRadius {
        /// 紧凑态底部圆角
        public static let COMPACT_BOTTOM: CGFloat = 11.0
        /// 展开态底部圆角
        public static let EXTENDED_BOTTOM: CGFloat = 24.0
        /// 顶部与物理刘海无缝贴合的外展平滑喇叭弧半径 (Top Ear)
        public static let TOP_EAR: CGFloat = 5.0
        /// 喇叭弧半径钳制上限，防止极端形变下贝塞尔曲线自交
        public static let TOP_EAR_MAX: CGFloat = 6.0
        /// 顶部喇叭弧半径的唯一出处：底座形状绘制与耳翼布局度量共同消费
        ///
        /// 物理刘海屏需要喇叭口与硬件无缝衔接，平直外接屏无此需求故取 0。
        /// 该值同时决定「可见体边缘相对标称胶囊框的内缩量」——底座轮廓的主竖边位于
        /// `minX + topEarRadius` / `maxX - topEarRadius`，因此布局层度量耳翼留白前必须先经此退让；
        /// 严禁各处自行书写 `hasPhysicalNotch ? TOP_EAR : 0` 造成双份判定漂移。
        public static func topEarRadius(hasPhysicalNotch: Bool) -> CGFloat {
            hasPhysicalNotch ? TOP_EAR : 0.0
        }
    }
    
    /// 颜色与渐变
    public enum ColorPalette {
        /// 硬件死区恒黑，盖住物理刘海。收拢等宽时整颗胶囊只用它。
        public static let HARDWARE_VOID = Color.black
        /// 耳翼外沿与工作台同源：浅近白 / 深纯黑，恒不透明。伸出后与中心黑带做水平渐变。
        /// 甲板气泡用同一份 `NSColor` 涂进窗口缓冲：非不透明窗口只把 alpha 为 0 的像素交给下层。
        public static let backgroundNSColor: NSColor = NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? NSColor.black : NSColor(calibratedWhite: 0.96, alpha: 1)
        })
        public static let BACKGROUND = Color(nsColor: backgroundNSColor)
        /// 琥珀主操作上的字色。琥珀底恒亮，字色恒深，不跟外观切换。
        public static let ON_ACCENT = Color.black
        /// 胶囊外描边微光。深色底用白描边，浅色底用黑描边。
        public static let BORDER_GRADIENT = LinearGradient(
            colors: [
                FluidTheme.adaptiveColor(
                    light: { NSColor.black.withAlphaComponent(0.14) },
                    dark: { NSColor.white.withAlphaComponent(0.18) }
                ),
                FluidTheme.adaptiveColor(
                    light: { NSColor.black.withAlphaComponent(0.05) },
                    dark: { NSColor.white.withAlphaComponent(0.06) }
                ),
                FluidTheme.adaptiveColor(
                    light: { NSColor.black.withAlphaComponent(0.02) },
                    dark: { NSColor.white.withAlphaComponent(0.02) }
                )
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        /// 黑带在胶囊水平轴上的起止（0…1），与 `IslandSpatialLayout.hardwareNotchBounds` 同源，禁止假定居中。
        public static func capsuleVoidBandStops(
            hardwareNotchMinX: CGFloat,
            hardwareNotchWidth: CGFloat,
            capsuleWidth: CGFloat
        ) -> (leading: CGFloat, trailing: CGFloat) {
            guard capsuleWidth > 0 else { return (0, 1) }
            let leading = min(max(hardwareNotchMinX / capsuleWidth, 0), 1)
            let trailing = min(max((hardwareNotchMinX + hardwareNotchWidth) / capsuleWidth, 0), 1)
            return (min(leading, trailing), max(leading, trailing))
        }

        /// 展开顶带：黑覆盖物理刘海，左右各 `shoulder` 点淡到外观色，其余与主槽同色。
        public static func expandedNotchShoulderStops(
            hardwareNotchMinX: CGFloat,
            hardwareNotchWidth: CGFloat,
            capsuleWidth: CGFloat,
            shoulder: CGFloat
        ) -> (fadeLeading: CGFloat, voidLeading: CGFloat, voidTrailing: CGFloat, fadeTrailing: CGFloat) {
            guard capsuleWidth > 0 else { return (0, 0, 1, 1) }
            let voidLeading = min(max(hardwareNotchMinX / capsuleWidth, 0), 1)
            let voidTrailing = min(max((hardwareNotchMinX + hardwareNotchWidth) / capsuleWidth, 0), 1)
            let lo = min(voidLeading, voidTrailing)
            let hi = max(voidLeading, voidTrailing)
            let shoulderStop = max(0, shoulder) / capsuleWidth
            return (
                min(max(lo - shoulderStop, 0), lo),
                lo,
                hi,
                min(max(hi + shoulderStop, hi), 1)
            )
        }

        public static func expandedNotchShoulderGradient(
            hardwareNotchMinX: CGFloat,
            hardwareNotchWidth: CGFloat,
            capsuleWidth: CGFloat,
            shoulder: CGFloat
        ) -> LinearGradient {
            let stops = expandedNotchShoulderStops(
                hardwareNotchMinX: hardwareNotchMinX,
                hardwareNotchWidth: hardwareNotchWidth,
                capsuleWidth: capsuleWidth,
                shoulder: shoulder
            )
            return LinearGradient(
                stops: [
                    .init(color: BACKGROUND, location: 0),
                    .init(color: BACKGROUND, location: stops.fadeLeading),
                    .init(color: HARDWARE_VOID, location: stops.voidLeading),
                    .init(color: HARDWARE_VOID, location: stops.voidTrailing),
                    .init(color: BACKGROUND, location: stops.fadeTrailing),
                    .init(color: BACKGROUND, location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        }

        /// 紧凑伸出：黑带对齐物理刘海在胶囊内的真实位置，两侧渐变到 `BACKGROUND`。颜色均不透明。
        public static func capsuleFillGradient(
            voidLeadingStop: CGFloat,
            voidTrailingStop: CGFloat
        ) -> LinearGradient {
            let leading = min(max(voidLeadingStop, 0), 1)
            let trailing = min(max(voidTrailingStop, 0), 1)
            let lo = min(leading, trailing)
            let hi = max(leading, trailing)
            return LinearGradient(
                stops: [
                    .init(color: BACKGROUND, location: 0),
                    .init(color: HARDWARE_VOID, location: lo),
                    .init(color: HARDWARE_VOID, location: hi),
                    .init(color: BACKGROUND, location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        /// 品牌强调色（琥珀），唯一出处。只用于警示和一屏里的那一个主操作。
        public static let ACCENT = Color(red: 0.95, green: 0.65, blue: 0.2)
        /// 状态点「在线/就绪」绿，唯一出处
        public static let STATUS_ACTIVE_GREEN = Color(red: 0.2, green: 0.85, blue: 0.4)
    }
    
    /// 视图与过渡缩放比例
    public enum Scale {
        /// 未唤醒隐匿态耳翼部件初始微缩放比例
        public static let UNCONCEALED_WING: CGFloat = 0.7
        /// 展开态主内容视口入场缩放比例
        public static let EXPANDED_CONTENT_ENTRY: CGFloat = 0.96
        /// 「折叠隐藏」的渲染透明度下限（邻近 0 而非严格 0）
        ///
        /// SwiftUI 会把 `opacity == 0` 的视图判定为「已移出屏幕」并移除，同帧内的全部属性动画
        /// （形状弹簧收缩、透明度淡出）会被整体跳过——平直外接屏收起因此表现为「突然整个消失」。
        /// 折叠态取此极限小值使视图始终被视为「在屏上」，收起动画得以正常播放；
        /// 残余 alpha（0.1%）属肉眼不可见，且交互穿透由 `interactiveRect` 独立归零保证，
        /// 不松绑 2.2 的「折叠常态有效交互区严格归零」不变量。
        public static let HIDDEN_OPACITY_FLOOR: Double = 0.001
        /// 紧凑态文本自适应最小缩放比例（杜绝直接尾部截断）
        public static let COMPACT_TEXT_MIN_SCALE: CGFloat = 0.85
        /// 展开态耳翼文本自适应最小缩放比例
        /// 展开态耳翼宽度由展开画幅推导而来，插件名称长度不可预知，故允许等比缩放到此下限以杜绝硬截断。
        ///
        /// **此下限必须给足余量，严禁卡在「刚好放得下」的边界上**：实测 `Canopy Deck`
        /// （11pt 半粗，自然宽 71.89pt）在可用 61.5pt 下所需缩放恰为 0.855，与旧值 0.85 仅差
        /// 0.5% 余量，SwiftUI 布局舍入后会**选择截断而非缩放**，渲染出 `Canopy De…`。
        /// 下调到此值后，可容纳的自然文本宽度上限由 72.4pt 提升到 82.0pt，留出足够安全余量。
        public static let EXPANDED_WING_TEXT_MIN_SCALE: CGFloat = 0.75
        /// 按下时缩到这个比例。只承认点击，不做成弹跳。再小会像按钮被抽走。
        public static let PRESS_ACK: CGFloat = 0.96
    }
    
    /// 宿主耳翼面孔与面板切换 chrome 视觉度量
    ///
    /// 属支持层自身的观感契约：既不隶属任何具体面板，也不因面板实现变更而变动。
    /// 默认插件面孔与切换按钮的观感一律引用此处，严禁在呈现层内联数值。
    public enum Chrome {
        /// 默认插件面孔图标字号
        public static let PLUGIN_ICON_FONT_SIZE: CGFloat = 13.0
        /// 默认插件面孔图标白色不透明度
        public static let PLUGIN_ICON_OPACITY: Double = 0.9
        /// 默认插件面孔图标与名称之间的间距
        public static let PLUGIN_ICON_NAME_SPACING: CGFloat = 6.0
        /// 默认插件面孔名称字号
        public static let PLUGIN_NAME_FONT_SIZE: CGFloat = 11.0
        /// 默认插件面孔副标题（状态行）字号
        public static let WING_STATUS_FONT_SIZE: CGFloat = 8.0
        /// 默认插件面孔状态胶囊内的状态点直径
        public static let WING_STATUS_DOT_SIZE: CGFloat = 5.0
        /// 默认插件面孔状态胶囊内状态点与文案之间的间距
        public static let WING_STATUS_SPACING: CGFloat = 4.0
        /// 默认插件面孔紧凑态状态胶囊内状态点与文案之间的间距
        public static let WING_COMPACT_STATUS_SPACING: CGFloat = 3.0
        /// 默认插件面孔状态胶囊水平内边距
        public static let WING_STATUS_HORIZONTAL_PADDING: CGFloat = 6.0
        /// 默认插件面孔状态胶囊垂直内边距
        public static let WING_STATUS_VERTICAL_PADDING: CGFloat = 2.5
        /// 默认插件面孔状态胶囊底色白色不透明度
        public static let WING_STATUS_BACKGROUND_OPACITY: Double = 0.08
        /// 紧凑态耳翼上的指标符号字号。小于切换按钮，也小于菜单栏品牌徽标的画幅
        public static let COMPACT_STATUS_ICON_FONT_SIZE: CGFloat = 11.0
        /// 紧凑态耳翼指标文字字号。与状态项上的指标同大，两行才能放进耳翼高度
        public static let COMPACT_STATUS_TEXT_FONT_SIZE: CGFloat = 8.0
        /// 紧凑态耳翼符号和指标之间的间距
        public static let COMPACT_STATUS_ICON_SPACING: CGFloat = 2.0
        /// 紧凑态上下两行指标之间不再另加行距，行盒本身已经占满字号
        public static let COMPACT_STATUS_LINE_SPACING: CGFloat = 0.0
        /// 紧凑态单行指标的行高。压到字号附近，避免上下行被默认行盒撑开
        public static let COMPACT_STATUS_LINE_HEIGHT: CGFloat = 9.0
        /// 面板切换按钮图标字号
        public static let SWITCH_ICON_FONT_SIZE: CGFloat = 11.0
        /// 面板切换按钮图标内边距
        public static let SWITCH_ICON_PADDING: CGFloat = 5.0
        /// 面板切换按钮图标白色不透明度
        public static let SWITCH_ICON_OPACITY: Double = 0.7
        /// 面板切换按钮底色白色不透明度
        public static let SWITCH_ICON_BACKGROUND_OPACITY: Double = 0.1
        /// 插件自定义右耳翼内容与切换按钮之间的间距
        public static let TRAILING_WING_SPACING: CGFloat = 8.0
        /// 展开态左耳翼导航按钮图标与文字之间的间距
        public static let NAV_ICON_TEXT_SPACING: CGFloat = 4.0
        /// 展开态左耳翼导航按钮字号
        public static let NAV_FONT_SIZE: CGFloat = 11.0
        /// 展开态左耳翼导航按钮文字白色不透明度
        public static let NAV_TEXT_OPACITY: Double = 0.9
        /// 展开态左耳翼导航按钮水平内边距
        public static let NAV_HORIZONTAL_PADDING: CGFloat = 8.0
        /// 展开态左耳翼导航按钮垂直内边距
        public static let NAV_VERTICAL_PADDING: CGFloat = 3.0
        /// 展开态左耳翼导航按钮底色白色不透明度
        public static let NAV_BACKGROUND_OPACITY: Double = 0.12
        /// 默认插件面孔紧凑态品牌 Logo 尺寸
        public static let FACE_COMPACT_LOGO_SIZE: CGFloat = 16.0
        /// 默认插件面孔紧凑态品牌 Logo 圆角半径
        public static let FACE_COMPACT_LOGO_CORNER_RADIUS: CGFloat = 4.0
        /// 默认插件面孔展开态品牌 Logo 尺寸
        public static let FACE_EXPANDED_LOGO_SIZE: CGFloat = 20.0
        /// 默认插件面孔展开态品牌 Logo 圆角半径
        public static let FACE_EXPANDED_LOGO_CORNER_RADIUS: CGFloat = 5.0
        /// 默认插件面孔状态文案字号（紧凑态「Deck」/ 展开态「活跃」）
        public static let FACE_STATUS_TEXT_FONT_SIZE: CGFloat = 9.0
        /// 默认插件面孔状态文案白色不透明度
        public static let FACE_STATUS_TEXT_OPACITY: Double = 0.85
        /// 默认插件面孔副标题白色不透明度（展开态左耳翼「常驻就绪」）
        public static let FACE_SUBTITLE_TEXT_OPACITY: Double = 0.55
        /// 默认插件面孔展开态卡片组内部间距
        public static let FACE_CARD_SPACING: CGFloat = 8.0
        /// 默认插件面孔展开态卡片内图文间距
        public static let FACE_CARD_ITEM_SPACING: CGFloat = 6.0
        /// 默认插件面孔展开态卡片内说明与内容行间距
        public static let FACE_CARD_LINE_SPACING: CGFloat = 1.0
        /// 默认插件面孔展开态图标字号
        public static let FACE_CARD_ICON_FONT_SIZE: CGFloat = 12.0
        /// 默认插件面孔展开态说明行字号
        public static let FACE_CARD_CAPTION_FONT_SIZE: CGFloat = 9.0
        /// 默认插件面孔展开态内容行字号
        public static let FACE_CARD_TITLE_FONT_SIZE: CGFloat = 11.0
        /// 默认插件面孔展开态说明行文字白色不透明度
        public static let FACE_CARD_CAPTION_OPACITY: Double = 0.45
        /// 默认插件面孔展开态内容行文字白色不透明度
        public static let FACE_CARD_TITLE_OPACITY: Double = 0.9
        /// 默认插件面孔展开态卡片底色白色不透明度
        public static let FACE_CARD_BACKGROUND_OPACITY: Double = 0.06
        /// 默认插件面孔展开态卡片圆角半径
        public static let FACE_CARD_CORNER_RADIUS: CGFloat = 8.0
        /// 默认插件面孔展开态卡片内边距
        public static let FACE_CARD_PADDING: CGFloat = 8.0
        /// 芯片标题的宽度上限。插件名更长时在槽内截断，不把后面的芯片挤出视口。
        public static let CHIP_TITLE_MAX_WIDTH: CGFloat = 88.0
        /// 芯片上指标槽的固定宽度。短读数放得下；更长的在槽内缩小后截断。槽宽不跟指标原文变。
        public static let CHIP_METRIC_SLOT_WIDTH: CGFloat = 64.0
        /// 实况页左侧图标轨的一格边长。只放符号，名字写在内容区顶上。
        public static let RAIL_BUTTON_SIDE: CGFloat = 28.0
        /// 访达目标主图标边长
        public static let FINDER_TARGET_ICON_SIZE: CGFloat = 28.0
        /// 访达多项列表里每一行的图标边长
        public static let FINDER_TARGET_ROW_ICON_SIZE: CGFloat = 16.0
        /// 访达目标列表一次画出的行数，其余收成剩余条数
        public static let FINDER_TARGET_MAX_VISIBLE: Int = 4
        /// 紧凑态耳翼槽位最大允许容纳的指示器数量（放不下即截断）
        public static let INDICATOR_MAX_VISIBLE_COUNT: Int = 2
        /// 紧凑态指示器默认正方图标尺寸
        public static let INDICATOR_ICON_SIZE: CGFloat = 22.0
        /// 品牌 Logo 默认尺寸
        public static let BRAND_LOGO_DEFAULT_SIZE: CGFloat = 24.0
        /// 品牌 Logo 默认圆角半径
        public static let BRAND_LOGO_DEFAULT_CORNER_RADIUS: CGFloat = 6.0
    }

    /// 原生 Apple 级物理弹簧阻尼曲线
    public enum Animation {
        /// 主面板弹簧响应时长。点击展开后的悬停稳定期与它同值。
        public static let FLUID_SPRING_RESPONSE: TimeInterval = 0.32
        /// 极速响应流体变形弹簧 (用于主面板宽高拉伸)
        public static let FLUID_SPRING = SwiftUI.Animation.spring(
            response: FLUID_SPRING_RESPONSE,
            dampingFraction: 0.82,
            blendDuration: 0.1
        )
        /// 展开态主槽位内容入场曲线
        ///
        /// 必须与胶囊形变同源（流体弹簧）并叠加次序延迟：先让胶囊轮廓长出，内容随后在已长出的轮廓内显影。
        /// 严禁改用比形变更快的曲线——那会让内容先于岛体就位，出现内容悬在岛体之外的观感。
        public static let EXPANDED_CONTENT_REVEAL = FLUID_SPRING.delay(Timing.EXPANDED_CONTENT_REVEAL_DELAY)
    }
    
    /// 防抖时序
    public enum Timing {
        /// 鼠标移入碰顶热区后的意图识别防抖延迟 (秒)
        public static let HOVER_EXPAND_DELAY: TimeInterval = 0.12
        /// 点击展开后，尚未确认光标在岛内时忽略悬停离开的时长。与主面板弹簧响应同值。
        public static let CLICK_EXPAND_SETTLE: TimeInterval = Animation.FLUID_SPRING_RESPONSE
        /// 同一次点击里展开与收起不得连着发生，只挡住手势被投递两次。
        public static let CLICK_TOGGLE_COALESCE: TimeInterval = 0.05
        /// 鼠标移出灵动岛后的离开缓冲宽限 (秒)
        public static let COLLAPSE_DELAY: TimeInterval = 0.35
        /// 鼠标事件节流间隔（20ms 对应 50Hz，远足以灵敏捕捉顶边缘）
        public static let MOUSE_THROTTLE_INTERVAL: TimeInterval = 0.02
        /// 启动唤醒展翅动画触发微延迟（确保首帧在刘海硬件遮挡区完成静默上屏）
        public static let WAKEUP_ANIMATION_DELAY: TimeInterval = 0.08
        /// 展开态主槽位内容入场的次序延迟（让胶囊轮廓先行长出，内容随后在轮廓内显影）
        public static let EXPANDED_CONTENT_REVEAL_DELAY: TimeInterval = 0.06
        /// 岛体透明度淡入时长（展开侧）：无回弹曲线，避免弹簧在透明度上过冲造成闪亮感
        public static let EXPAND_FADE_DURATION: TimeInterval = 0.18
        /// 岛体透明度淡出时长（收起侧）：与形状弹簧收缩（`Animation.FLUID_SPRING`）大体同步收尾，
        /// 让「弹簧收缩淡出」的收缩过程清晰可辨，而非被快速塌陷的透明度抢先把岛体整块抹掉
        public static let COLLAPSE_FADE_DURATION: TimeInterval = 0.20
        /// 收起侧透明度淡出启动延迟：先保持不透明让形状弹簧收缩主导视觉，再进入淡出段
        public static let COLLAPSE_FADE_DELAY: TimeInterval = 0.12
        /// 插件快照合并窗口。同一窗口内只向渲染树提交一次。
        public static let SNAPSHOT_MERGE_INTERVAL: TimeInterval = 1.0 / 60.0
        /// 插件 engaged 实况状态变更去抖窗口（秒，防止焦点瞬间切换横跳）
        public static let ENGAGED_DEBOUNCE_INTERVAL: TimeInterval = 0.05
        /// 轻提示停留时长。按能读完一行路径来取
        public static let TOAST_DISPLAY_DURATION: TimeInterval = 2.0
        /// 启动器常驻摘要所需上下文的刷新间隔。只在启动器或对应插件页可见时跑。
        public static let LAUNCHER_CONTEXT_INTERVAL: TimeInterval = 2.0
        /// 访达目标页可见时，两次读取之间的间隔。上一次读完才开始计时，页面消失即停。
        public static let FINDER_TARGET_REFRESH_INTERVAL: TimeInterval = 2.0
        /// 文件拖进顶部区域后又离开、且没有放下时，暂存架收回前的等待。
        public static let SHELF_DRAG_CLOSE_DELAY: TimeInterval = 0.5
        /// 按下反馈。短于悬停展开，长到能看见缩了一下。再短看不出，再长会拖住连续点按。
        public static let PRESS_ACK_DURATION: TimeInterval = 0.12
    }
    
    /// 岛内面板通用视觉度量
    ///
    /// 唯一出处：内嵌设置面板的页面层与组件层，以及支持层的空态引导视图，一律引用此命名空间。
    /// 严禁在任一消费方出现未具名的数值字面量，亦严禁另立平行命名空间复制同一数值。
    public enum Panel {
        // MARK: - 容器度量
        /// 声明式内容树最大递归渲染深度（防御深层嵌套调用栈溢出）
        public static let CONTENT_TREE_MAX_DEPTH: Int = 10
        /// 分组卡片底部圆角半径
        public static let CARD_CORNER_RADIUS: CGFloat = 8.0
        /// 分组卡片内容内边距
        public static let CARD_PADDING: CGFloat = 10.0
        /// 分组卡片内部各设置行之间的竖向间距
        public static let CARD_ROW_SPACING: CGFloat = 8.0
        /// 分组标题与其下方卡片之间的竖向间距
        public static let SECTION_SPACING: CGFloat = 6.0
        /// 相邻分组卡片之间的竖向间距
        public static let SECTION_GAP: CGFloat = 10.0
        /// 设置面板滚动内容区的顶部外边距
        public static let PANEL_TOP_PADDING: CGFloat = 2.0
        /// 导航分段控件与下方内容区之间的间距
        public static let NAVIGATION_SPACING: CGFloat = 8.0
        /// 设置行点击反馈区的底部内边距
        public static let ROW_HIT_AREA_BOTTOM_PADDING: CGFloat = 4.0
        /// 设置行分隔线厚度
        public static let ROW_DIVIDER_HEIGHT: CGFloat = 1.0
        /// 列表行缩略图边长。图片和文件图标都放进这个正方形。
        public static let LIST_THUMB_SIZE: CGFloat = 36.0
        /// 设置行标签与右侧控件之间的水平间距
        public static let ROW_HORIZONTAL_SPACING: CGFloat = 6.0
        /// 设置行主标签与次级说明之间的竖向间距
        public static let ROW_LABEL_SUB_SPACING: CGFloat = 3.0
        /// 行内操作按钮水平内边距
        public static let ACTION_HORIZONTAL_PADDING: CGFloat = 6.0
        /// 行内操作按钮垂直内边距
        public static let ACTION_VERTICAL_PADDING: CGFloat = 2.0
        /// 快捷键键帽之间的间距
        public static let KEYCAP_SPACING: CGFloat = 2.0
        /// 快捷键键帽水平内边距
        public static let KEYCAP_HORIZONTAL_PADDING: CGFloat = 4.0
        /// 插件行图标尺寸
        public static let PLUGIN_ICON_FONT_SIZE: CGFloat = 11.0
        /// 空态引导卡片图标字号（全部插件被停用时由主槽位承载）
        public static let PLACEHOLDER_ICON_FONT_SIZE: CGFloat = 22.0
        /// 空态引导卡片图标与其下方文案之间的竖向间距
        public static let PLACEHOLDER_ICON_TEXT_SPACING: CGFloat = 8.0
        /// 输入框水平内边距
        public static let INPUT_HORIZONTAL_PADDING: CGFloat = 8.0
        /// 输入框垂直内边距
        public static let INPUT_VERTICAL_PADDING: CGFloat = 4.0
        /// 输入框圆角半径
        public static let INPUT_CORNER_RADIUS: CGFloat = 4.0
        /// 输入框默认宽度
        public static let INPUT_FIELD_WIDTH: CGFloat = 140.0
        
        // MARK: - 透明度度量
        /// 分组卡片底色白色不透明度
        public static let CARD_BACKGROUND_OPACITY: Double = 0.06
        /// 设置行分隔线白色不透明度
        public static let DIVIDER_OPACITY: Double = 0.1
        /// 主文字不透明度（设置行标签）
        public static let TEXT_PRIMARY_OPACITY: Double = 0.9
        /// 次文字不透明度（分组标题）
        public static let TEXT_SECONDARY_OPACITY: Double = 0.6
        /// 弱文字不透明度（数值与状态说明）
        public static let TEXT_TERTIARY_OPACITY: Double = 0.5
        /// 极弱文字不透明度（空态提示）
        public static let TEXT_DISABLED_OPACITY: Double = 0.35
        /// 行内操作按钮底色白色不透明度
        public static let ACTION_BACKGROUND_OPACITY: Double = 0.12
        /// 行内主操作按钮底色白色不透明度
        public static let ACTION_PROMINENT_BACKGROUND_OPACITY: Double = 0.22
        
        // MARK: - 字号度量
        /// 分组标题字号
        public static let GROUP_TITLE_FONT_SIZE: CGFloat = 11.0
        /// 设置行主标签字号
        public static let ROW_LABEL_FONT_SIZE: CGFloat = 12.0
        /// 设置行数值字号（等宽字体）
        public static let ROW_VALUE_FONT_SIZE: CGFloat = 11.0
        /// 设置行次级说明与行内按钮字号
        public static let ROW_HINT_FONT_SIZE: CGFloat = 10.0
        /// 仪表读数字号
        public static let READOUT_VALUE_FONT_SIZE: CGFloat = 16.0
        /// 波形统计图高度
        public static let WAVE_CHART_HEIGHT: CGFloat = 36.0
        /// 监控项名称列宽
        public static let FIGURE_LABEL_WIDTH: CGFloat = 28
        /// 横条高度
        public static let METER_BAR_HEIGHT: CGFloat = 6
        /// 各核细条高度
        public static let CORE_BAR_HEIGHT: CGFloat = 18
        /// 各核细条在占用极低时仍保留的可见高度
        public static let CORE_BAR_MIN_HEIGHT: CGFloat = 1
        /// 各核细条间距
        public static let CORE_BAR_SPACING: CGFloat = 2
        /// 监控项里的矮波形高度
        public static let COMPACT_WAVE_HEIGHT: CGFloat = 16
        /// 横条轨道白色不透明度
        public static let METER_TRACK_OPACITY: Double = 0.12
        /// 进程名列宽
        public static let FIGURE_NAME_WIDTH: CGFloat = 96
        /// 进程百分比列宽
        public static let FIGURE_PERCENT_WIDTH: CGFloat = 36
        /// 波形描边线宽
        public static let WAVE_STROKE_WIDTH: CGFloat = 1.5
        /// 波形填充在波峰处的不透明度
        public static let WAVE_FILL_PEAK_OPACITY: Double = 0.38
        /// 波形填充在基线处的不透明度
        public static let WAVE_FILL_FLOOR_OPACITY: Double = 0.02
        
        // MARK: - 语义色
        /// 授权通过状态色。与 `ColorPalette.STATUS_ACTIVE_GREEN` 同一处绿。
        public static let STATUS_GRANTED_COLOR = ColorPalette.STATUS_ACTIVE_GREEN
        /// 未授权警示色
        public static let STATUS_WARNING_COLOR = Color.orange
        /// 插件图标与品牌强调色（琥珀，唯一出处为 `ColorPalette.ACCENT`，此处仅同源引用）
        public static let ACCENT_COLOR = ColorPalette.ACCENT
    }

    /// 实心页底回退色。浮层工作台优先 `workbenchBackdrop`；岛体底座只用 `ColorPalette.BACKGROUND`。
    public enum Canvas {
        public static let page = FluidTheme.adaptiveColor(
            light: { NSColor(calibratedWhite: 0.96, alpha: 1) },
            dark: { NSColor.black }
        )
    }

    /// 三档墨色。说明取 `Panel.TEXT_TERTIARY_OPACITY`，高于禁用态。深色底用白字，浅色底用黑字。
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

    /// 表面。选中、发丝线与卡片底各只有一档，随外观解析。
    public enum Surface {
        /// 选中芯片、侧栏选中行。
        public static let selected = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Chrome.NAV_BACKGROUND_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Chrome.NAV_BACKGROUND_OPACITY) }
        )
        public static let hairline = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.DIVIDER_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.DIVIDER_OPACITY) }
        )
        /// 设置行输入底、列表面板卡片底。
        public static let card = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.CARD_BACKGROUND_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.CARD_BACKGROUND_OPACITY) }
        )
        /// 耳翼/芯片类浅底，度量同源 `Chrome.FACE_CARD_BACKGROUND_OPACITY`。
        public static let faceCard = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Chrome.FACE_CARD_BACKGROUND_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Chrome.FACE_CARD_BACKGROUND_OPACITY) }
        )
        /// 键帽与行内动作底，度量同源 `Panel.ACTION_BACKGROUND_OPACITY`。
        public static let action = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.ACTION_BACKGROUND_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.ACTION_BACKGROUND_OPACITY) }
        )
        /// 仪表轨道底，度量同源 `Panel.METER_TRACK_OPACITY`。
        public static let meterTrack = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Panel.METER_TRACK_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Panel.METER_TRACK_OPACITY) }
        )
        /// 选中井格/切换底，度量同源 `Chrome.SWITCH_ICON_BACKGROUND_OPACITY`。
        public static let switchWell = FluidTheme.adaptiveColor(
            light: { NSColor.black.withAlphaComponent(Chrome.SWITCH_ICON_BACKGROUND_OPACITY) },
            dark: { NSColor.white.withAlphaComponent(Chrome.SWITCH_ICON_BACKGROUND_OPACITY) }
        )
    }
}
