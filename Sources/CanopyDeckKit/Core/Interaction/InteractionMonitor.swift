import Foundation
import AppKit
import CoreGraphics

/// 交互与光标监控器：负责顶边缘唤出、悬停感知、点击/键盘收起、防抖以及屏幕下半部 0 CPU 节流熔断
///
/// **悬停意图的唯一所有者**。判定区域 = 本屏灵动岛胶囊交互矩形 ∪ 顶边缘唤出区，几何一律取自
/// `IslandLayoutEngine`。视图层严禁再自行判定 hover——两个判定源各自撤销对方的未决定时器，
/// 会让悬停展开被下一条鼠标事件立刻作废，表现为「只有点击能唤出」。
///
/// 点击与键盘收起**不属于悬停语义**：它们只向状态机投递离散事件（`expandByTap` / `collapseExplicitly`），
/// 绝不调用 `cancelPendingExpand` / `cancelPendingCollapse` 干预悬停定时器（见 AGENTS.md 3.2 I6）。
@MainActor
public final class InteractionMonitor {
    public static let shared = InteractionMonitor()
    
    /// Esc 键虚拟键码（`NSEvent.keyCode` 对 Esc 恒为 53）
    private static let ESCAPE_KEY_CODE: UInt16 = 53
    
    private var globalMonitor: Any?
    private var localMonitor: Any?
    /// 应用不在前台时，全局监视器收不到落在本面板上的 mouseMoved。只听不改的事件钩补这一段。
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var isRunning = false
    
    private var lastCheckTime: TimeInterval = 0
    /// 上一次光标所在屏：跨屏离开补发（I5）的唯一判据
    private var lastScreenDisplayID: CGDirectDisplayID?
    
    private let settingsStore: SettingsStore
    
    /// 依赖注入构造器（nil 时取全局单例，测试可注入替身；默认实参表达式非隔离域，故在隔离体内解析）
    /// 注意：IslandWindowCoordinator 与 ScreenManager 保持事件时惰性取用，
    /// 严禁在 init 注入——Coordinator 同样注入本监控器，双向 init 注入将造成单例初始化环
    init(settingsStore: SettingsStore? = nil) {
        self.settingsStore = settingsStore ?? .shared
    }
    
    /// 启动监听（幂等可重入：辅助功能权限补齐后再次调用自动升级全局监听）
    public func start() {
        // 辅助功能权限是全局鼠标/键盘监听的前置条件：未授权时系统静默丢弃全局事件，
        // 若照常注册将造成「看似在跑实则瘫痪」的隐性失效，因此显式分路处理
        if PermissionManager.checkAccessibility() {
            if globalMonitor == nil {
                globalMonitor = NSEvent.addGlobalMonitorForEvents(
                    matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]
                ) { [weak self] event in
                    // 事件监视器由主线程 RunLoop 派发，零开销断言隔离域
                    MainActor.assumeIsolated {
                        self?.handleEvent(event)
                    }
                }
            }
        } else if globalMonitor == nil {
            NSLog("CanopyDeck: 辅助功能权限未授予，全局碰顶感知挂起中，请在系统设置 > 隐私与安全性 > 辅助功能中授权")
        }
        
        if PermissionManager.checkAccessibility() {
            installBackgroundMoveTap()
        }
        
