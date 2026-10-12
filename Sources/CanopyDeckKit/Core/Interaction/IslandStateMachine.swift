import Foundation
import Observation
import CoreGraphics

/// 灵动岛主交互状态
public enum IslandState: Equatable, Sendable {
    /// 紧凑胶囊态（贴合物理刘海）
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
    /// 从紧凑进入展开时通知外壳。菜单栏甲板用它关掉自己，避免两面同时铺开
    public var onBecameExpanded: (() -> Void)?
    /// 甲板开着时挡住悬停展开。状态项就在顶边唤出区里，不挡的话甲板刚打开就会被岛盖掉。
    public var suspendHoverExpand = false
    public private(set) var currentState: IslandState = .compact {
        didSet {
            guard currentState.isExpanded, !oldValue.isExpanded else { return }
            onBecameExpanded?()
        }
    }
    /// 当前激活的插槽填充者标识（默认回落插件实况通道）
    public private(set) var activeSurfaceID: IslandSurfaceID = .pluginLive
    /// 冷启动流体唤醒就绪标记（单一真实源：驱动首帧硬件刘海遮蔽与展翼拉伸，按屏持久记忆）
    public private(set) var isAwakened: Bool = false
    /// 程序化显式唤出后的驻留标记
    ///
    /// 托盘菜单 / 系统入口唤出面板时，用户正与托盘交互，光标不可能停在灵动岛内。
    /// 若无此标记，悬停感知会按「光标未悬停」启动收起宽限，面板在数百毫秒后自行消失，
    /// 表现为「点托盘打开设置，鼠标还没移过去就没了」。
    ///
    /// **只服务程序化唤出**（`showSurface` / `showSurfaceFromPlugin` / `toggle` 的展开分支 / `presentTransient`）：
    /// 点击与悬停唤出**一律不设驻留**，否则「点击展开后光标已移开」将没有任何采样点能清除它，
    /// 面板会永久钉死在展开态（见 AGENTS.md 3.2 I4）。
    public private(set) var isPinned: Bool = false
    /// 显式收起后的悬停展开抑制标记（不是独立状态，而是 `compact` 上的一个标记）
    ///
    /// 用户显式收起（点击、点岛外、Esc、托盘切换）时光标必然仍在交互区内，若无此抑制，
    /// 悬停规则会在数十毫秒后把面板重新展开，观感就是「点了没反应 / 点不动」。
    /// 抑制只生效一个「在场周期」：光标离开交互区域一次即解除（见 AGENTS.md 3.2 I3）。
    public private(set) var isHoverSuppressed: Bool = false
    /// 本次收起是显式收起。悬停收起不置位。视图层消费后清空返回栈。
    public private(set) var explicitCollapsePending = false
    /// 点击展开的稳定期结束。悬停所有者用它按当前光标重判，状态机自己不读鼠标。
    var onClickExpandSettled: (() -> Void)?
    
    private var expandWorkItem: DispatchWorkItem?
    private var collapseWorkItem: DispatchWorkItem?
    private var settleWorkItem: DispatchWorkItem?
    /// 轻提示的定时收起。光标进入、显式收起或其他展开入口都会取消它。
    private var transientWorkItem: DispatchWorkItem?
    /// 当前这条轻提示展开到的面板。定时到点时只有仍停在这块面板上才收起。
    private var transientSurfaceID: IslandSurfaceID?
    /// 点击展开后的短窗口。这段时间里，若还没确认光标在岛内，悬停离开不排收起。
    private var isClickExpandSettling = false
    /// 本轮在场里已经收到过进入。有了它，离开就是真的移出，不再被稳定期挡住。
    private var hoverInsideConfirmed = false
    
    public let displayID: CGDirectDisplayID
    
