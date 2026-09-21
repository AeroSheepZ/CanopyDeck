import Foundation
import AppKit
import CoreGraphics

/// 交互与光标监控器：负责顶边缘碰顶唤醒、悬停感知、防抖以及屏幕下半部 0 CPU 节流熔断
///
/// **悬停意图的唯一所有者**。判定区域 = 本屏灵动岛胶囊交互矩形 ∪ 顶边缘唤醒热区，几何一律取自
/// `IslandLayoutEngine`。视图层严禁再自行判定 hover——两个判定源各自撤销对方的未决定时器，
/// 会让悬停展开被下一条鼠标事件立刻作废，表现为「只有点击能唤出」。
@MainActor
public final class InteractionMonitor {
    public static let shared = InteractionMonitor()
    
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isRunning = false
    
    private var lastCheckTime: TimeInterval = 0
    
    private let settingsStore: SettingsStore
    
    /// 依赖注入构造器（nil 时取全局单例，测试可注入替身；默认实参表达式非隔离域，故在隔离体内解析）
    /// 注意：IslandWindowCoordinator 与 ScreenManager 保持事件时惰性取用，
    /// 严禁在 init 注入——Coordinator 同样注入本监控器，双向 init 注入将造成单例初始化环
    init(settingsStore: SettingsStore? = nil) {
        self.settingsStore = settingsStore ?? .shared
    }
    
    /// 启动监听（幂等可重入：辅助功能权限补齐后再次调用自动升级全局监听）
    public func start() {
        // 辅助功能权限是全局鼠标监听的前置条件：未授权时系统静默丢弃全局事件，
        // 若照常注册将造成「看似在跑实则瘫痪」的隐性失效，因此显式分路处理
        if PermissionManager.checkAccessibility() {
            if globalMonitor == nil {
                globalMonitor = NSEvent.addGlobalMonitorForEvents(
                    matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]
                ) { [weak self] event in
                    // 事件监视器由主线程 RunLoop 派发，零开销断言隔离域
                    MainActor.assumeIsolated {
                        self?.handleMouseEvent(event)
                    }
                }
            }
        } else if globalMonitor == nil {
            NSLog("CanopyDeck: 辅助功能权限未授予，全局碰顶感知挂起中，请在系统设置 > 隐私与安全性 > 辅助功能中授权")
        }
        
        // 本地事件监听（不依赖辅助功能权限，应用前台时即可工作）
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleMouseEvent(event)
                }
                return event
            }
        }
        
        isRunning = true
    }
    
    /// 停止监听
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        if let g = globalMonitor {
            NSEvent.removeMonitor(g)
            globalMonitor = nil
        }
        if let l = localMonitor {
            NSEvent.removeMonitor(l)
            localMonitor = nil
        }
    }
    
    private func handleMouseEvent(_ event: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCheckTime >= FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL else { return }
        lastCheckTime = now
        
        let mouseLocation = NSEvent.mouseLocation
        
        // 查找光标当前所处的屏幕
        guard let screen = NSScreen.screens.first(where: { NSPointInRect(mouseLocation, $0.frame) }) else {
            return
        }
        
        let displayID = screen.displayID
        
        guard let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let geom = ScreenManager.shared.geometry(for: displayID) else {
            return
        }
        
        let preferences = settingsStore.settings
        
        // 屏幕下半部快速熔断（节约 CPU）：岛体恒属吸顶常驻视口，光标落在视口底沿之下时，
        // 本屏岛体任何形态（含全高展开面板）都不可能覆盖光标，故可安全短路为离开。
        // 严禁改用屏幕高度比例取阈值：展开面板高度可远超该比例带，会把面板下半部误判为离开，
        // 表现为光标在面板内下移即触发收起、下半屏控件无法操作。
        let viewportFrame = IslandLayoutEngine.viewportFrame(for: geom)
        guard mouseLocation.y >= viewportFrame.minY else {
            machine.handleMouseLeave()
            return
        }
        
        let isHovering = isCursorInsideIsland(mouseLocation, geometry: geom, machine: machine)
                                    || geom.isPointInTopHotZone(
                                        mouseLocation,
                                        enableExternalHotZone: preferences.enableExternalHotZone,
                                        externalHotZoneSpan: preferences.externalHotZoneSpan
                                    )
        
        if isHovering {
            if preferences.enableHoverToExpand {
                machine.handleMouseEnter()
            } else {
                // 悬停自动展开已关闭：仅抑制展开，光标仍在岛内时依旧不得收起
                machine.cancelPendingExpand()
                machine.cancelPendingCollapse()
            }
        } else {
            // 移出即交给离开宽限定时器：紧凑态下等价于撤销未决展开，展开态下等价于启动收起宽限
            machine.handleMouseLeave()
        }
    }
    
    /// 光标是否落在本屏灵动岛胶囊的有效交互矩形内（全局 Cocoa 坐标，与 Hit-Test 同源同算）
    private func isCursorInsideIsland(
        _ mouseLocation: CGPoint,
        geometry: NotchGeometry,
        machine: IslandStateMachine
    ) -> Bool {
        guard let surface = IslandSurfaceResolver.shared.surface(for: machine.activeSurfaceID) else {
            return false
        }
        let islandRect = IslandLayoutEngine.capsuleScreenRect(
            for: geometry,
            state: machine.currentState,
            expandedSize: surface.preferredExpandedSize,
            isAwakened: machine.isAwakened
        )
        guard !islandRect.isEmpty else { return false }
        return islandRect.contains(mouseLocation)
    }
}
