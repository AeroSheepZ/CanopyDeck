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
}
