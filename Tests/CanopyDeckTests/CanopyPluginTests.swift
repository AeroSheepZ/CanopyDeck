import Foundation
import SwiftUI
import Testing
@testable import CanopyDeckKit

@Suite("CanopyPlugin 插件 SPI 协议测试")
struct CanopyPluginTests {
    
    @Test("验证插件优先级排序与元数据完整性")
    func testPluginManifestAndPriority() {
        let p1 = PluginPriority.passiveStatus
        let p2 = PluginPriority.contextualMedia
        let p3 = PluginPriority.physicalInteraction
        
        #expect(p1 < p2)
        #expect(p2 < p3)
        #expect(p1.rawValue == 100)
        #expect(p2.rawValue == 200)
        #expect(p3.rawValue == 300)
        
        let manifest = PluginManifest(
            id: "test.plugin",
            name: "Test",
            description: "Desc",
            iconSystemName: "star",
            priority: .contextualMedia
        )
        #expect(manifest.id == "test.plugin")
        #expect(manifest.name == "Test")
        #expect(manifest.priority == .contextualMedia)
    }
    
    @Test("验证 BuiltinDemoPlugin 视图与生命周期流转")
    @MainActor
    func testBuiltinDemoPluginLifecycle() {
        let plugin = BuiltinDemoPlugin.shared
        
        #expect(plugin.manifest.id == "com.canopydeck.core")
        #expect(plugin.preferredExpandedSize.width > 0)
        #expect(plugin.preferredExpandedSize.height > 0)
        
        // 验证视图生成非空
        #expect(plugin.compactLeadingView() != nil)
        #expect(plugin.compactTrailingView() != nil)
        
        // 验证展开与收起生命周期状态响应
        #expect(plugin.isExpandedState == false)
        plugin.onExpand()
        #expect(plugin.isExpandedState == true)
        plugin.onCollapse()
        #expect(plugin.isExpandedState == false)
    }
    
    final class MockDefaultPlugin: CanopyPlugin {
        let manifest = PluginManifest(id: "mock.default", name: "Mock")
        let preferredExpandedSize = CGSize(width: 200, height: 60)
        func compactLeadingView() -> AnyView? { nil }
        func compactTrailingView() -> AnyView? { nil }
        func expandedView() -> AnyView { AnyView(EmptyView()) }
    }
    
    @Test("验证遵循默认协议实现的插件生命周期安全调用")
    @MainActor
    func testDefaultPluginProtocolSafety() {
        let mock = MockDefaultPlugin()
        // 验证调用默认协议扩展的 onExpand/onCollapse 不抛异常且正常结束
        mock.onExpand()
        mock.onCollapse()
        #expect(mock.manifest.name == "Mock")
    }
}
