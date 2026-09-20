import Foundation
import AppKit
import CoreGraphics

/// 交互与光标监控器：负责顶边缘碰顶唤醒、防抖以及屏幕下半部 0 CPU 节流熔断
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
        
        let screenFrame = screen.frame
        let displayID = screen.displayID
        
        // 屏幕中下半部快速熔断（节约 CPU）：光标位于顶部监听带之下时不执行后续计算
        let upperBandThreshold = screenFrame.maxY - (screenFrame.height * NotchGeometry.TOP_EDGE_FUSE_BAND_RATIO)
        guard mouseLocation.y >= upperBandThreshold else {
            return
        }
        
        // 计算距离屏幕顶边缘的距离
        let distanceToTop = screenFrame.maxY - mouseLocation.y
        
        guard let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let geom = ScreenManager.shared.geometry(for: displayID) else {
            return
        }
        
        // 碰顶热区判断
        if distanceToTop <= NotchGeometry.TOP_EDGE_HOT_ZONE_THRESHOLD {
            if geom.hasPhysicalNotch {
                // 刘海屏：只要在顶部或接近刘海区碰顶，即可唤醒
                machine.handleMouseEnter()
            } else {
                // 外接平直屏：尊重用户热区唤出开关
                guard settingsStore.settings.enableExternalHotZone else { return }
                // 外接平直屏：中央受限热区碰顶唤醒
                let centerX = screenFrame.midX
                let halfSpan = NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN / 2.0
                if abs(mouseLocation.x - centerX) <= halfSpan {
                    machine.handleMouseEnter()
                }
            }
        }
    }
}
