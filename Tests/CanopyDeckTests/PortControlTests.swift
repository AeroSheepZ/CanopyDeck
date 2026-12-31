import CanopyToolWire
import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("端口控制面与高危门控测试")
struct PortControlTests {
    @Test("ListeningPort 扁平 JSON 往返且不含 _0 包裹")
    func testListeningPortFlatJSONRoundTrip() throws {
        let port = ListeningPort(
            pid: 4321,
            port: 3000,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "node",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "/Users/test/project",
            openURL: "http://127.0.0.1:3000"
        )
        let response = ControlResponse.success(id: "ports-1", payload: .ports([port]))
        let json = ControlClient.encodeCompactJSON(response)
        #expect(!json.contains("\"_0\""))
        let decoded = try JSONDecoder().decode(ControlResponse.self, from: Data(json.utf8))
        #expect(decoded == response)
    }

    @Test("旧配置缺失 assistantAllowedCommandIDs 时默认为空集合")
    func testUserSettingsOptInDefaultsEmpty() throws {
        let data = try #require("{\"launchAtLogin\":false}".data(using: .utf8))
        let decoded = try JSONDecoder().decode(UserSettings.self, from: data)
        #expect(decoded.assistantAllowedCommandIDs.isEmpty)
    }

    @Test("listPorts 静默过滤，stop/kill 分级 Opt-In 且显式拒绝优先，停用清理缓存")
    @MainActor
    func testPortsControlAndFailurePropagation() async {
        @MainActor
        final class TestState {
            var allowed: Set<String> = []
            var hidden: Set<String> = []
            var lastCommandID: String?
            var lastArg: String?
            var shouldFailStop = false
        }

        let state = TestState()
        let kernel = Kernel()
        kernel.settingsProvider = {
            UserSettings(
                assistantHiddenCommandIDs: state.hidden,
                assistantAllowedCommandIDs: state.allowed
            )
        }

        let localPort = ListeningPort(
            pid: 1001,
            port: 5173,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "node",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "/Users/test/web",
            openURL: "http://127.0.0.1:5173",
            startTimeSec: 1_700_000_001,
            startTimeUsec: 123_456
        )
        let exposedPort = ListeningPort(
            pid: 1002,
            port: 8080,
            bindAddresses: ["*"],
            families: ["IPv4", "IPv6"],
            isLoopback: false,
            isSystemProcess: false,
            processName: "python3",
            executablePath: "/opt/homebrew/bin/python3",
            workingDirectory: "/Users/test/api",
            openURL: "http://127.0.0.1:8080",
            startTimeSec: 1_700_000_002,
            startTimeUsec: 654_321
        )

        kernel.replacePanels(owner: "com.canopydeck.plugin.ports", with: [
            PanelContribution(id: "com.canopydeck.plugin.ports.panel", ownerID: "com.canopydeck.plugin.ports", title: "端口", systemImage: "network")
        ])
        kernel.storeItems([ResultItem(id: "1001:5173", title: ":5173")], for: "com.canopydeck.plugin.ports.panel")
        kernel.replaceCommands(owner: "com.canopydeck.plugin.ports", with: [
            CommandContribution(
                id: "com.canopydeck.plugin.ports.refresh",
                ownerID: "com.canopydeck.plugin.ports",
                title: "刷新端口",
                systemImage: "arrow.clockwise"
            ) { _ in
                kernel.replacePorts(owner: "com.canopydeck.plugin.ports", with: [localPort, exposedPort])
                return CommandRunResult(message: "ok", isFailure: false)
            },
            CommandContribution(
                id: "com.canopydeck.plugin.ports.stop",
                ownerID: "com.canopydeck.plugin.ports",
                title: "停止监听进程",
                systemImage: "stop.circle",
                requiresExplicitAssistantOptIn: true
            ) { ctx in
                state.lastCommandID = "com.canopydeck.plugin.ports.stop"
                state.lastArg = ctx.paths.first
                return CommandRunResult(
                    message: state.shouldFailStop ? "端口不匹配" : "已停止",
                    isFailure: state.shouldFailStop
                )
            },
            CommandContribution(
                id: "com.canopydeck.plugin.ports.kill",
                ownerID: "com.canopydeck.plugin.ports",
                title: "强制终止进程",
                systemImage: "xmark.octagon",
                requiresExplicitAssistantOptIn: true
            ) { ctx in
                state.lastCommandID = "com.canopydeck.plugin.ports.kill"
                state.lastArg = ctx.paths.first
                return CommandRunResult(
                    message: state.shouldFailStop ? "端口不匹配" : "已强杀",
                    isFailure: state.shouldFailStop
                )
            }
        ])

        let initialToken = kernel.lastResultToken
        let initialLogCount = kernel.logs.count
        let listAll = await KernelControlServer.handle(
            request: ControlRequest(id: "all", op: .listPorts(loopbackOnly: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(kernel.lastResultToken == initialToken)
        #expect(kernel.logs.count == initialLogCount)
        if case .ports(let ports) = listAll.payload {
            #expect(ports.count == 2)
        } else {
            Issue.record("expected ports payload")
        }

        let listLocal = await KernelControlServer.handle(
            request: ControlRequest(id: "local", op: .listPorts(loopbackOnly: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .ports(let ports) = listLocal.payload {
            #expect(ports.map(\.port) == [5173])
        } else {
            Issue.record("expected loopback ports payload")
        }

        let blocked = await KernelControlServer.handle(
            request: ControlRequest(id: "blocked", op: .stopPort(pid: 1001, port: 5173, force: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!blocked.ok)
        #expect(blocked.error?.code == .commandNotAllowed)

        let halfTimestamp = await KernelControlServer.handle(
            request: ControlRequest(id: "half-ts", op: .stopPort(pid: 1001, port: 5173, force: false, expectedStartTimeSec: 123, expectedStartTimeUsec: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!halfTimestamp.ok)
        #expect(halfTimestamp.error?.code == .invalidRequest)

        let invalid = await KernelControlServer.handle(
            request: ControlRequest(id: "invalid", op: .stopPort(pid: 0, port: 70000, force: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!invalid.ok)
        #expect(invalid.error?.code == .invalidRequest)

        // 仅允许 stop（SIGTERM）时，force=true（SIGKILL）必须仍被拒绝。
        state.allowed = ["com.canopydeck.plugin.ports.stop"]
        let blockedKill = await KernelControlServer.handle(
            request: ControlRequest(id: "blocked-kill", op: .stopPort(pid: 1001, port: 5173, force: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!blockedKill.ok)
        #expect(blockedKill.error?.code == .commandNotAllowed)

        // 显式拒绝优先于显式允许。
        state.hidden = ["com.canopydeck.plugin.ports.stop"]
        let hiddenOverridesAllow = await KernelControlServer.handle(
            request: ControlRequest(id: "override", op: .stopPort(pid: 1001, port: 5173, force: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!hiddenOverridesAllow.ok)
        #expect(hiddenOverridesAllow.error?.code == .commandNotAllowed)
        state.hidden = []

        state.allowed = ["com.canopydeck.plugin.ports.stop", "com.canopydeck.plugin.ports.kill"]
        state.shouldFailStop = true
        let failed = await KernelControlServer.handle(
            request: ControlRequest(
                id: "fail",
                op: .stopPort(pid: 1001, port: 5173, force: true, expectedStartTimeSec: 1_700_000_001, expectedStartTimeUsec: 123_456)
            ),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(state.lastCommandID == "com.canopydeck.plugin.ports.kill")
        #expect(state.lastArg == "1001:5173:1700000001:123456")
        #expect(!failed.ok)
        #expect(failed.error?.code == .commandFailed)
        #expect(failed.error?.message == "端口不匹配")

        state.shouldFailStop = false
        let succeeded = await KernelControlServer.handle(
            request: ControlRequest(id: "ok", op: .stopPort(pid: 1001, port: 5173, force: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(state.lastCommandID == "com.canopydeck.plugin.ports.stop")
        #expect(state.lastArg == "1001:5173")
        #expect(succeeded.ok)

        // 卸载/停用时同步清空端口快照、面板条目缓存与悬空 activeResultCommandID。
        kernel.storeItems([ResultItem(id: "x", title: "y")], for: "com.canopydeck.plugin.ports.refresh")
        #expect(kernel.activeResultCommandID == "com.canopydeck.plugin.ports.refresh")
        kernel.clearOwner("com.canopydeck.plugin.ports")
        #expect(kernel.listeningPorts.isEmpty)
        #expect(kernel.items(for: "com.canopydeck.plugin.ports.panel").isEmpty)
        #expect(kernel.activeResultCommandID == nil)
    }

    @Test("需要参数的命令不进入热键绑定表，停用未激活工具也按前缀收回高危授权")
    @MainActor
    func testParameterizedCommandsAndPrefixRevocation() {
        let kernel = Kernel()
        kernel.replaceCommands(owner: "com.canopydeck.plugin.ports", with: [
            CommandContribution(
                id: "com.canopydeck.plugin.ports.stop",
                ownerID: "com.canopydeck.plugin.ports",
                title: "停止监听进程",
                systemImage: "stop.circle",
                shortcut: "ctrl+opt+k",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { _ in
                CommandRunResult(message: "ok", isFailure: false)
            }
        ])
        let bindings = kernel.makeHotKeyBindings(settings: UserSettings())
        #expect(bindings.isEmpty)

        // 验证停用时即使未注册任何命令，也能按前缀清理 assistantAllowedCommandIDs。
        let pluginID = "com.canopydeck.test.revoke.\(UUID().uuidString)"
        let grantID = "\(pluginID).kill"
        let otherID = "com.canopydeck.test.other.kill"
        let store = SettingsStore.shared
        let previousAllowed = store.settings.assistantAllowedCommandIDs
        let previousDisabled = store.settings.disabledPluginIDs
        defer {
            store.update { settings in
                settings.assistantAllowedCommandIDs = previousAllowed
                settings.disabledPluginIDs = previousDisabled
            }
        }
        store.update { settings in
            settings.assistantAllowedCommandIDs.insert(grantID)
            settings.assistantAllowedCommandIDs.insert(otherID)
        }
        kernel.setEnabled(false, id: pluginID)
        #expect(!store.settings.assistantAllowedCommandIDs.contains(grantID))
        #expect(store.settings.assistantAllowedCommandIDs.contains(otherID))
    }

    @Test("listPorts 与端口面板按启动时间指纹回填受管服务归属信息，防 PID 复用并在隐藏 services.refresh 时脱敏")
    @MainActor
    func testPortsAnnotatedWithManagedService() async throws {
        @MainActor
        final class TestState {
            var hidden: Set<String> = []
            var currentPorts: [ListeningPort] = []
        }

        let state = TestState()
        let kernel = Kernel()
        kernel.settingsProvider = { UserSettings(assistantHiddenCommandIDs: state.hidden) }
        PortServiceAssociation.install(on: kernel)

        let managedPort = ListeningPort(
            pid: 2001,
            port: 3000,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "node",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "/code/web",
            openURL: "http://127.0.0.1:3000",
            startTimeSec: 1_700_000_100,
            startTimeUsec: 456
        )
        let reusedPort = ListeningPort(
            pid: 2001,
            port: 3000,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "other",
            executablePath: "/usr/bin/other",
            workingDirectory: "/tmp",
            openURL: "http://127.0.0.1:3000",
            startTimeSec: 1_700_000_999,
            startTimeUsec: 456
        )
        let zeroFingerprintPort = ListeningPort(
            pid: 2002,
            port: 5432,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "postgres",
            executablePath: "/opt/homebrew/bin/postgres",
            workingDirectory: "/var/db",
            openURL: "http://127.0.0.1:5432",
            startTimeSec: 0,
            startTimeUsec: 0
        )
        let service = ManagedService(
            id: "0123456789abcdef",
            projectName: "web-app",
            projectPath: "/code/web",
            script: "dev",
            packageManager: .pnpm,
            pid: 2001,
            pgid: 2001,
            startTimeSec: 1_700_000_100,
            startTimeUsec: 456,
            startedBy: .ai,
            startedAt: 100,
            ports: [managedPort],
            openURL: managedPort.openURL,
            logPath: "/tmp/0123456789abcdef.log",
            isRunning: true
        )

        state.currentPorts = [managedPort, zeroFingerprintPort]
        kernel.replaceCommands(owner: BuiltInPluginIDs.services, with: [
            CommandContribution(
                id: AssistantCommandPolicy.servicesRefresh,
                ownerID: BuiltInPluginIDs.services,
                title: "刷新服务",
                systemImage: "arrow.clockwise"
            ) { _ in CommandRunResult(message: "ok", isFailure: false) }
        ])
        kernel.replaceCommands(owner: BuiltInPluginIDs.ports, with: [
            CommandContribution(
                id: AssistantCommandPolicy.portsRefresh,
                ownerID: BuiltInPluginIDs.ports,
                title: "刷新端口",
                systemImage: "arrow.clockwise"
            ) { _ in
                kernel.replacePorts(owner: BuiltInPluginIDs.ports, with: state.currentPorts)
                return CommandRunResult(message: "ok", isFailure: false)
            }
        ])
        kernel.storeItems([
            ResultItem(id: "2001:3000", title: ":3000 · node", subtitle: "PID 2001 · 127.0.0.1"),
            ResultItem(id: "2002:5432", title: ":5432 · postgres", subtitle: "PID 2002 · 127.0.0.1")
        ], for: BuiltInPluginIDs.portsPanel)

        kernel.replaceServicesSnapshot(
            owner: BuiltInPluginIDs.services,
            with: ServicesSnapshot(scanDirectories: ["/code"], projects: [], services: [service])
        )
        kernel.replacePorts(owner: BuiltInPluginIDs.ports, with: state.currentPorts)

        // services.refresh 开放时按启动时间指纹标注归属。
        let listResp = await KernelControlServer.handle(
            request: ControlRequest(id: "annotated", op: .listPorts(loopbackOnly: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .ports(let ports) = listResp.payload {
            let web = try #require(ports.first { $0.port == 3000 })
            let db = try #require(ports.first { $0.port == 5432 })
            #expect(web.managedServiceID == service.id)
            #expect(web.managedServiceLabel == "web-app (dev)")
            #expect(db.managedServiceID == nil)
            #expect(db.managedServiceLabel == nil)
        } else {
            Issue.record("expected ports payload")
        }

        // PID 复用（startTimeSec 不一致）不得误标。
        state.currentPorts = [reusedPort, zeroFingerprintPort]
        let reusedResp = await KernelControlServer.handle(
            request: ControlRequest(id: "reused", op: .listPorts(loopbackOnly: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .ports(let ports) = reusedResp.payload {
            let web = try #require(ports.first { $0.port == 3000 })
            #expect(web.managedServiceID == nil)
            #expect(web.managedServiceLabel == nil)
        } else {
            Issue.record("expected ports payload")
        }

        // 隐藏 services.refresh 后，listPorts 不得泄露受管服务 ID/名称。
        state.currentPorts = [managedPort, zeroFingerprintPort]
        state.hidden = [AssistantCommandPolicy.servicesRefresh]
        let redactedResp = await KernelControlServer.handle(
            request: ControlRequest(id: "redacted", op: .listPorts(loopbackOnly: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .ports(let ports) = redactedResp.payload {
            let web = try #require(ports.first { $0.port == 3000 })
            #expect(web.managedServiceID == nil)
            #expect(web.managedServiceLabel == nil)
        } else {
            Issue.record("expected ports payload")
        }
        state.hidden = []

        let annotatedItems = kernel.items(for: BuiltInPluginIDs.portsPanel)
        let webSubtitle = annotatedItems.first { $0.id == "2001:3000" }?.subtitle ?? ""
        #expect(webSubtitle == "受管 · web-app (dev) · PID 2001" || webSubtitle == "Managed · web-app (dev) · PID 2001")
        #expect(annotatedItems.first { $0.id == "2001:3000" }?.category == PortServiceAssociation.managedCategory)
        #expect(!webSubtitle.contains("127.0.0.1"))
        #expect(annotatedItems.first { $0.id == "2002:5432" }?.subtitle.contains("web-app") == false)

        // 重复 ListeningPort.id 输入（不同指纹）不得崩溃宿主，且严格保留首条指纹以匹配受管服务。
        let dupPortFirst = ListeningPort(
            pid: 2001,
            port: 3000,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "node",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "/Users/test/web-app",
            openURL: "http://127.0.0.1:3000",
            startTimeSec: 1_700_001_000,
            startTimeUsec: 111
        )
        let dupPortSecond = ListeningPort(
            pid: 2001,
            port: 3000,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "other",
            executablePath: "/opt/homebrew/bin/other",
            workingDirectory: "/Users/test/other",
            openURL: "http://127.0.0.1:3000",
            startTimeSec: 1_700_001_000,
            startTimeUsec: 999
        )
        // startTimeSec 相同但 startTimeUsec 不同不应误配；超长项目/脚本名截断后仍保留 PID。
        let mismatchedUsec = ListeningPort(
            pid: 2001,
            port: 3000,
            bindAddresses: ["127.0.0.1"],
            families: ["IPv4"],
            isLoopback: true,
            isSystemProcess: false,
            processName: "node",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "/Users/test/web-app",
            openURL: "http://127.0.0.1:3000",
            startTimeSec: 1_700_001_000,
            startTimeUsec: 999
        )
        let longService = ManagedService(
            id: "svc-long",
            projectName: "very-long-monorepo-application-name",
            projectPath: "/Users/test/long",
            script: "development-server-local-preview",
            packageManager: .pnpm,
            pid: 2001,
            pgid: 2001,
            startTimeSec: 1_700_001_000,
            startTimeUsec: 111,
            startedBy: .user,
            startedAt: 2_000,
            ports: [dupPortFirst],
            logPath: "/tmp/svc-long.log"
        )
        kernel.replaceServicesSnapshot(
            owner: BuiltInPluginIDs.services,
            with: ServicesSnapshot(scanDirectories: [], projects: [], services: [longService])
        )
        kernel.replacePorts(owner: BuiltInPluginIDs.ports, with: [dupPortFirst, dupPortSecond])
        let dupItems = kernel.items(for: BuiltInPluginIDs.portsPanel)
        let expectedFirstSubtitle = PortServiceAssociation.subtitle(for: longService, pid: 2001)
        #expect(dupItems.count == 2)
        #expect(dupItems.first?.subtitle == expectedFirstSubtitle)
        #expect(PortServiceAssociation.annotatePorts([mismatchedUsec], with: [longService]).first?.managedServiceID == nil)
        #expect(expectedFirstSubtitle.contains("PID 2001"))
        #expect(expectedFirstSubtitle.count <= 60)

        // 清空服务后端口面板标注必须即时撤回。
        kernel.clearOwner(BuiltInPluginIDs.services)
        let clearedItems = kernel.items(for: BuiltInPluginIDs.portsPanel)
        #expect(clearedItems.first { $0.id == "2001:3000" }?.subtitle == "PID 2001 · 127.0.0.1")
    }

    @Test("PortCategory 单轴分类与 JSON 派生编码防伪造")
    func testPortCategoryClassificationAndEncoding() throws {
        #expect(PortCategory.classify(isSystemProcess: true, executablePath: "/usr/libexec/rapportd", managedServiceID: nil) == .system)
        #expect(PortCategory.classify(isSystemProcess: true, executablePath: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", managedServiceID: nil) == .system)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/Applications/Alma.app/Contents/Resources/alma-server/go/alma-server", managedServiceID: nil) == .app)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/Applications/Foo.APP/Contents/MacOS/Foo", managedServiceID: nil) == .app)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/Applications/Demo.app/Wrapper/Demo.app/Demo", managedServiceID: nil) == .app)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/Applications/wechatwebdevtools.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", managedServiceID: nil) == .app)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/Applications/Xcode.app/Contents/Developer/usr/bin/python3", managedServiceID: nil) == .dev)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator", managedServiceID: nil) == .app)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/opt/homebrew/bin/node", managedServiceID: nil) == .dev)
        #expect(PortCategory.classify(isSystemProcess: false, executablePath: "/Applications/Foo.app/Contents/MacOS/Foo", managedServiceID: "svc-1") == .managed)

        let devPort = ListeningPort(
            pid: 7001,
            port: 3001,
            bindAddresses: ["*"],
            families: ["IPv4"],
            isLoopback: false,
            isSystemProcess: false,
            processName: "node",
            executablePath: "/opt/homebrew/bin/node",
            workingDirectory: "/Users/test/app",
            openURL: "http://127.0.0.1:3001",
            startTimeSec: 1_700_000_001,
            startTimeUsec: 222
        )
        #expect(devPort.category == .dev)
        let encoded = try JSONEncoder().encode(devPort)
        let rawObj = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(rawObj["category"] as? String == "dev")

        // 载荷篡改 category 时解码仍以真实字段派生为准。
        var forgedObj = rawObj
        forgedObj["category"] = "system"
        let forgedData = try JSONSerialization.data(withJSONObject: forgedObj)
        let decoded = try JSONDecoder().decode(ListeningPort.self, from: forgedData)
        #expect(decoded.category == .dev)

        // annotatePorts 回填 managedServiceID 后，派生分类与 JSON 编码应同步切为 managed。
        let service = ManagedService(
            id: "svc-dev",
            projectName: "app",
            projectPath: "/Users/test/app",
            script: "dev",
            packageManager: .pnpm,
            pid: 7001,
            pgid: 7001,
            startTimeSec: 1_700_000_001,
            startTimeUsec: 222,
            startedBy: .user,
            startedAt: 1_000,
            ports: [devPort],
            logPath: "/tmp/svc-dev.log"
        )
        let annotated = try #require(PortServiceAssociation.annotatePorts([devPort], with: [service]).first)
        #expect(annotated.category == .managed)
        let annotatedJSON = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(annotated)) as? [String: Any])
        #expect(annotatedJSON["category"] as? String == "managed")
    }
}
