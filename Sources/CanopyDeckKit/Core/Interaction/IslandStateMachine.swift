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
@Observable
@MainActor
public final class IslandStateMachine {
    public private(set) var currentState: IslandState = .compact
    
    private var expandWorkItem: DispatchWorkItem?
    private var collapseWorkItem: DispatchWorkItem?
    
    public let displayID: CGDirectDisplayID
    
    public init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }
    
    /// 鼠标移入热区：启动防抖定时器
    public func handleMouseEnter() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        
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
    
    /// 鼠标离开灵动岛：启动离开宽限定时器
    public func handleMouseLeave() {
        expandWorkItem?.cancel()
        expandWorkItem = nil
        
        guard currentState == .extended else { return }
        
        collapseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.currentState = .compact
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
        currentState = (currentState == .compact) ? .extended : .compact
    }
    
    /// 立即收起
    public func collapseNow() {
        expandWorkItem?.cancel()
        collapseWorkItem?.cancel()
        currentState = .compact
    }
}
