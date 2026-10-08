import Foundation
import Testing
@testable import CanopyPluginSPI

@Suite("CanopyPluginSPI 契约与序列化测试")
struct CanopyPluginSPITests {
    
    @Test("PluginPriority 优先级数值与排序")
    func testPluginPriority() throws {
        #expect(PluginPriority.passiveStatus < PluginPriority.contextualMedia)
        #expect(PluginPriority.contextualMedia < PluginPriority.physicalInteraction)
        
        let encoded = try PluginJSONCoding.encode(PluginPriority.contextualMedia)
        let decoded = try PluginJSONCoding.decode(PluginPriority.self, from: encoded)
        #expect(decoded == .contextualMedia)
    }
    
    @Test("PluginManifest 序列化往返")
    func testPluginManifestCodable() throws {
        let manifest = PluginManifest(
            id: "com.canopydeck.test",
            name: "Test Plugin",
            description: "A test plugin description",
            iconSystemName: "star.fill",
            priority: .contextualMedia
        )
        let data = try PluginJSONCoding.encode(manifest)
        let decoded = try PluginJSONCoding.decode(PluginManifest.self, from: data)
        #expect(decoded == manifest)
    }
    
    @Test("PreferenceSchema 字段与偏好值序列化往返")
    func testPreferenceSchemaCodable() throws {
        let schema = PreferenceSchema(fields: [
            .toggle(id: "enable_feature", label: "开启特性", defaultValue: true),
            .stepper(id: "refresh_rate", label: "刷新间隔", min: 1.0, max: 60.0, step: 1.0, defaultValue: 5.0),
            .text(id: "user_name", label: "用户名", placeholder: "请输入", defaultValue: "admin"),
            .secure(id: "api_key", label: "密钥", placeholder: "Token"),
            .picker(id: "mode", label: "模式", options: [
                PreferenceOption(value: "auto", label: "自动"),
                PreferenceOption(value: "manual", label: "手动")
            ], defaultValue: "auto")
        ])
        
        let schemaData = try PluginJSONCoding.encode(schema)
        let decodedSchema = try PluginJSONCoding.decode(PreferenceSchema.self, from: schemaData)
        #expect(decodedSchema == schema)
        
        let values: PluginPreferenceValues = [
            "enable_feature": .bool(false),
            "refresh_rate": .number(10.0),
            "user_name": .text("sheep"),
            "api_key": .secure("secret_token_123"),
            "mode": .selection("manual")
        ]
        let valuesData = try PluginJSONCoding.encode(values)
        let decodedValues = try PluginJSONCoding.decode(PluginPreferenceValues.self, from: valuesData)
        #expect(decodedValues == values)
    }
    
    @Test("PluginIndicator 静态描述与动态内容往返")
    func testPluginIndicatorCodable() throws {
        let spec = PluginIndicatorSpec(defaultIconSystemName: "wifi", level: .prominent)
        let specData = try PluginJSONCoding.encode(spec)
        let decodedSpec = try PluginJSONCoding.decode(PluginIndicatorSpec.self, from: specData)
        #expect(decodedSpec == spec)
        
        let content = PluginIndicatorContent(text: "12 MB/s", iconSystemName: "arrow.down", value: 12.5)
        let contentData = try PluginJSONCoding.encode(content)
        let decodedContent = try PluginJSONCoding.decode(PluginIndicatorContent.self, from: contentData)
        #expect(decodedContent == content)
    }
    
    @Test("PluginContent 声明式内容树序列化往返")
    func testPluginContentCodable() throws {
        let content: PluginContent = .stack([
            .text("Title", style: PluginTextStyle(fontScale: .large, isBold: true)),
            .divider,
            .badge(PluginBadge(text: "Active", colorName: "green")),
            .spacer(size: .small),
            .form(PluginForm(fields: [
                .toggle(id: "notify", label: "通知", defaultValue: true)
            ])),
            .list(PluginList(items: [
                PluginListItem(id: "1", title: "Item 1", subtitle: "Detail 1", iconSystemName: "circle")
            ], searchable: true)),
            .action(PluginActionButton(actionID: "btn_click", title: "Click Me"))
        ], spacing: .regular)
        
        let data = try PluginJSONCoding.encode(content)
        let decoded = try PluginJSONCoding.decode(PluginContent.self, from: data)
        #expect(decoded == content)
    }
    
    @Test("PluginDescriptor 与 PluginSnapshot 序列化往返")
    func testDescriptorAndSnapshotCodable() throws {
        let manifest = PluginManifest(id: "test", name: "Test")
        let descriptor = PluginDescriptor(
            manifest: manifest,
            preferenceSchema: PreferenceSchema(),
            commands: [
                PluginCommand(id: "cmd1", name: "Command 1", iconSystemName: "command", shortcut: "cmd+k")
            ],
            indicator: PluginIndicatorSpec(),
            preferredExpandedSize: PluginSize(width: 400, height: 120),
            apiVersion: 1
        )
        
        let descData = try PluginJSONCoding.encode(descriptor)
        let decodedDesc = try PluginJSONCoding.decode(PluginDescriptor.self, from: descData)
        #expect(decodedDesc == descriptor)
        
        let snapshot = PluginSnapshot(
            indicatorContent: PluginIndicatorContent(text: "OK"),
            mainContent: .text("Hello", style: PluginTextStyle())
        )
        let snapData = try PluginJSONCoding.encode(snapshot)
        let decodedSnap = try PluginJSONCoding.decode(PluginSnapshot.self, from: snapData)
        #expect(decodedSnap == snapshot)
    }
    
