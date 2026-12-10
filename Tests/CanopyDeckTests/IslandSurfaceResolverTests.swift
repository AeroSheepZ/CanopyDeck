import Foundation
import SwiftUI
import Testing
@testable import CanopyDeckKit

@Suite("IslandSurfaceResolver 插槽填充者解析测试")
struct IslandSurfaceResolverTests {
    
    /// 可控 Mock 面板：只声明契约必需项，用于验证解析
    @MainActor
    final class MockSurface: IslandSurface {
        let preferredExpandedSize = CGSize(width: 320, height: 200)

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
        let surface = MockSurface()
        resolver.registerBuiltin(surface, for: surfaceID)
        
        #expect(resolver.surface(for: surfaceID) === surface)
    }
    
    @Test("动态注销：注销后无法再解析")
    @MainActor
    func testDynamicUnregister() {
        let resolver = makeResolver()
        let id = IslandSurfaceID("com.canopydeck.dynamic.panel")
        resolver.registerBuiltin(MockSurface(), for: id)
        #expect(resolver.surface(for: id) != nil)

        resolver.unregister(id: id)
        #expect(resolver.surface(for: id) == nil)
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
