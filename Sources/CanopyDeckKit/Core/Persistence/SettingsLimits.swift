import Foundation

/// 用户偏好设置项的取值边界与步进（界面控件与偏好校验的唯一出处）
public enum SettingsLimits {
    /// 启动器同时展示的常驻摘要上限。搜索框下方放不下更多卡片。
    public static let LAUNCHER_RESIDENT_LIMIT = 2

    /// 悬停展开延迟可调区间（毫秒）
    public static let HOVER_EXPAND_DELAY_MS: ClosedRange<Int> = 40...600
    /// 悬停展开延迟步进（毫秒）
    public static let HOVER_EXPAND_DELAY_STEP_MS: Int = 10
    /// 收起宽限缓冲可调区间（毫秒）
    public static let COLLAPSE_DELAY_MS: ClosedRange<Int> = 100...1200
    /// 收起宽限缓冲步进（毫秒）
    public static let COLLAPSE_DELAY_STEP_MS: Int = 20
    /// 平直外接屏顶部唤出区跨度可调区间（点）
    ///
    /// 语义：该屏顶部中央这条水平带宽内、高度小于热区深度的区域即唤出区。
    /// 下限派生自 `NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN`（等效紧凑胶囊宽，单一来源不断链）：
    /// 热区永不窄于紧凑态，保证外接屏悬停命中带与内建屏一致。
    /// 屏上不留任何可见物（见 AGENTS.md 3.2 I1），故本跨度只决定「多大范围能唤出」，不涉及可见目标尺寸。
    public static let EXTERNAL_HOT_ZONE_SPAN: ClosedRange<Int> =
        Int(NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN)...560
    /// 平直外接屏顶部唤出区跨度步进（点）
    public static let EXTERNAL_HOT_ZONE_SPAN_STEP: Int = 20
    /// 平直外接屏顶部唤出区高度（深度）可调区间（点）
    ///
    /// 高度方向与宽度方向独立可调，默认值派生自 `NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_HEIGHT`
    /// （估算物理刘海高），使热区高度与紧凑态胶囊的「刘海高」语义一致。
    public static let EXTERNAL_HOT_ZONE_DEPTH: ClosedRange<Int> = 8...48
    /// 平直外接屏顶部唤出区高度（深度）步进（点）
    public static let EXTERNAL_HOT_ZONE_DEPTH_STEP: Int = 4
}
