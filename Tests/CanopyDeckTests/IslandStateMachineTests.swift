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
        
        // 等待超过防抖时延 (HOVER_EXPAND_DELAY)
        try? await Task.sleep(nanoseconds: 200_000_000) // 200ms
        
        // 状态必须稳固保持在 compact，不得误展开
        #expect(machine.currentState == .compact)
    }
    
    @Test("验证 openSettings 直达设置面板与模态流转")
    @MainActor
    func testPresentationModes() {
        let machine = IslandStateMachine(displayID: 1)
        #expect(machine.currentState == .compact)
        #expect(machine.presentationMode == .plugin)
        
        // 直达设置
        machine.openSettings()
        #expect(machine.currentState == .extended)
        #expect(machine.presentationMode == .settings)
        
        // 切换回插件实况
        machine.showPlugin()
        #expect(machine.presentationMode == .plugin)
        #expect(machine.currentState == .extended)
        
        // 模态反转切换
        machine.togglePresentationMode()
        #expect(machine.presentationMode == .settings)
        machine.togglePresentationMode()
        #expect(machine.presentationMode == .plugin)
        
        // 展开设置态下立即收起，模态重置为 plugin
        machine.openSettings()
        #expect(machine.presentationMode == .settings)
        machine.collapseNow()
        #expect(machine.currentState == .compact)
        #expect(machine.presentationMode == .plugin)
    }
    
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
