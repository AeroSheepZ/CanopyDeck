import Foundation
import SwiftUI
import Testing
import CanopyPluginSPI
@testable import CanopyDeckKit

@Suite("PluginRegistry 插件注册与仲裁测试")
struct PluginRegistryTests {
    
    final class MockXPCService: CanopyPluginService, @unchecked Sendable {
        let descriptorResult: PluginDescriptor
        var expandCount = 0
        var collapseCount = 0
        
        init(descriptor: PluginDescriptor) {
            self.descriptorResult = descriptor
        }
        
        func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
            descriptorResult
        }
        func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
            PluginCommandResult()
        }
        func perform(action: PluginAction) async throws -> PluginCommandResult {
            PluginCommandResult()
        }
        var expandDisplays: [UInt32] = []
        var collapseDisplays: [UInt32] = []
        var shutdownCount = 0
        
        func onExpand(displayID: UInt32) {
            expandDisplays.append(displayID)
        }
        func onCollapse(displayID: UInt32) {
            collapseDisplays.append(displayID)
        }
        func shutdownRequest() {
            shutdownCount += 1
        }
        func applyPreferences(values: PluginPreferenceValues) {}
    }
    
    @MainActor
    private func makeInstance(id: String, priority: PluginPriority, engaged: Bool = true) -> (PluginProcessInstance, MockXPCService) {
        let desc = PluginDescriptor(
            manifest: PluginManifest(id: id, name: id, priority: priority),
            preferredExpandedSize: PluginSize(width: 200, height: 60),
            apiVersion: 1
        )
        let service = MockXPCService(descriptor: desc)
        let instance = PluginProcessInstance(id: id, manifest: desc.manifest, service: service, debounceInterval: 0)
        instance.applyEngaged(engaged)
        return (instance, service)
    }
    
    /// 构造注入隔离偏好仓储的注册表：避免插件启用状态污染全局 UserDefaults 与其他用例
    @MainActor
    private func makeRegistry() -> PluginRegistry {
        let suiteName = "test.canopydeck.registry.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return PluginRegistry(settingsStore: SettingsStore(userDefaults: defaults))
    }
    
    @Test("注册后始终按优先级升序排列")
    @MainActor
    func testRegistrationKeepsPriorityAscending() {
        let registry = makeRegistry()
        registry.register(makeInstance(id: "p.high", priority: .physicalInteraction).0)
        registry.register(makeInstance(id: "p.low", priority: .passiveStatus).0)
        registry.register(makeInstance(id: "p.mid", priority: .contextualMedia).0)
        
        #expect(registry.xpcPlugins.map { $0.id } == ["p.low", "p.mid", "p.high"])
        #expect(registry.plugin(forID: "p.mid")?.manifest?.priority == .contextualMedia)
        #expect(registry.plugin(forID: "p.missing") == nil)
        
        registry.unregister(pluginID: "p.mid")
        #expect(registry.xpcPlugins.map { $0.id } == ["p.low", "p.high"])
    }
    
    @Test("仲裁：持有实况内容的插件中优先级最高者胜出")
    @MainActor
    func testArbitrationPrefersHighestPriorityEngaged() {
        let registry = makeRegistry()
        let low = makeInstance(id: "p.low", priority: .passiveStatus).0
        let mid = makeInstance(id: "p.mid", priority: .contextualMedia).0
        let high = makeInstance(id: "p.high", priority: .physicalInteraction).0
        registry.register(low)
        registry.register(mid)
        registry.register(high)
        
        #expect(registry.activePlugin?.id == "p.high")
        
        // 最高优先级插件无实况时，次高优先级 engaged 插件胜出
        high.applyEngaged(false)
        #expect(registry.activePlugin?.id == "p.mid")
    }
    
    @Test("仲裁：零面孔铁律，全部无实况时坚决返回 nil")
    @MainActor
    func testArbitrationZeroFaceInvariantWhenNoPluginEngaged() {
        let registry = makeRegistry()
        let low = makeInstance(id: "p.low", priority: .passiveStatus, engaged: false).0
        let high = makeInstance(id: "p.high", priority: .physicalInteraction, engaged: false).0
        registry.register(low)
        registry.register(high)
        
        #expect(registry.activePlugin == nil)
    }
    
    @Test("仲裁：停用插件退出竞争，全部停用时 Fail-Fast 返回 nil")
    @MainActor
    func testDisabledPluginExcludedFromArbitration() {
        let registry = makeRegistry()
        let low = makeInstance(id: "p.low", priority: .passiveStatus).0
        let high = makeInstance(id: "p.high", priority: .physicalInteraction).0
        registry.register(low)
        registry.register(high)
        
        // 初始两插件均启用，仍由优先级仲裁决定
        #expect(registry.isEnabled(pluginID: "p.high"))
        #expect(registry.enabledPlugins.map { $0.id } == ["p.low", "p.high"])
        #expect(registry.activePlugin?.id == "p.high")
        
        // 停用最高优先级插件后回落至次高优先级
        registry.setEnabled(false, forPluginID: "p.high")
        #expect(!registry.isEnabled(pluginID: "p.high"))
        #expect(registry.enabledPlugins.map { $0.id } == ["p.low"])
        #expect(registry.activePlugin?.id == "p.low")
        
        // 停用全部插件：激活仲裁无候选，Fail-Fast 返回 nil
        registry.setEnabled(false, forPluginID: "p.low")
        #expect(registry.enabledPlugins.isEmpty)
        #expect(registry.activePlugin?.id == nil)
        
        // 重新启用后恢复仲裁，且注册列表始终保留全量插件
        registry.setEnabled(true, forPluginID: "p.high")
        #expect(registry.xpcPlugins.count == 2)
        #expect(registry.activePlugin?.id == "p.high")
    }
    
    @Test("生命周期引用计数：展开计数 0→1 派发 onExpand，1→0 向同一插件闭环派发 onCollapse")
    @MainActor
    func testLifecycleReferenceCounting() {
        let registry = makeRegistry()
        let (plugin, service) = makeInstance(id: "p.main", priority: .contextualMedia)
        registry.register(plugin)
        
        // 第一块屏展开：0→1 派发 onExpand
        registry.noteIslandExpansionDidChange(isExpanded: true, displayID: 1)
        #expect(service.expandDisplays == [1])
        #expect(service.collapseDisplays.isEmpty)
        
        // 第二块屏展开：计数 1→2 不重复派发
        registry.noteIslandExpansionDidChange(isExpanded: true, displayID: 2)
        #expect(service.expandDisplays == [1])
        
        // 一块屏收起：计数 2→1 仍不派发 onCollapse
        registry.noteIslandExpansionDidChange(isExpanded: false, displayID: 2)
        #expect(service.collapseDisplays.isEmpty)
        
        // 全部收起：1→0 闭环派发 onCollapse
        registry.noteIslandExpansionDidChange(isExpanded: false, displayID: 1)
        #expect(service.collapseDisplays == [1])
        
        // 多余的收起上报幂等，不产生负计数与重复派发
        registry.noteIslandExpansionDidChange(isExpanded: false, displayID: 1)
        #expect(service.collapseDisplays == [1])
    }
    
    // MARK: - XPC 插件实例治理测试
    
    @Test("XPC 插件版本协商：版本匹配成功注册，不匹配 Fail-Fast 拒载并降级")
    @MainActor
    func testXPCVersionNegotiation() async throws {
        let registry = makeRegistry()
        
        // 1. 版本匹配：握手成功
        let validDesc = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.valid", name: "Valid XPC", priority: .passiveStatus),
            preferredExpandedSize: PluginSize(width: 300, height: 100),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
        let validService = MockXPCService(descriptor: validDesc)
        let validInstance = PluginProcessInstance(id: "xpc.valid", service: validService, debounceInterval: 0)
        
        let loadedDesc = try await registry.loadPlugin(instance: validInstance)
        #expect(loadedDesc.manifest.id == "xpc.valid")
        #expect(validInstance.manifest?.name == "Valid XPC")
        #expect(!validInstance.isDegraded)
        #expect(registry.xpcPlugins.contains(where: { $0.id == "xpc.valid" }))
        
        // 2. 版本不匹配：Fail-Fast 抛出错误并自动降级熔断
        let invalidDesc = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.mismatch", name: "Mismatch XPC", priority: .passiveStatus),
            preferredExpandedSize: PluginSize(width: 300, height: 100),
            apiVersion: 999
        )
        let invalidService = MockXPCService(descriptor: invalidDesc)
        let invalidInstance = PluginProcessInstance(id: "xpc.mismatch", service: invalidService, debounceInterval: 0)
        
        await #expect(throws: CanopyPluginXPCError.versionMismatch) {
            try await registry.loadPlugin(instance: invalidInstance)
        }
        #expect(invalidInstance.isDegraded)
        #expect(!registry.enabledPlugins.contains(where: { $0.id == "xpc.mismatch" }))
    }
    
    @Test("XPC 插件崩溃限次治理与熔断降级（Fail-Fast）")
    @MainActor
    func testXPCCrashLimitAndDegradation() {
        let desc = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.crash", name: "Crashing XPC", priority: .contextualMedia),
            preferredExpandedSize: PluginSize(width: 200, height: 80),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
        let service = MockXPCService(descriptor: desc)
        let instance = PluginProcessInstance(id: "xpc.crash", service: service, maxCrashCount: 3, crashWindowSeconds: 30, debounceInterval: 0)
        
        // 模拟接收快照
        instance.applySnapshot(PluginSnapshot(mainContent: .text("test", style: PluginTextStyle())))
        #expect(instance.currentSnapshot != nil)
        
        let now = Date()
        // 第一次崩溃：未达限次，允许重试
        #expect(instance.recordCrash(at: now) == true)
        #expect(!instance.isDegraded)
        
        // 第二次崩溃：未达限次，允许重试
        #expect(instance.recordCrash(at: now.addingTimeInterval(5)) == true)
        #expect(!instance.isDegraded)
        
        // 第三次崩溃：触发限次阈值（3次），熔断降级
        #expect(instance.recordCrash(at: now.addingTimeInterval(10)) == false)
        #expect(instance.isDegraded)
        #expect(instance.currentSnapshot == nil)
        #expect(instance.isEngaged == false)
    }
    
    @Test("XPC 插件仲裁：持有实况优先、无实况零面孔、停用与降级退出竞争")
    @MainActor
    func testXPCArbitration() {
        let registry = makeRegistry()
        
        let desc1 = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.p1", name: "P1", priority: .passiveStatus),
            preferredExpandedSize: PluginSize(width: 100, height: 50),
            apiVersion: 1
        )
        let desc2 = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.p2", name: "P2", priority: .contextualMedia),
            preferredExpandedSize: PluginSize(width: 100, height: 50),
            apiVersion: 1
        )
        let desc3 = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.p3", name: "P3", priority: .physicalInteraction),
            preferredExpandedSize: PluginSize(width: 100, height: 50),
            apiVersion: 1
        )
        
        let inst1 = PluginProcessInstance(id: "xpc.p1", manifest: desc1.manifest, service: MockXPCService(descriptor: desc1), debounceInterval: 0)
        let inst2 = PluginProcessInstance(id: "xpc.p2", manifest: desc2.manifest, service: MockXPCService(descriptor: desc2), debounceInterval: 0)
        let inst3 = PluginProcessInstance(id: "xpc.p3", manifest: desc3.manifest, service: MockXPCService(descriptor: desc3), debounceInterval: 0)
        
        registry.register(inst1)
        registry.register(inst2)
        registry.register(inst3)
        
        // 初始均无实况：零面孔铁律返回 nil
        #expect(registry.activePlugin == nil)
        
        // inst2 产生实况：胜出
        inst2.applyEngaged(true)
        #expect(registry.activePlugin?.id == "xpc.p2")
        
        // inst3 产生更高优先级实况：inst3 胜出
        inst3.applyEngaged(true)
        #expect(registry.activePlugin?.id == "xpc.p3")
        
        // inst3 熔断降级：自动退出竞争，回落回 inst2
        inst3.markDegraded()
        #expect(registry.activePlugin?.id == "xpc.p2")
        
        // 停用 inst2：退出竞争，inst1 无实况故返回 nil
        registry.setEnabled(false, forPluginID: "xpc.p2")
        #expect(registry.activePlugin == nil)
        
        // inst1 产生实况：inst1 胜出
        inst1.applyEngaged(true)
        #expect(registry.activePlugin?.id == "xpc.p1")
    }
    
    @Test("XPC 插件生命周期派发支持多屏引用计数，契约不感知 displayID")
    @MainActor
    func testXPCLifecycleReferenceCounting() {
        let registry = makeRegistry()
        let desc = PluginDescriptor(
            manifest: PluginManifest(id: "xpc.display", name: "Display XPC", priority: .contextualMedia),
            preferredExpandedSize: PluginSize(width: 100, height: 50),
            apiVersion: 1
        )
        let mockService = MockXPCService(descriptor: desc)
        let instance = PluginProcessInstance(id: "xpc.display", service: mockService, debounceInterval: 0)
        instance.applyEngaged(true)
        registry.register(instance)
        
        // 屏幕 1 展开：0→1 触发 onExpand(displayID: 1)
        registry.noteIslandExpansionDidChange(isExpanded: true, displayID: 1)
        #expect(mockService.expandDisplays == [1])
        #expect(mockService.collapseDisplays.isEmpty)
        
        // 屏幕 2 展开：1→2 计数增加，不重复触发
        registry.noteIslandExpansionDidChange(isExpanded: true, displayID: 2)
        #expect(mockService.expandDisplays == [1])
        
        // 屏幕 1 收起：2→1 计数减少，不触发 onCollapse
        registry.noteIslandExpansionDidChange(isExpanded: false, displayID: 1)
        #expect(mockService.collapseDisplays.isEmpty)
        
        // 屏幕 2 收起：1→0 闭环触发 onCollapse(displayID: 2)
        registry.noteIslandExpansionDidChange(isExpanded: false, displayID: 2)
        #expect(mockService.collapseDisplays == [2])
    }
    
    @Test("热键冲突显式上报至 onHotKeyConflict 回调 (Fail-Fast，杜绝静默吞掉)")
    @MainActor
    func testHotKeyConflictReportedViaCallback() async throws {
        let registry = makeRegistry()
        var reportedConflict: GlobalHotKeyError?
        registry.onHotKeyConflict = { conflict in
            reportedConflict = conflict
        }
        
        // 插件 1 注册 cmd+shift+x
        let desc1 = PluginDescriptor(
            manifest: PluginManifest(id: "p1", name: "P1", priority: .contextualMedia),
            commands: [PluginCommand(id: "c1", name: "C1", shortcut: "cmd+shift+x")],
            preferredExpandedSize: PluginSize(width: 100, height: 50),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
        let inst1 = PluginProcessInstance(id: "p1", service: MockXPCService(descriptor: desc1), debounceInterval: 0)
        _ = try await registry.loadPlugin(instance: inst1)
        #expect(reportedConflict == nil)
        
        // 插件 2 注册相同的快捷键（shift+cmd+x，等价冲突）
        let desc2 = PluginDescriptor(
            manifest: PluginManifest(id: "p2", name: "P2", priority: .contextualMedia),
            commands: [PluginCommand(id: "c2", name: "C2", shortcut: "shift+cmd+x")],
            preferredExpandedSize: PluginSize(width: 100, height: 50),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
        let inst2 = PluginProcessInstance(id: "p2", service: MockXPCService(descriptor: desc2), debounceInterval: 0)
        _ = try await registry.loadPlugin(instance: inst2)
        
        // 验证已捕获并上报冲突错误
        #expect(reportedConflict != nil)
        if case .conflict(let shortcut, let existingPluginID) = reportedConflict {
            #expect(shortcut == "cmd+shift+x")
            #expect(existingPluginID == "p1")
        } else {
            Issue.record("未捕获到预期的 conflict 错误")
        }
    }
    
    @Test("停用插件触发 shutdownRequest (闲置退出治理 docs 3.2)")
    @MainActor
    func testShutdownRequestedOnDisable() {
        let registry = makeRegistry()
        let (plugin, service) = makeInstance(id: "p.shutdown", priority: .contextualMedia)
        registry.register(plugin)
        
        #expect(service.shutdownCount == 0)
        registry.setEnabled(false, forPluginID: "p.shutdown")
        #expect(service.shutdownCount == 1)
    }
    
    @Test("hasActiveIndicators 随插件快照指示器动态更新 (耳翼动态收拢 docs 5.1)")
    @MainActor
    func testDynamicHasActiveIndicators() {
        let registry = makeRegistry()
        let (plugin, _) = makeInstance(id: "p.indicator", priority: .contextualMedia)
        registry.register(plugin)
        
        // 初始无快照
        #expect(registry.hasActiveIndicators == false)
        
        // 插件推送指示器
        plugin.applySnapshot(PluginSnapshot(indicatorContent: PluginIndicatorContent(text: "Live"), mainContent: .text("Content", style: PluginTextStyle())))
        #expect(registry.hasActiveIndicators == true)
        
        // 插件停用时退出判定
        registry.setEnabled(false, forPluginID: "p.indicator")
        #expect(registry.hasActiveIndicators == false)
    }
    
    @Test("全屏收起且插件闲置时派发 shutdownRequest (运行期闲置退出治理 docs 3.2)")
    @MainActor
    func testIdleShutdownOnAllCollapse() {
        let registry = makeRegistry()
        let (plugin, service) = makeInstance(id: "p.idle", priority: .contextualMedia, engaged: false)
        registry.register(plugin)
        
        // 展开
        registry.noteIslandExpansionDidChange(isExpanded: true, displayID: 1)
        #expect(service.shutdownCount == 0)
        
        // 收起且处于闲置状态（!isEngaged && no indicators）
        registry.noteIslandExpansionDidChange(isExpanded: false, displayID: 1)
        #expect(service.shutdownCount == 1)
    }
}
