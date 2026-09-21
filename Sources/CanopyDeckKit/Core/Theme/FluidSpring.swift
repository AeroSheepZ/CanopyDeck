import SwiftUI

/// CanopyDeck 核心视觉度量与动画曲线常量
public enum FluidTheme {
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
        /// 展开态设置面板宽度
        public static let SETTINGS_EXPANDED_WIDTH: CGFloat = 420.0
        /// 展开态设置面板高度
        public static let SETTINGS_EXPANDED_HEIGHT: CGFloat = 380.0
        /// 物理刘海硬件下方的呼吸间距（内容安全避让）
        public static let NOTCH_CONTENT_SPACING: CGFloat = 8.0
        /// 外接平直屏吸顶展开卡片顶部安全边距
        public static let FLAT_CONTENT_TOP_PADDING: CGFloat = 10.0
        /// 紧凑态在物理刘海两翼延伸的单侧耳翼跨度
        public static let EAR_WING_SPAN: CGFloat = 52.0
        /// 耳翼外侧边缘避让边距
        public static let WING_OUTER_PADDING: CGFloat = 8.0
        /// 耳翼靠硬件刘海侧呼吸边距
        public static let WING_INNER_PADDING: CGFloat = 6.0
        /// 展开态卡片内容水平内边距
        public static let EXPANDED_HORIZONTAL_PADDING: CGFloat = 14.0
        /// 展开态卡片底部内边距
        public static let EXPANDED_BOTTOM_PADDING: CGFloat = 12.0
        /// 平直外接屏展开态顶部控制栏高度
        public static let FLAT_HEADER_HEIGHT: CGFloat = 30.0
        /// 常驻吸顶视口最大宽度（充裕容纳展开态卡片与设置面板）
        public static let MAX_VIEWPORT_WIDTH: CGFloat = 640.0
        /// 常驻吸顶视口固定高度（充裕容纳展开态卡片与设置面板）
        public static let VIEWPORT_HEIGHT: CGFloat = 440.0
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
    }
    
    /// 颜色与渐变
    public enum ColorPalette {
        /// 纯黑实体吸光底座，杜绝刘海反光露白
        public static let BACKGROUND = Color(red: 0.05, green: 0.05, blue: 0.05)
        /// 浅色微光外描边渐变
        public static let BORDER_GRADIENT = LinearGradient(
            colors: [
                Color.white.opacity(0.18),
                Color.white.opacity(0.06),
                Color.white.opacity(0.02)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
    
    /// 视图与过渡缩放比例
    public enum Scale {
        /// 未唤醒隐匿态耳翼部件初始微缩放比例
        public static let UNCONCEALED_WING: CGFloat = 0.7
        /// 展开态主内容视口入场缩放比例
        public static let EXPANDED_CONTENT_ENTRY: CGFloat = 0.96
        /// 紧凑态文本自适应最小缩放比例（杜绝直接尾部截断）
        public static let COMPACT_TEXT_MIN_SCALE: CGFloat = 0.85
    }
    
    /// 原生 Apple 级物理弹簧阻尼曲线
    public enum Animation {
        /// 极速响应流体变形弹簧 (用于主面板宽高拉伸)
        public static let FLUID_SPRING = SwiftUI.Animation.spring(
            response: 0.32,
            dampingFraction: 0.82,
            blendDuration: 0.1
        )
        /// 退出与淡出过渡曲线
        public static let SMOOTH_EASE = SwiftUI.Animation.easeInOut(duration: 0.22)
    }
    
    /// 防抖时序
    public enum Timing {
        /// 鼠标移入碰顶热区后的意图识别防抖延迟 (秒)
        public static let HOVER_EXPAND_DELAY: TimeInterval = 0.12
        /// 鼠标移出灵动岛后的离开缓冲宽限 (秒)
        public static let COLLAPSE_DELAY: TimeInterval = 0.35
        /// 鼠标事件节流间隔（20ms 对应 50Hz，远足以灵敏捕捉顶边缘）
        public static let MOUSE_THROTTLE_INTERVAL: TimeInterval = 0.02
        /// 启动唤醒展翅动画触发微延迟（确保首帧在刘海硬件遮挡区完成静默上屏）
        public static let WAKEUP_ANIMATION_DELAY: TimeInterval = 0.08
    }
}
