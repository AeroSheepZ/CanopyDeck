import Foundation
import SwiftUI
import Testing
import CanopyPluginSPI
@testable import CanopyDeckKit

@Suite("CanopyPluginSPI 元数据与优先级测试")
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
}