        // 本地事件监听（不依赖辅助功能权限，应用前台时即可工作）
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleEvent(event)
                }
                // 一律原样放行：本监控器只观察，绝不吞掉任何事件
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
        if let source = eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            eventTapSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }
    
    /// 点击展开稳定期结束：按当前光标重判悬停，不依赖下一次移动事件。
    func reevaluateHover() {
        samplePointerMovement(throttled: false)
    }
    
    /// 光标当前所在屏（落在任何屏幕之外时返回 nil，不猜测、不回退，见 AGENTS.md 2.4）
    private var pointerDisplayID: CGDirectDisplayID? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSPointInRect(mouseLocation, $0.frame) })?.displayID
    }
    
    private func handleEvent(_ event: NSEvent) {
        // 键盘与点击是离散显式事件，必须即时处理；仅移动采样按节流间隔去抖。
        // 严禁把点击并入移动节流：被节流吞掉的点击直接表现为「点了没反应」。
        switch event.type {
        case .keyDown:
            // 键盘事件无落屏信息，自身锚定光标所在屏（见 handleKeyDown）
            handleKeyDown(event)
            return
        default:
            break
        }
        
        // 后台移动已由事件钩采样。监视器再处理一次会把同一次移动算两遍。
        if event.type == .mouseMoved && !NSApp.isActive && eventTap != nil {
            return
        }
        if event.type == .mouseMoved {
            samplePointerMovement(throttled: true)
            return
        }
        
        let mouseLocation = NSEvent.mouseLocation
        let displayID = NSScreen.screens.first(where: { NSPointInRect(mouseLocation, $0.frame) })?.displayID
        
        // 跨屏离开必须补发（I5），且必须先于点击处理。该补发为幂等操作，对紧凑态与驻留态均安全。
        dispatchCrossScreenLeave(to: displayID)
        
        guard let displayID,
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let geom = ScreenManager.shared.geometry(for: displayID) else {
            return
        }
        
        let preferences = settingsStore.settings
        
        // 点击分流**必须早于熔断短路**：岛外点击收起在屏幕任意位置都成立，
        // 若先经熔断，屏幕下半部的点击会被丢弃，收起通路随即残缺。
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            handleClick(
                at: mouseLocation,
                machine: machine,
                geometry: geom,
                preferences: preferences
            )
        }
    }
    
    /// 移动采样。节流只熔断距离判定，跨屏离开补发仍先于节流执行。
    private func samplePointerMovement(throttled: Bool) {
        let mouseLocation = NSEvent.mouseLocation
        let displayID = NSScreen.screens.first(where: { NSPointInRect(mouseLocation, $0.frame) })?.displayID
        dispatchCrossScreenLeave(to: displayID)
        
        if throttled {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastCheckTime >= FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL else { return }
            lastCheckTime = now
        }
        
        guard let displayID,
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let geom = ScreenManager.shared.geometry(for: displayID) else {
            return
        }
        
        // 屏幕下半部熔断：岛体恒属吸顶常驻视口，光标落在视口底沿之下可安全视为离开。
        // 阈值必须取自几何，严禁改用屏幕高度比例，否则展开面板下半部会被误判为离开。
        let viewportFrame = IslandLayoutEngine.viewportFrame(for: geom)
        guard mouseLocation.y >= viewportFrame.minY else {
            machine.handleMouseLeave()
            return
        }
        
        updateHover(
            at: mouseLocation,
            machine: machine,
            geometry: geom,
            preferences: settingsStore.settings
        )
    }
    
    /// 只听 mouseMoved。应用在前台时不采样，避免和本地/全局监视器重复。
    private func installBackgroundMoveTap() {
        guard eventTap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<InteractionMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            monitor.reenableEventTap()
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .mouseMoved else { return Unmanaged.passUnretained(event) }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard !NSApp.isActive else { return }
                        monitor.samplePointerMovement(throttled: true)
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: userInfo
        ) else {
            NSLog("CanopyDeck: 后台鼠标移动采样未能建立，未聚焦时悬停唤出不可用")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        eventTapSource = source
    }
    
    private func reenableEventTap() {
        guard let eventTap else { return }
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }
    
    /// 光标落屏变化时向原屏补发一次离开（I5）
    private func dispatchCrossScreenLeave(to displayID: CGDirectDisplayID?) {
        defer { lastScreenDisplayID = displayID }
        guard let previous = lastScreenDisplayID, previous != displayID else { return }
        guard let machine = IslandWindowCoordinator.shared.stateMachine(for: previous) else { return }
        machine.handleMouseLeave()
    }
    
    /// 悬停语义的唯一判定点：移动事件只走这里
    private func updateHover(
        at location: CGPoint,
        machine: IslandStateMachine,
        geometry: NotchGeometry,
        preferences: UserSettings
    ) {
        let isInside = isCursorInsideIsland(
            location,
            geometry: geometry,
            machine: machine,
            preferences: preferences
        )
        let isInSummonZone = geometry.isPointInTopHotZone(
            location,
            enableExternalHotZone: preferences.enableExternalHotZone,
            externalHotZoneSpan: preferences.externalHotZoneSpan,
            externalHotZoneDepth: preferences.externalHotZoneDepth
        )
        let isHovering = isInside || isInSummonZone
        
        if isHovering {
            machine.handleMouseEnter()
        } else {
            // 移出即交给离开宽限定时器：紧凑态下等价于撤销未决展开，展开态下等价于启动收起宽限
            machine.handleMouseLeave()
        }
    }
    
    /// 点击语义：只处理「岛外点击收起」这一半，岛体内点击由视图手势承担（I2 / I6）
    private func handleClick(
        at location: CGPoint,
        machine: IslandStateMachine,
        geometry: NotchGeometry,
        preferences: UserSettings
    ) {
        // 点击岛外收起只在**展开态**生效（D7）：紧凑态下一律直接返回，不产生任何额外开销
        guard machine.currentState.isExpanded else { return }
        guard preferences.enableClickOutsideToCollapse else { return }
        // 岛体内点击交由命中测试后的视图手势分流（点控件 / 点空白区收起），此处只认领岛外
        guard !isCursorInsideIsland(
            location,
            geometry: geometry,
            machine: machine,
            preferences: preferences
        ) else {
            return
        }
        // 只收起、不吞事件：本监控器为观察型全局监听，点击照常下达给底层应用
        machine.collapseExplicitly()
    }
    
    /// 键盘语义：Esc 收起展开态。命令热键由系统级注册吞掉，不走这条观察型监视。
    private func handleKeyDown(_ event: NSEvent) {
        if PluginRegistry.shared.consumeShortcutCapture(event) {
            return
        }
        guard event.keyCode == Self.ESCAPE_KEY_CODE else { return }
        guard settingsStore.settings.enableEscapeToCollapse else { return }
        // Esc 属离散全局操作，锚定「光标当前所在屏」，与点击岛外收起同锚点；
        // 拿不到落屏（几何缺失/光标在屏外）一律不动，严禁猜测为某一屏（2.4）
        guard let displayID = pointerDisplayID,
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              machine.currentState.isExpanded else {
            return
        }
        machine.collapseExplicitly()
    }
    
    /// 光标是否落在本屏灵动岛胶囊的有效交互矩形内（全局 Cocoa 坐标，与 Hit-Test 同源同算）
    ///
    /// 耳翼收拢判定必须与渲染层取同一来源（`IslandSurface.compactWingVisibility(settings:)` 单一出处）：
    /// 任一处不同源，悬浮判定会落在早已不存在的区域上，表现为「肉眼看不见岛体却仍能被唤起」或反之。
    private func isCursorInsideIsland(
        _ mouseLocation: CGPoint,
        geometry: NotchGeometry,
        machine: IslandStateMachine,
        preferences: UserSettings
    ) -> Bool {
        guard let surface = IslandSurfaceResolver.shared.surface(for: machine.activeSurfaceID) else {
            return false
        }
        let wingVisibility = surface.compactWingVisibility(settings: preferences)
        let islandRect = IslandLayoutEngine.capsuleScreenRect(
            for: geometry,
            state: machine.currentState,
            expandedSize: surface.preferredExpandedSize,
            isAwakened: machine.isAwakened,
            showsLeadingWingContent: wingVisibility.leading,
            showsTrailingWingContent: wingVisibility.trailing
        )
        guard !islandRect.isEmpty else { return false }
        return islandRect.contains(mouseLocation)
    }
}
