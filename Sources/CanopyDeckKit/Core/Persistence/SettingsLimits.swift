import Foundation

/// 用户偏好设置项的取值边界与步进（界面控件与偏好校验的唯一出处）
public enum SettingsLimits {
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
    /// 语义：该屏顶部中央这条水平带宽内、高度小于 `FLAT_TOP_EDGE_HOT_ZONE_THRESHOLD` 的区域即唤出区。
    /// 屏上不留任何可见物（见 AGENTS.md 3.2 I1），故本跨度只决定「多大范围能唤出」，不涉及可见目标尺寸。
    public static let EXTERNAL_HOT_ZONE_SPAN: ClosedRange<Int> = 120...560
    /// 平直外接屏顶部唤出区跨度步进（点）
    public static let EXTERNAL_HOT_ZONE_SPAN_STEP: Int = 20
}
