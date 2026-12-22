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
}
