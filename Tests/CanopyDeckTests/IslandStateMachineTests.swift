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
    
    @Test("验证点击紧凑胶囊立即展开且不设驻留")
    @MainActor
    func testExpandByTap() {
        let machine = IslandStateMachine(displayID: 1)
        #expect(machine.currentState == .compact)
        
        machine.expandByTap()
        #expect(machine.currentState == .extended)
        #expect(machine.currentState.isExpanded == true)
        // 点击唤出**不得**设驻留：否则「点击展开后光标已移开」将没有任何采样点能清除它
        #expect(machine.isPinned == false)
    }
    
    @Test("回归守卫：点击展开后光标移开必须收起（点击态曾被永久钉死在展开态）")
    @MainActor
    func testTapExpandStillCollapsesOnLeave() async {
        let machine = IslandStateMachine(displayID: 1)
        machine.handleMouseEnter()
        machine.expandByTap()
        #expect(machine.currentState == .extended)
        
        // 光标离开：点击唤出不设驻留，故必须走常规收起宽限
        machine.handleMouseLeave()
        try? await Task.sleep(nanoseconds: Self.COLLAPSE_SETTLE_NANOSECONDS)
        #expect(machine.currentState == .compact)
    }
    
    @Test("验证显式收起后抑制悬停再展开，离开交互区一次即解除抑制")
    @MainActor
    func testExplicitCollapseSuppressesHoverExpandExactlyOnePresenceCycle() async {
        let machine = IslandStateMachine(displayID: 1)
        // 光标在岛内 → 点击展开 → 点击空白区显式收起
        machine.handleMouseEnter()
        machine.expandByTap()
        machine.collapseExplicitly()
        #expect(machine.currentState == .compact)
        #expect(machine.isHoverSuppressed == true)
        
        // 光标仍停在交互区内时，下一帧悬停采样不得把面板重新展开（观感即「点了没反应」）
        machine.handleMouseEnter()
        try? await Task.sleep(nanoseconds: Self.HOVER_SETTLE_NANOSECONDS)
        #expect(machine.currentState == .compact)
        
        // 光标离开一次：抑制解除，悬停恢复常规唤出
        machine.handleMouseLeave()
        #expect(machine.isHoverSuppressed == false)
        machine.handleMouseEnter()
        try? await Task.sleep(nanoseconds: Self.HOVER_SETTLE_NANOSECONDS)
        #expect(machine.currentState == .extended)
    }
    
    @Test("显式展开必须穿透抑制态：抑制期间点击胶囊仍立即展开")
    @MainActor
    func testExpandByTapPiercesSuppression() {
        let machine = IslandStateMachine(displayID: 1)
        machine.expandByTap()
        machine.collapseExplicitly()
        #expect(machine.isHoverSuppressed == true)
        
        machine.expandByTap()
        #expect(machine.currentState == .extended)
        #expect(machine.isHoverSuppressed == false)
    }
    
    @Test("验证程序化唤出后面板驻留：未接管前不自动收起，光标接管后恢复常规收起")
    @MainActor
    func testPinnedAfterProgrammaticPresent() async throws {
        let machine = IslandStateMachine(displayID: 1)
        machine.showSurface(IslandSurfaceID("com.canopydeck.surface.settings"))
        #expect(machine.currentState == .extended)
        #expect(machine.isPinned == true)
        
        // 光标未抵达岛内（点托盘的典型情形）：不得启动收起宽限，面板必须驻留
        machine.handleMouseLeave()
        try await Task.sleep(for: .milliseconds(1600))
        #expect(machine.currentState == .extended)
        #expect(machine.isPinned == true)
        
        // 光标抵达即接管：解除驻留，此后移出按收起宽限正常收起
        machine.handleMouseEnter()
        #expect(machine.isPinned == false)
        machine.handleMouseLeave()
        try await Task.sleep(for: .milliseconds(1600))
        #expect(machine.currentState == .compact)
    }
    
    @Test("验证程序化切换（托盘/快捷键）展开驻留，收起即解除驻留")
    @MainActor
    func testPinnedAfterProgrammaticToggle() {
        let machine = IslandStateMachine(displayID: 1)
        machine.toggle()
        #expect(machine.currentState == .extended)
        #expect(machine.isPinned == true)
        
        machine.toggle()
        #expect(machine.currentState == .compact)
        #expect(machine.isPinned == false)
        // 托盘切换的收起分支与其余显式收起同义：必须置抑制态，否则菜单栏（顶边唤出区）内
        // 光标会让面板立刻重新弹出
        #expect(machine.isHoverSuppressed == true)
    }
    
    @Test("驻留的两条独立出路均可解除：显式收起 与 光标接管后离开")
    @MainActor
    func testPinnedHasTwoIndependentReleases() async {
        let machine = IslandStateMachine(displayID: 1)
        
        // 出路一：显式收起（点击岛外 / Esc 的落点）
        machine.showSurface(IslandSurfaceID("com.canopydeck.surface.settings"))
        #expect(machine.isPinned == true)
        machine.collapseExplicitly()
        #expect(machine.currentState == .compact)
        #expect(machine.isPinned == false)
        
        // 出路二：光标进入岛内接管后再离开
        machine.showSurface(IslandSurfaceID("com.canopydeck.surface.settings"))
        #expect(machine.isPinned == true)
        machine.handleMouseEnter()
        #expect(machine.isPinned == false)
        machine.handleMouseLeave()
        try? await Task.sleep(nanoseconds: Self.COLLAPSE_SETTLE_NANOSECONDS)
        #expect(machine.currentState == .compact)
    }
    
    @Test("验证 collapseNow 强制立接收起")
    @MainActor
    func testCollapseNow() {
        let machine = IslandStateMachine(displayID: 1)
        machine.expandByTap()
        #expect(machine.currentState == .extended)
        
        machine.collapseNow()
        #expect(machine.currentState == .compact)
        // 程序化/工具性收起不置抑制态（只有显式收起才抑制悬停）
        #expect(machine.isHoverSuppressed == false)
        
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
        // 模拟真实点击胶囊：光标先悬停进入岛内，随后点击展开（点击唤出不设驻留）
        machine.handleMouseEnter()
        machine.expandByTap()
        #expect(machine.currentState == .extended)
        #expect(machine.isPinned == false)
        // 点击后光标仍停在岛内：下一帧悬停感知即接管
        machine.handleMouseEnter()
        #expect(machine.isPinned == false)
        #expect(machine.isHoverSuppressed == false)
        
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
    
    @Test("验证 showSurfaceFromPlugin 展开并设驻留，且严禁触碰 isHoverSuppressed (C2 决策)")
    @MainActor
    func testShowSurfaceFromPlugin() {
        let machine = IslandStateMachine(displayID: 1)
        
        // 1. 用户显式收起进入抑制态
        machine.expandByTap()
        machine.collapseExplicitly()
        #expect(machine.currentState == .compact)
        #expect(machine.isHoverSuppressed == true)
        
        // 2. 插件程序化唤出（C2 专用通道）
        let targetSurface = IslandSurfaceID("com.canopydeck.plugin.media")
        machine.showSurfaceFromPlugin(targetSurface)
        
        #expect(machine.currentState == .extended)
        #expect(machine.activeSurfaceID == targetSurface)
        #expect(machine.isPinned == true, "程序化唤出后必须设驻留")
        #expect(machine.isHoverSuppressed == true, "严禁触碰 isHoverSuppressed 避免与用户 Esc 意图对抗")
    }
}