    // MARK: - In-Memory XPC 双层传输模拟测试
    
    private final class MockHost: PluginHost, @unchecked Sendable {
        var lastSnapshot: PluginSnapshot?
        var lastSurfaceAction: PluginSurfaceAction?
        var lastEngaged: Bool?
        var lastLogEntry: PluginLogEntry?
        
        func publish(snapshot: PluginSnapshot) {
            lastSnapshot = snapshot
        }
        
        func request(surfaceAction: PluginSurfaceAction) {
            lastSurfaceAction = surfaceAction
        }
        
        func update(engaged: Bool) {
            lastEngaged = engaged
        }
        
        func log(entry: PluginLogEntry) {
            lastLogEntry = entry
        }
    }
    
    private final class MockService: CanopyPluginService, @unchecked Sendable {
        var descriptorResult: PluginDescriptor
        var lastCommand: (String, [String: String])?
        var lastAction: PluginAction?
        var expandedDisplays: [UInt32] = []
        var collapsedDisplays: [UInt32] = []
        var appliedPreferences: PluginPreferenceValues?
        var delayNanoseconds: UInt64 = 0
        
        init(descriptor: PluginDescriptor) {
            self.descriptorResult = descriptor
        }
        
        func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
            if delayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
            return descriptorResult
        }
        
