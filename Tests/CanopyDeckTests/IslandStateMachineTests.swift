import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("IslandStateMachine 交互状态机测试")
struct IslandStateMachineTests {
    
    @Test("验证初始状态为 compact 紧凑态")
    @MainActor
    func testInitialState() {
        let machine = IslandStateMachine(displayID: 1)
        #expect(machine.currentState == .compact)
        #expect(machine.currentState.isExpanded == false)
        #expect(machine.displayID == 1)
    }
    
    @Test("验证 toggle 手动切换")
    @MainActor
    func testToggle() {
        let machine = IslandStateMachine(displayID: 1)
        #expect(machine.currentState == .compact)
        
        machine.toggle()
        #expect(machine.currentState == .extended)
        #expect(machine.currentState.isExpanded == true)
        
        machine.toggle()
        #expect(machine.currentState == .compact)
        #expect(machine.currentState.isExpanded == false)
    }
    
    @Test("验证 collapseNow 强制立接收起")
    @MainActor
    func testCollapseNow() {
        let machine = IslandStateMachine(displayID: 1)
        machine.toggle()
        #expect(machine.currentState == .extended)
        
        machine.collapseNow()
        #expect(machine.currentState == .compact)
        
        // 已经在 compact 下再次 collapseNow 幂等
        machine.collapseNow()
        #expect(machine.currentState == .compact)
    }
    
    @Test("验证防抖期间快速划过移出，取消未决展开")
    @MainActor
    func testCancelPendingExpand() async {
        let machine = IslandStateMachine(displayID: 1)
        #expect(machine.currentState == .compact)
        
        // 模拟碰顶进入防抖
        machine.handleMouseEnter()
        
        // 模拟快速划过热区，立即触发移出取消
        machine.cancelPendingExpand()
        
        // 等待超过防抖时延上限（SettingsLimits.HOVER_EXPAND_DELAY_MS.upperBound）
        try? await Task.sleep(nanoseconds: Self.HOVER_SETTLE_NANOSECONDS)
        
        // 状态必须稳固保持在 compact，不得误展开
        #expect(machine.currentState == .compact)
    }
    
    @Test("验证 showSurface 直达指定面板与收起后身份复位")
    @MainActor
    func testSurfaceSwitching() {
        let machine = IslandStateMachine(displayID: 1)
        let testSurfaceID = IslandSurfaceID("com.canopydeck.test.panel")
        #expect(machine.currentState == .compact)
        #expect(machine.activeSurfaceID == .pluginLive)
        
        // 直达指定插槽填充者
        machine.showSurface(testSurfaceID)
        #expect(machine.currentState == .extended)
        #expect(machine.activeSurfaceID == testSurfaceID)
        
        // 收起后必须复位到插件实况通道，绝不残留上次浏览的面板
        machine.collapseNow()
        #expect(machine.currentState == .compact)
        #expect(machine.activeSurfaceID == .pluginLive)
        
        // 手动 toggle 同样复位
        machine.showSurface(testSurfaceID)
        #expect(machine.activeSurfaceID == testSurfaceID)
        machine.toggle()
        #expect(machine.currentState == .compact)
        #expect(machine.activeSurfaceID == .pluginLive)
    }
    
    @Test("验证离开宽限可被悬停撤销，撤销后确实不收起")
    @MainActor
    func testCancelPendingCollapse() async {
        let machine = IslandStateMachine(displayID: 1)
        machine.toggle()
        #expect(machine.currentState == .extended)
        
        // 光标离开又立刻回到岛内：离开宽限被撤销，必须保持展开
        machine.handleMouseLeave()
        machine.cancelPendingCollapse()
        try? await Task.sleep(nanoseconds: Self.COLLAPSE_SETTLE_NANOSECONDS)
        #expect(machine.currentState == .extended)
        
        // 真实离开且不撤销：超过最大可配宽限后必须收起
        machine.handleMouseLeave()
        try? await Task.sleep(nanoseconds: Self.COLLAPSE_SETTLE_NANOSECONDS)
        #expect(machine.currentState == .compact)
    }
    
    /// 等待时长一律取偏好可配区间上限之上，确保结论与用户当前偏好取值无关
    private static let HOVER_SETTLE_NANOSECONDS = UInt64((SettingsLimits.HOVER_EXPAND_DELAY_MS.upperBound + 200)) * 1_000_000
    private static let COLLAPSE_SETTLE_NANOSECONDS = UInt64((SettingsLimits.COLLAPSE_DELAY_MS.upperBound + 300)) * 1_000_000
    
    @Test("验证 isAwakened 唤醒标记与多屏隔离")
    @MainActor
    func testAwakenedState() {
        let machine1 = IslandStateMachine(displayID: 1)
        let machine2 = IslandStateMachine(displayID: 2)
        
        #expect(machine1.isAwakened == false)
        #expect(machine2.isAwakened == false)
        
        machine1.markAwakened()
        #expect(machine1.isAwakened == true)
        #expect(machine2.isAwakened == false)
    }
}
