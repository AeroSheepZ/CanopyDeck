import Foundation
import SwiftUI
import Testing
@testable import CanopyDeckKit

@Suite("IslandSurfaceResolver 插槽填充者解析测试")
struct IslandSurfaceResolverTests {
    
    /// 可控 Mock 面板：只声明契约必需项，用于验证解析与切换入口聚合
    @MainActor
    final class MockSurface: IslandSurface {
        let displayName: String
        let preferredExpandedSize = CGSize(width: 320, height: 200)
        
        init(displayName: String) {
            self.displayName = displayName
        }
        
        func expandedMainView(context: IslandSurfaceContext) -> AnyView { AnyView(EmptyView()) }
    }
    
    /// 可控 Mock 可切换面板：额外声明切换按钮图标与名称
    @MainActor
    final class MockSwitchableSurface: IslandSwitchableSurface {
        let displayName: String
        let switchIconSystemName: String
        let preferredExpandedSize = CGSize(width: 420, height: 450)
        
        init(displayName: String, switchIconSystemName: String) {
            self.displayName = displayName
            self.switchIconSystemName = switchIconSystemName
        }
        
        func expandedMainView(context: IslandSurfaceContext) -> AnyView { AnyView(EmptyView()) }
    }
    
    /// 构造注入隔离偏好仓储的解析中心：避免读到全局 UserDefaults 中的真实偏好
    @MainActor
    private func makeResolver() -> IslandSurfaceResolver {
        IslandSurfaceResolver(pluginLive: PluginLiveSurface(kernel: Kernel()))
    }
    
    @Test("插件实况通道内建可解析，无需任何登记")
    @MainActor
    func testPluginLiveChannelIsBuiltIn() {
        let resolver = makeResolver()
        #expect(resolver.surface(for: .pluginLive) != nil)
    }
    
    @Test("未登记的面板标识 Fail-Fast 返回 nil，绝不回退到其他面板")
    @MainActor
    func testUnknownSurfaceFailsFast() {
        let resolver = makeResolver()
        #expect(resolver.surface(for: IslandSurfaceID("com.canopydeck.unknown")) == nil)
    }
    
    @Test("登记后按标识解析到同一实例")
    @MainActor
    func testRegisteredSurfaceIsResolved() {
        let resolver = makeResolver()
        let surfaceID = IslandSurfaceID("com.canopydeck.test.panel")
        let surface = MockSurface(displayName: "测试面板")
        resolver.registerBuiltin(surface, for: surfaceID)
        
        #expect(resolver.surface(for: surfaceID) === surface)
    }
    
    @Test("切换入口只聚合声明了可切换契约的面板，并排除当前面板自身")
    @MainActor
    func testSwitchableSurfacesAggregation() {
        let resolver = makeResolver()
        let plainID = IslandSurfaceID("com.canopydeck.test.plain")
        let switchableA = IslandSurfaceID("com.canopydeck.test.a")
        let switchableB = IslandSurfaceID("com.canopydeck.test.b")
        
        resolver.registerBuiltin(MockSurface(displayName: "不可切换"), for: plainID)
        resolver.registerBuiltin(MockSwitchableSurface(displayName: "面板甲", switchIconSystemName: "a.circle"), for: switchableA)
        resolver.registerBuiltin(MockSwitchableSurface(displayName: "面板乙", switchIconSystemName: "b.circle"), for: switchableB)
        
        let fromPlain = resolver.switchableSurfaces(excluding: plainID)
        #expect(fromPlain.map(\.id) == [switchableA, switchableB])
        #expect(fromPlain.map(\.name) == ["面板甲", "面板乙"])
        #expect(fromPlain.map(\.iconSystemName) == ["a.circle", "b.circle"])
        
        // 排除自身：从面板甲出发不得再列出面板甲
        let fromSwitchableA = resolver.switchableSurfaces(excluding: switchableA)
        #expect(fromSwitchableA.map(\.id) == [switchableB])
    }
    
    @Test("插件实况通道不做自我暴露：它不在可切换面板之列，只能被显式跳转")
    @MainActor
    func testPluginLiveIsNotListedAsSwitchable() {
        let resolver = makeResolver()
        let switchableID = IslandSurfaceID("com.canopydeck.test.panel")
        resolver.registerBuiltin(MockSwitchableSurface(displayName: "面板", switchIconSystemName: "gear"), for: switchableID)
        
        // 从插件实况通道出发可看到已登记面板
        #expect(resolver.switchableSurfaces(excluding: .pluginLive).map(\.id) == [switchableID])
        // 从面板出发不包含插件实况通道（它并非「另一个面板」，而是常驻通道）
        #expect(resolver.switchableSurfaces(excluding: switchableID).isEmpty)
    }
    
    @Test("动态注销：注销后无法再解析且从切换入口排除")
    @MainActor
    func testDynamicUnregister() {
        let resolver = makeResolver()
        let id = IslandSurfaceID("com.canopydeck.dynamic.panel")
        resolver.registerBuiltin(MockSwitchableSurface(displayName: "动态面板", switchIconSystemName: "star"), for: id)
        #expect(resolver.surface(for: id) != nil)
        #expect(resolver.switchableSurfaces(excluding: .pluginLive).map(\.id) == [id])
        
        resolver.unregister(id: id)
        #expect(resolver.surface(for: id) == nil)
        #expect(resolver.switchableSurfaces(excluding: .pluginLive).isEmpty)
    }
    
    @Test("按插件批量注销命令面板：目标插件命令全部清理，其余面板不受干扰")
    @MainActor
    func testUnregisterCommandsForPluginID() {
        let resolver = makeResolver()
        let cmdA1 = IslandSurfaceID("com.canopydeck.surface.command.pluginA.c1")
        let cmdA2 = IslandSurfaceID("com.canopydeck.surface.command.pluginA.c2")
        let cmdB1 = IslandSurfaceID("com.canopydeck.surface.command.pluginB.c1")
        
        resolver.registerBuiltin(MockSwitchableSurface(displayName: "A1", switchIconSystemName: "1.circle"), for: cmdA1)
        resolver.registerBuiltin(MockSwitchableSurface(displayName: "A2", switchIconSystemName: "2.circle"), for: cmdA2)
        resolver.registerBuiltin(MockSwitchableSurface(displayName: "B1", switchIconSystemName: "3.circle"), for: cmdB1)
        
        #expect(resolver.surface(for: cmdA1) != nil)
        #expect(resolver.surface(for: cmdA2) != nil)
        #expect(resolver.surface(for: cmdB1) != nil)
        
        resolver.unregisterCommands(forPluginID: "pluginA")
        #expect(resolver.surface(for: cmdA1) == nil)
        #expect(resolver.surface(for: cmdA2) == nil)
        #expect(resolver.surface(for: cmdB1) != nil)
    }
    
    @Test("没有状态时耳翼为空，展开画幅仍是信号架尺寸")
    @MainActor
    func testStatusShelfWithoutStatuses() {
        let surface = PluginLiveSurface(kernel: Kernel())
        #expect(surface.preferredExpandedSize.width == FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH)
        #expect(surface.compactLeadingView() == nil)
        #expect(surface.compactTrailingView() == nil)
    }
}