    public init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }
    
    /// 标记当前屏幕的灵动岛已完成冷启动流体唤醒
    public func markAwakened() {
        self.isAwakened = true
    }
    
    /// 光标进入本屏交互区（岛内或顶部唤出区）：启动防抖定时器
    public func handleMouseEnter() {
        hoverInsideConfirmed = true
        // 光标已抵达岛内：解除程序化驻留，交还给常规悬停语义（此后移出才会收起）
        isPinned = false
        // 轻提示被光标接管后不再定时收起，改由离开宽限收起
        cancelTransient()
        cancelPendingCollapse()
        
        // 抑制态只挡悬停展开，不挡「光标在场」这一事实：光标仍在岛内时绝不收起
        guard !isHoverSuppressed else { return }
        guard !suspendHoverExpand else { return }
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
    
    /// 光标离开本屏交互区：启动离开宽限定时器
    ///
    /// 收起时把插槽填充者复位到插件实况通道：下次唤出永远从用户的常驻面孔开始，
    /// 不会残留上一次浏览的面板。本方法亦是「跨屏离开补发」（AGENTS.md 3.2 I5）的落点，
    /// 故抑制态的解除统一在此收口。
    public func handleMouseLeave() {
        // 点击刚把岛展开、光标尚未被确认在岛内：这一拍多半是激活后补发的离开，先不收起。
        // 已经确认在岛内的离开不受影响，点击展开后移开仍会收起。
        if isClickExpandSettling && !hoverInsideConfirmed {
            return
        }
        hoverInsideConfirmed = false
        // 抑制只生效一个「在场周期」：光标离开交互区一次即解除，此后悬停恢复常规唤出
        isHoverSuppressed = false
        
        // 驻留期间一律不自动收起：程序化唤出的面板必须等用户真正接管后才走常规收起逻辑
        guard !isPinned else { return }
        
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
    
    /// 点击紧凑胶囊：立即展开
    ///
    /// 点击是与悬停**对称的完整通路**的一半（另一半是 `collapseExplicitly`），且属显式操作：
    /// ① 立即可穿透抑制态；② **不设驻留**——光标离开即按常规收起。
    public func expandByTap() {
        cancelPendingExpand()
        cancelPendingCollapse()
        cancelTransient()
        isHoverSuppressed = false
        activeSurfaceID = .pluginLive
        currentState = .extended
        isPinned = false
        beginClickExpandSettle()
    }
    
    /// 显式收起（点击展开态空白区 / 点击岛外 / Esc）
    ///
    /// 收起后进入抑制态：光标此刻必然仍在交互区内，不抑制则悬停规则会立刻把面板重新展开。
    public func collapseExplicitly() {
        let wasExpanded = currentState.isExpanded
        collapseNow()
        isHoverSuppressed = true
        if wasExpanded {
            explicitCollapsePending = true
        }
    }
    
    /// 取走「这次收起是显式收起」标记。悬停收起返回 false，返回栈因此保留。
    public func consumeExplicitCollapse() -> Bool {
        let pending = explicitCollapsePending
        explicitCollapsePending = false
        return pending
    }
    
    /// 程序化切换（托盘菜单项与全局快捷键）
    ///
    /// 展开分支设驻留（用户此时正与托盘交互，光标不在岛内）；收起分支走显式收起语义（含抑制态）。
    public func toggle() {
        if currentState.isExpanded {
            collapseExplicitly()
        } else {
            cancelPendingExpand()
            cancelPendingCollapse()
            cancelTransient()
            activeSurfaceID = .pluginLive
            currentState = .extended
            isPinned = true
        }
    }
    
    private func applyExtendedSurface(_ id: IslandSurfaceID, clearSuppression: Bool) {
        cancelPendingExpand()
        cancelPendingCollapse()
        cancelTransient()
        if clearSuppression {
            // 程序化直达属显式操作：抑制态不得阻挡，一并清除
            isHoverSuppressed = false
        }
        activeSurfaceID = id
        currentState = .extended
        // 系统入口直达面板属程序化唤出，必须驻留
        isPinned = true
    }
    
    /// 展开并直达指定插槽填充者
    public func showSurface(_ id: IslandSurfaceID) {
        applyExtendedSurface(id, clearSuppression: true)
    }
    
    /// 插件请求专用展开路径（C2 决策）：
    /// 设驻留并展开到目标面板，但严禁触碰 `isHoverSuppressed`，不对抗用户刚显式收起的意图
    public func showSurfaceFromPlugin(_ id: IslandSurfaceID) {
        applyExtendedSurface(id, clearSuppression: false)
    }
    
    /// 定时驻留：展开到指定面板，到点后若仍驻留在该面板则收起。
    ///
    /// 不触碰 `isHoverSuppressed`。到点收起走 `collapseNow`，不置抑制，也不标记显式收起。
    /// 光标进入会取消定时并解除驻留，之后按悬停离开收起。
    public func presentTransient(_ id: IslandSurfaceID) {
        cancelPendingExpand()
        cancelPendingCollapse()
        cancelTransient()
        activeSurfaceID = id
        currentState = .extended
        isPinned = true
        transientSurfaceID = id
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.transientSurfaceID == id,
                  self.activeSurfaceID == id,
                  self.isPinned,
                  self.currentState.isExpanded else {
                return
            }
            self.collapseNow()
        }
        transientWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + FluidTheme.Timing.TOAST_DISPLAY_DURATION,
            execute: work
        )
    }
    
    /// 取消轻提示的定时收起。不改变当前展开状态。
    private func cancelTransient() {
        transientWorkItem?.cancel()
        transientWorkItem = nil
        transientSurfaceID = nil
    }
    
    /// 立即收起（不置抑制态：程序化/工具性收起，如显示器拔出与测试夹具）
    public func collapseNow() {
        expandWorkItem?.cancel()
        expandWorkItem = nil
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        cancelTransient()
        settleWorkItem?.cancel()
        settleWorkItem = nil
        isClickExpandSettling = false
        currentState = .compact
        activeSurfaceID = .pluginLive
        isPinned = false
    }
    
    /// 点击展开后的短窗口。还没确认光标在岛内时，悬停离开不排收起；结束时交给悬停所有者重判。
    private func beginClickExpandSettle() {
        isClickExpandSettling = true
        settleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isClickExpandSettling = false
            self.settleWorkItem = nil
            self.onClickExpandSettled?()
        }
        settleWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + FluidTheme.Timing.CLICK_EXPAND_SETTLE,
            execute: work
        )
    }
}
