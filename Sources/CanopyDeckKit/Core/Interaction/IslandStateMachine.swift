import Foundation
import Observation
import CoreGraphics

/// 灵动岛主交互状态
public enum IslandState: Equatable, Sendable {
    /// 紧凑胶囊态（贴合物理刘海或外接屏待命）
    case compact
    /// 展开交互态（展示卡片面板）
    case extended
    
    public var isExpanded: Bool {
        return self == .extended
    }
}

/// 状态机：负责防抖、时序与状态流转
///
/// 只认识「紧凑 / 展开」与「当前由哪个插槽填充者接手」，**不认识任何具体面板身份**：
/// 面板身份一律以 `IslandSurfaceID` 表达，由插槽填充者注册中心解析，状态机自身不做任何面板名判定。
@Observable
@MainActor
public final class IslandStateMachine {
    public private(set) var currentState: IslandState = .compact
    /// 当前激活的插槽填充者标识（默认回落插件实况通道）
    public private(set) var activeSurfaceID: IslandSurfaceID = .pluginLive
    /// 冷启动流体唤醒就绪标记（单一真实源：驱动首帧硬件刘海遮蔽与展翼拉伸，按屏持久记忆）
    public private(set) var isAwakened: Bool = false
    
    private var expandWorkItem: DispatchWorkItem?
    private var collapseWorkItem: DispatchWorkItem?
    
    public let displayID: CGDirectDisplayID
    
    public init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }
    
    /// 标记当前屏幕的灵动岛已完成冷启动流体唤醒
    public func markAwakened() {
        self.isAwakened = true
    }
    
    /// 鼠标移入热区：启动防抖定时器
    public func handleMouseEnter() {
        cancelPendingCollapse()
        
        guard currentState == .compact else { return }
        
        expandWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.currentState = .extended
        }
        self.expandWorkItem = work
        // 延迟取用户配置（默认值由 FluidTheme.Timing.HOVER_EXPAND_DELAY 派生，单一来源不断链）
        let expandDelay = TimeInterval(SettingsStore.shared.settings.hoverExpandDelayMs) / 1000.0
        DispatchQueue.main.asyncAfter(
            deadline: .now() + expandDelay,
            execute: work
        )
    }
    
    /// 取消未决的展开防抖定时器（例如光标快速划过顶边缘并在防抖期内移出）
    public func cancelPendingExpand() {
        expandWorkItem?.cancel()
        expandWorkItem = nil
    }
    
    /// 取消未决的收起宽限定时器（光标仍停留在灵动岛内时保持展开）
    ///
    /// 与 `cancelPendingExpand` 成对：悬停意图的进与出各有一个可撤销的未决定时器，
    /// 二者只由悬停意图的唯一所有者调用，严禁出现第二个判定源各自撤销对方。
    public func cancelPendingCollapse() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
    }
    
    /// 鼠标离开灵动岛：启动离开宽限定时器
    ///
    /// 收起时把插槽填充者复位到插件实况通道：下次唤出永远从用户的常驻面孔开始，
    /// 不会残留上一次浏览的面板。
    public func handleMouseLeave() {
        expandWorkItem?.cancel()
        expandWorkItem = nil
        
        guard currentState == .extended else { return }
        
        collapseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.currentState = .compact
            self.activeSurfaceID = .pluginLive
        }
        self.collapseWorkItem = work
        // 宽限取用户配置（默认值由 FluidTheme.Timing.COLLAPSE_DELAY 派生，单一来源不断链）
        let collapseDelay = TimeInterval(SettingsStore.shared.settings.collapseDelayMs) / 1000.0
        DispatchQueue.main.asyncAfter(
            deadline: .now() + collapseDelay,
            execute: work
        )
    }
    
    /// 手动切换（点击胶囊时触发）
    public func toggle() {
        expandWorkItem?.cancel()
        collapseWorkItem?.cancel()
        activeSurfaceID = .pluginLive
        currentState = (currentState == .compact) ? .extended : .compact
    }
    
    /// 展开并直达指定插槽填充者
    public func showSurface(_ id: IslandSurfaceID) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        expandWorkItem?.cancel()
        expandWorkItem = nil
        activeSurfaceID = id
        currentState = .extended
    }
    
    /// 立即收起
    public func collapseNow() {
        expandWorkItem?.cancel()
        collapseWorkItem?.cancel()
        currentState = .compact
        activeSurfaceID = .pluginLive
    }
}
