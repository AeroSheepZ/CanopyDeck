import Foundation
import SwiftUI
import Testing
import CanopyPluginSPI
@testable import CanopyDeckKit

@Suite("IslandSurfaceResolver 插槽填充者解析测试")
struct IslandSurfaceResolverTests {
    
    final class MockXPCService: CanopyPluginService, @unchecked Sendable {
        let descriptorResult: PluginDescriptor
        init(descriptor: PluginDescriptor) {
            self.descriptorResult = descriptor
        }
        func descriptor(apiVersion: Int) async throws -> PluginDescriptor { descriptorResult }
        func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult { PluginCommandResult() }
        func perform(action: PluginAction) async throws -> PluginCommandResult { PluginCommandResult() }
        func onExpand(displayID: UInt32) {}
        func onCollapse(displayID: UInt32) {}
        func shutdownRequest() {}
        func applyPreferences(values: PluginPreferenceValues) {}
    }
    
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
        let suiteName = "test.canopydeck.surface.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(userDefaults: defaults)
        let registry = PluginRegistry(settingsStore: store)
        return IslandSurfaceResolver(pluginLive: PluginLiveSurface(pluginRegistry: registry))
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
    
    @Test("PluginLiveSurface 展开默认是启动器，打开插件后才采用该插件画幅")
    @MainActor
    func testPluginLiveSurfaceAdaptsXPCSizeAndIndicator() async throws {
        let registry = PluginRegistry(settingsStore: SettingsStore(userDefaults: UserDefaults(suiteName: "test.size.\(UUID().uuidString)")!))
        let surface = PluginLiveSurface(pluginRegistry: registry)
        
        #expect(surface.preferredExpandedSize.width == FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH)
        #expect(surface.preferredExpandedSize.height == FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT)
        #expect(surface.compactLeadingView() == nil)
        
        let desc = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.ui", name: "UI Plugin", priority: .contextualMedia),
            preferredExpandedSize: PluginSize(width: 480, height: 260),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
        let service = MockXPCService(descriptor: desc)
        let instance = PluginProcessInstance(id: "xpc.ui", manifest: desc.manifest, service: service, debounceInterval: 0)
        instance.applyEngaged(true)
        instance.applySnapshot(PluginSnapshot(
            indicatorContent: PluginIndicatorContent(text: "50%", iconSystemName: "battery.50"),
            mainContent: .text("XPC Main View", style: PluginTextStyle())
        ))
        
        registry.register(instance)
        _ = try? await instance.handshake()
        
        #expect(surface.preferredExpandedSize.width == FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH)
        #expect(surface.compactLeadingView() != nil)
        #expect(surface.compactTrailingView() == nil)
        
        registry.openPlugin("xpc.ui")
        #expect(surface.preferredExpandedSize.width == 480)
        #expect(surface.preferredExpandedSize.height == 260)
        #expect(surface.compactLeadingView() != nil)
        
        let context = IslandSurfaceContext(displayID: 0, showSurface: { _ in })
        #expect(surface.expandedLeadingView(context: context) != nil)
        #expect(surface.expandedTrailingView(context: context) != nil)
    }
}