        func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
            lastCommand = (commandID, parameters)
            return PluginCommandResult(message: "Executed \(commandID)")
        }
        
        func perform(action: PluginAction) async throws -> PluginCommandResult {
            lastAction = action
            return PluginCommandResult(message: "Performed \(action.actionID)")
        }
        
        var expandDisplays: [UInt32] = []
        var collapseDisplays: [UInt32] = []
        var shutdownRequested = false
        
        func onExpand(displayID: UInt32) {
            expandDisplays.append(displayID)
        }
        
        func onCollapse(displayID: UInt32) {
            collapseDisplays.append(displayID)
        }
        
        func shutdownRequest() {
            shutdownRequested = true
        }
        
        func applyPreferences(values: PluginPreferenceValues) {
            appliedPreferences = values
        }
    }
    
    @Test("验证宿主端 PluginHost 双层传输模拟往返无损")
    func testHostTransportBridge() async throws {
        let mockHost = MockHost()
        let hostBridge = PluginHostXPCBridge(target: mockHost)
        let client = PluginHostXPCClient(remote: hostBridge)
        
        let snapshot = PluginSnapshot(
            indicatorContent: PluginIndicatorContent(text: "Live"),
            mainContent: .text("Content", style: PluginTextStyle())
        )
        client.publish(snapshot: snapshot)
        #expect(mockHost.lastSnapshot == snapshot)
        
        client.request(surfaceAction: .switchCommand("my_cmd"))
        #expect(mockHost.lastSurfaceAction == .switchCommand("my_cmd"))
        
        client.update(engaged: true)
        #expect(mockHost.lastEngaged == true)
        
        let log = PluginLogEntry(level: .warning, message: "warning message")
        client.log(entry: log)
        #expect(mockHost.lastLogEntry?.message == "warning message")
        #expect(mockHost.lastLogEntry?.level == .warning)
    }
    
    @Test("验证插件端 CanopyPluginService 双层传输模拟往返无损")
    func testServiceTransportBridge() async throws {
        let manifest = PluginManifest(id: "p1", name: "P1")
        let desc = PluginDescriptor(manifest: manifest, preferredExpandedSize: PluginSize(width: 300, height: 100), apiVersion: 1)
        let mockService = MockService(descriptor: desc)
        let serviceBridge = CanopyPluginServiceXPCBridge(target: mockService)
        let client = CanopyPluginServiceXPCClient(remote: serviceBridge, timeoutInterval: 1.0)
        
        let fetchedDesc = try await client.descriptor(apiVersion: 1)
        #expect(fetchedDesc == desc)
        
        let cmdResult = try await client.execute(commandID: "refresh", parameters: ["force": "true"])
        #expect(cmdResult.message == "Executed refresh")
        #expect(mockService.lastCommand?.0 == "refresh")
        #expect(mockService.lastCommand?.1["force"] == "true")
        
        let actResult = try await client.perform(action: PluginAction(actionID: "submit", parameters: ["input": "abc"]))
        #expect(actResult.message == "Performed submit")
        #expect(mockService.lastAction?.actionID == "submit")
        
        client.onExpand(displayID: 101)
        #expect(mockService.expandDisplays == [101])
        
        client.onCollapse(displayID: 101)
        #expect(mockService.collapseDisplays == [101])
        
        client.shutdownRequest()
        #expect(mockService.shutdownRequested == true)
        
        client.applyPreferences(values: ["k1": .text("v1")])
        #expect(mockService.appliedPreferences?["k1"] == .text("v1"))
    }
    
    @Test("验证客户端调用超时降级 Fail-Fast 机制")
    func testServiceTimeout() async throws {
        let manifest = PluginManifest(id: "timeout", name: "Timeout")
        let desc = PluginDescriptor(manifest: manifest, preferredExpandedSize: PluginSize(width: 100, height: 100), apiVersion: 1)
        let mockService = MockService(descriptor: desc)
        mockService.delayNanoseconds = 500_000_000 // 0.5 秒延迟
        
        let serviceBridge = CanopyPluginServiceXPCBridge(target: mockService)
        // 设置 0.05 秒超时时间
        let client = CanopyPluginServiceXPCClient(remote: serviceBridge, timeoutInterval: 0.05)
        
        await #expect(throws: CanopyPluginXPCError.timeout) {
            _ = try await client.descriptor(apiVersion: 1)
        }
    }
    
    @Test("验证管道帧编解码往返无损")
    func testPipeFramingRoundtrip() throws {
        let pipe = Pipe()
        let writeHandle = pipe.fileHandleForWriting
        let readHandle = pipe.fileHandleForReading
        
        let manifest = PluginManifest(id: "pipe_test", name: "Pipe Test")
        let desc = PluginDescriptor(manifest: manifest, preferredExpandedSize: PluginSize(width: 120, height: 40), apiVersion: 1)
        let message = PluginPipeMessage.responseSuccess(requestId: "req_1", response: .descriptor(desc))
        
        try PluginPipeFraming.write(message: message, to: writeHandle)
        let decoded = try PluginPipeFraming.readMessage(from: readHandle)
        
        guard case .responseSuccess(let reqId, let resp) = decoded else {
            Issue.record("未能正确解码管道消息")
            return
        }
        #expect(reqId == "req_1")
        guard case .descriptor(let decodedDesc) = resp else {
            Issue.record("载荷类型错误")
            return
        }
        #expect(decodedDesc == desc)
    }
    
    @Test("验证管道传输层宿主与服务端端到端 RPC 与单向通知")
    func testPipeHostAndServiceCommunication() async throws {
        let hostToPlugin = Pipe()
        let pluginToHost = Pipe()
        
        let manifest = PluginManifest(id: "pipe_service", name: "Pipe Service")
        let desc = PluginDescriptor(manifest: manifest, preferredExpandedSize: PluginSize(width: 200, height: 50), apiVersion: 1)
        let mockService = MockService(descriptor: desc)
        
        let serviceTransport = PluginPipeServiceTransport(
            service: mockService,
            readHandle: hostToPlugin.fileHandleForReading,
            writeHandle: pluginToHost.fileHandleForWriting
        )
        let serviceRunTask = Task.detached {
            serviceTransport.run()
        }
        
        let hostTransport = PluginPipeHostTransport(
            readHandle: pluginToHost.fileHandleForReading,
            writeHandle: hostToPlugin.fileHandleForWriting,
            timeoutInterval: 2.0
        )
        
        // 1. 测试双向 RPC: descriptor
        let fetchedDesc = try await hostTransport.descriptor(apiVersion: 1)
        #expect(fetchedDesc == desc)
        
        // 2. 测试双向 RPC: executeCommand
        let cmdResult = try await hostTransport.execute(commandID: "ping", parameters: ["foo": "bar"])
        #expect(cmdResult.message == "Executed ping")
        #expect(mockService.lastCommand?.0 == "ping")
        #expect(mockService.lastCommand?.1["foo"] == "bar")
        
        // 3. 测试单向通知: 插件 -> 宿主 publishSnapshot
        let snapshotReceived = MutexBox<PluginSnapshot?>(nil)
        hostTransport.onPublishSnapshot = { snapshot in
            snapshotReceived.setValue(snapshot)
        }
        let testSnapshot = PluginSnapshot(
            indicatorContent: PluginIndicatorContent(text: "OK", iconSystemName: "bolt"),
            mainContent: .text("Hello", style: PluginTextStyle())
        )
        serviceTransport.hostClient.publish(snapshot: testSnapshot)
        
        // 短暂等待异步派发
        for _ in 0..<10 {
            if snapshotReceived.value != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(snapshotReceived.value == testSnapshot)
        
        // 4. 清理并中止管道任务
        try? hostToPlugin.fileHandleForWriting.close()
        serviceRunTask.cancel()
    }
}

private final class MutexBox<T>: @unchecked Sendable {
    private var _value: T
    private let lock = NSLock()
    
    init(_ value: T) {
        self._value = value
    }
    
    var value: T {
        lock.lock()
        defer { lock.unlock() }
        return _value
    }
    
    func setValue(_ newValue: T) {
        lock.lock()
        _value = newValue
        lock.unlock()
    }
}
