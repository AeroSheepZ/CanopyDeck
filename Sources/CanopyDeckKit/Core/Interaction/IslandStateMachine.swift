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

/// 灵动岛展开态呈现模态
public enum IslandPresentationMode: Equatable, Sendable {
    /// 插件实况视图
    case plugin
    /// 灵动岛内嵌设置面板
    case settings
}

/// 状态机：负责防抖、时序与状态流转
@Observable
@MainActor
public final class IslandStateMachine {
    public private(set) var currentState: IslandState = .compact
    public private(set) var presentationMode: IslandPresentationMode = .plugin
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
    
    /// 取消未决的展开防抖定时器（例如光标快速划过顶边缘并在防抖期内移出）
    public func cancelPendingExpand() {
        expandWorkItem?.cancel()
        expandWorkItem = nil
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
            self.presentationMode = .plugin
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
        if currentState == .compact {
            currentState = .extended
            presentationMode = .plugin
        } else {
            currentState = .compact
            presentationMode = .plugin
        }
    }
    
    /// 展开并直达灵动岛内嵌设置面板
    public func openSettings() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        expandWorkItem?.cancel()
        expandWorkItem = nil
        presentationMode = .settings
        currentState = .extended
    }
    
    /// 切换回插件实况视图
    public func showPlugin() {
        presentationMode = .plugin
    }
    
    /// 在插件实况与设置面板之间切换
    public func togglePresentationMode() {
        presentationMode = (presentationMode == .plugin) ? .settings : .plugin
    }
    
    /// 立即收起
    public func collapseNow() {
        expandWorkItem?.cancel()
        collapseWorkItem?.cancel()
        currentState = .compact
        presentationMode = .plugin
    }
}
