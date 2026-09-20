import Foundation
import SwiftUI
import Testing
@testable import CanopyDeckKit

@Suite("PluginRegistry 插件注册与仲裁测试")
struct PluginRegistryTests {
    
    /// 可控 Mock 插件：优先级、实况状态与生命周期计数均可观测
    @MainActor
    final class MockPlugin: CanopyPlugin {
        let manifest: PluginManifest
        var engaged: Bool
        var expandCount = 0
        var collapseCount = 0
        let preferredExpandedSize = CGSize(width: 200, height: 60)
        
        init(id: String, priority: PluginPriority, engaged: Bool = true) {
            self.manifest = PluginManifest(id: id, name: id, priority: priority)
            self.engaged = engaged
        }
        
        var isEngaged: Bool { engaged }
        func compactLeadingView() -> AnyView? { nil }
        func compactTrailingView() -> AnyView? { nil }
        func expandedView() -> AnyView { AnyView(EmptyView()) }
        func onExpand() { expandCount += 1 }
        func onCollapse() { collapseCount += 1 }
    }
    
    @Test("注册后始终按优先级升序排列")
    @MainActor
    func testRegistrationKeepsPriorityAscending() {
        let registry = PluginRegistry()
        registry.register(MockPlugin(id: "p.high", priority: .physicalInteraction))
        registry.register(MockPlugin(id: "p.low", priority: .passiveStatus))
        registry.register(MockPlugin(id: "p.mid", priority: .contextualMedia))
        
        #expect(registry.allPlugins.map { $0.manifest.id } == ["p.low", "p.mid", "p.high"])
        #expect(registry.plugin(forID: "p.mid")?.manifest.priority == .contextualMedia)
        #expect(registry.plugin(forID: "p.missing") === nil)
        
        registry.unregister(pluginID: "p.mid")
        #expect(registry.allPlugins.map { $0.manifest.id } == ["p.low", "p.high"])
    }
    
    @Test("仲裁：持有实况内容的插件中优先级最高者胜出")
    @MainActor
    func testArbitrationPrefersHighestPriorityEngaged() {
        let registry = PluginRegistry()
        let low = MockPlugin(id: "p.low", priority: .passiveStatus)
        let mid = MockPlugin(id: "p.mid", priority: .contextualMedia)
        let high = MockPlugin(id: "p.high", priority: .physicalInteraction)
        registry.register(low)
        registry.register(mid)
        registry.register(high)
        
        #expect(registry.activePlugin?.manifest.id == "p.high")
        
        // 最高优先级插件无实况时，次高优先级 engaged 插件胜出
        high.engaged = false
        #expect(registry.activePlugin?.manifest.id == "p.mid")
    }
    
    @Test("仲裁：全部无实况时回落最低优先级常驻插件")
    @MainActor
    func testArbitrationFallsBackToLowestPriority() {
        let registry = PluginRegistry()
        let low = MockPlugin(id: "p.low", priority: .passiveStatus, engaged: false)
        let high = MockPlugin(id: "p.high", priority: .physicalInteraction, engaged: false)
        registry.register(low)
        registry.register(high)
        
        #expect(registry.activePlugin?.manifest.id == "p.low")
    }
    
    @Test("生命周期引用计数：展开计数 0→1 派发 onExpand，1→0 向同一插件闭环派发 onCollapse")
    @MainActor
    func testLifecycleReferenceCounting() {
        let registry = PluginRegistry()
        let plugin = MockPlugin(id: "p.main", priority: .contextualMedia)
        registry.register(plugin)
        
        // 第一块屏展开：0→1 派发 onExpand
        registry.noteIslandExpansionDidChange(isExpanded: true)
        #expect(plugin.expandCount == 1)
        #expect(plugin.collapseCount == 0)
        
        // 第二块屏展开：计数 1→2 不重复派发
        registry.noteIslandExpansionDidChange(isExpanded: true)
        #expect(plugin.expandCount == 1)
        
        // 一块屏收起：计数 2→1 仍不派发 onCollapse
        registry.noteIslandExpansionDidChange(isExpanded: false)
        #expect(plugin.collapseCount == 0)
        
        // 全部收起：1→0 闭环派发 onCollapse
        registry.noteIslandExpansionDidChange(isExpanded: false)
        #expect(plugin.collapseCount == 1)
        
        // 多余的收起上报幂等，不产生负计数与重复派发
        registry.noteIslandExpansionDidChange(isExpanded: false)
        #expect(plugin.collapseCount == 1)
    }
}
