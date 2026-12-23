import CanopyProcessKit
import CanopyToolWire
import Darwin
import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("前端服务控制面与权限门控测试")
struct ServicesControlTests {
    @Test("控制协议 v3 服务载荷扁平 JSON 往返且不含 _0 包裹")
    func testServicePayloadsFlatJSONRoundTrip() throws {
        let project = ProjectSummary(
            name: "demo-web",
            path: "/Users/test/demo-web",
            packageManager: .bun,
            scripts: ["dev", "build"],
            lastUsedAt: 1_700_000_000
        )
        let service = ManagedService(
            id: "0123456789abcdef",
            projectName: "demo-web",
            projectPath: "/Users/test/demo-web",
            script: "dev",
            packageManager: .bun,
            pid: 5432,
            pgid: 5432,
            startTimeSec: 1_700_000_010,
            startTimeUsec: 987_654,
            startedBy: .ai,
            startedAt: 1_700_000_010,
            ports: [],
            openURL: "http://127.0.0.1:5173",
            logPath: "/tmp/0123456789abcdef.log",
            isRunning: true
        )
        let cases: [ControlPayload] = [
            .services([service]),
            .projects([project]),
            .serviceEnsure(ServiceEnsureResult(service: service, reused: true, logTail: ["ready"])),
            .serviceLogs(ServiceLogTail(serviceID: service.id, logPath: service.logPath, lines: ["line 1", "line 2"]))
        ]
        for payload in cases {
            let response = ControlResponse.success(id: "svc-1", payload: payload)
            let json = ControlClient.encodeCompactJSON(response)
            #expect(!json.contains("\"_0\""))
            let decoded = try JSONDecoder().decode(ControlResponse.self, from: Data(json.utf8))
            #expect(decoded == response)
        }
    }

    @Test("旧配置缺失 serviceScanDirectories 时默认为空数组")
    func testServiceScanDirectoriesDefaultsEmpty() throws {
        let data = try #require("{\"launchAtLogin\":false}".data(using: .utf8))
        let decoded = try JSONDecoder().decode(UserSettings.self, from: data)
        #expect(decoded.serviceScanDirectories.isEmpty)

        let populated = UserSettings(serviceScanDirectories: ["/Users/test/code"])
        let encoded = try JSONEncoder().encode(populated)
        let roundTripped = try JSONDecoder().decode(UserSettings.self, from: encoded)
        #expect(roundTripped.serviceScanDirectories == ["/Users/test/code"])
    }

    @Test("服务控制面路由、静默读取、优雅停止默认开放而强制终止默认拒绝")
    @MainActor
    func testServicesControlServerDispatch() async {
        @MainActor
        final class TestState {
            var allowed: Set<String> = []
            var hidden: Set<String> = []
            var lastCommandID: String?
            var lastPaths: [String] = []
            var failEnsureWithMultilineLog = false
        }

        let state = TestState()
        let kernel = Kernel()
        kernel.settingsProvider = {
            UserSettings(
                assistantHiddenCommandIDs: state.hidden,
                assistantAllowedCommandIDs: state.allowed
            )
        }

        let webProject = ProjectSummary(
            name: "web-app",
            path: "/tmp/workspace/web-app",
            packageManager: .pnpm,
            scripts: ["dev", "preview"],
            lastUsedAt: 100
        )
        let adminProject = ProjectSummary(
            name: "admin-portal",
            path: "/tmp/workspace/admin-portal",
            packageManager: .bun,
            scripts: ["dev", "storybook"],
            lastUsedAt: 50
        )
        let runningService = ManagedService(
            id: "abcdef0123456789",
            projectName: "web-app",
            projectPath: webProject.path,
            script: "dev",
            packageManager: .pnpm,
            pid: 9001,
            pgid: 9001,
            startTimeSec: 1_700_000_001,
            startTimeUsec: 111,
            startedBy: .ai,
            startedAt: 100,
            ports: [],
            openURL: "http://127.0.0.1:5173",
            logPath: "/tmp/abcdef0123456789.log",
            isRunning: true
        )
        let owner = "com.canopydeck.plugin.services"
        let snapshot = ServicesSnapshot(
            scanDirectories: ["/tmp/workspace"],
            projects: [webProject, adminProject],
            services: [runningService]
        )

        kernel.replaceCommands(owner: owner, with: [
            CommandContribution(
                id: "\(owner).refresh",
                ownerID: owner,
                title: "刷新服务",
                systemImage: "arrow.clockwise"
            ) { ctx in
                state.lastCommandID = "\(owner).refresh"
                state.lastPaths = ctx.paths
                kernel.replaceServicesSnapshot(owner: owner, with: snapshot)
                return CommandRunResult(message: "ok", isFailure: false)
            },
            CommandContribution(
                id: "\(owner).ensure",
                ownerID: owner,
                title: "启动或复用服务",
                systemImage: "play.circle",
                shortcut: "ctrl+opt+e",
                requiresParameters: true
            ) { ctx in
                state.lastCommandID = "\(owner).ensure"
                state.lastPaths = ctx.paths
                if state.failEnsureWithMultilineLog {
                    return CommandRunResult(message: "服务启动后立即退出\nSECRET_LOG_LINE", isFailure: true)
                }
                return CommandRunResult(
                    message: "reused",
                    isFailure: false,
                    serviceEnsure: ServiceEnsureResult(service: runningService, reused: true, logTail: ["ready"])
                )
            },
            CommandContribution(
                id: "\(owner).stop",
                ownerID: owner,
                title: "停止服务",
                systemImage: "stop.circle",
                requiresParameters: true
            ) { ctx in
                state.lastCommandID = "\(owner).stop"
                state.lastPaths = ctx.paths
                return CommandRunResult(message: "stopped", isFailure: false)
            },
            CommandContribution(
                id: "\(owner).kill",
                ownerID: owner,
                title: "强制终止服务",
                systemImage: "xmark.octagon",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { ctx in
                state.lastCommandID = "\(owner).kill"
                state.lastPaths = ctx.paths
                return CommandRunResult(message: "killed", isFailure: false)
            },
            CommandContribution(
                id: "\(owner).logs",
                ownerID: owner,
                title: "读取服务日志",
                systemImage: "doc.text",
                requiresParameters: true
            ) { ctx in
                state.lastCommandID = "\(owner).logs"
                state.lastPaths = ctx.paths
                return CommandRunResult(
                    message: "logs",
                    isFailure: false,
                    serviceLogs: ServiceLogTail(serviceID: runningService.id, logPath: runningService.logPath, lines: ["hello"])
                )
            }
        ])

        // 需要参数的服务命令不应注册为无参热键。
        #expect(kernel.makeHotKeyBindings(settings: UserSettings()).isEmpty)

        let tokenBefore = kernel.lastResultToken
        let logCountBefore = kernel.logs.count

        let listServices = await KernelControlServer.handle(
            request: ControlRequest(id: "ls", op: .listServices),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(listServices.ok)
        #expect(state.lastPaths == ["live-only"])
        #expect(kernel.lastResultToken == tokenBefore)
        #expect(kernel.logs.count == logCountBefore)
        if case .services(let services) = listServices.payload {
            #expect(services == [runningService])
        } else {
            Issue.record("expected services payload")
        }

        let filteredProjects = await KernelControlServer.handle(
            request: ControlRequest(id: "lp", op: .listProjects(query: "storybook")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(filteredProjects.ok)
        if case .projects(let projects) = filteredProjects.payload {
            #expect(projects.map(\.name) == ["admin-portal"])
        } else {
            Issue.record("expected projects payload")
        }

        let badEnsure = await KernelControlServer.handle(
            request: ControlRequest(id: "bad-e", op: .ensureService(project: " ", script: "dev", source: .ai)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(badEnsure.error?.code == .invalidRequest)

        let ensured = await KernelControlServer.handle(
            request: ControlRequest(id: "e", op: .ensureService(project: "web-app", script: "dev", source: .user)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(ensured.ok)
        #expect(state.lastCommandID == "\(owner).ensure")
        // 控制面必须强制覆盖为 ai，拒绝客户端伪造 user。
        #expect(state.lastPaths == ["web-app", "dev", "ai"])

        // callCommand 禁止绕过专用服务入口。
        let bypassCall = await KernelControlServer.handle(
            request: ControlRequest(id: "bc", op: .callCommand(commandID: "\(owner).ensure", paths: ["web-app", "dev", "user"])),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!bypassCall.ok)
        #expect(bypassCall.error?.code == .invalidRequest)

        // 关闭 services.logs 时，ensure_service 必须剥离 logTail 与崩溃日志行。
        state.hidden = ["\(owner).logs"]
        let ensuredNoLogs = await KernelControlServer.handle(
            request: ControlRequest(id: "enl", op: .ensureService(project: "web-app", script: "dev", source: .ai)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(ensuredNoLogs.ok)
        if case .serviceEnsure(let res) = ensuredNoLogs.payload {
            #expect(res.logTail.isEmpty)
        } else {
            Issue.record("expected serviceEnsure payload")
        }
        state.failEnsureWithMultilineLog = true
        let failedNoLogs = await KernelControlServer.handle(
            request: ControlRequest(id: "fnl", op: .ensureService(project: "web-app", script: "dev", source: .ai)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!failedNoLogs.ok)
        #expect(!(failedNoLogs.error?.message.contains("SECRET_LOG_LINE") ?? true))
        #expect(!kernel.logs.contains { $0.contains("SECRET_LOG_LINE") })
        state.failEnsureWithMultilineLog = false
        state.hidden = []

        // 优雅停止默认开放。
        let stopped = await KernelControlServer.handle(
            request: ControlRequest(id: "s", op: .stopService(serviceID: runningService.id, force: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(stopped.ok)
        #expect(state.lastCommandID == "\(owner).stop")

        // 强制终止（SIGKILL）默认关闭，需显式 Opt-In。
        let blockedKill = await KernelControlServer.handle(
            request: ControlRequest(id: "bk", op: .stopService(serviceID: runningService.id, force: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!blockedKill.ok)
        #expect(blockedKill.error?.code == .commandNotAllowed)

        // 显式关闭优雅停止后应立即阻断。
        state.hidden = ["\(owner).stop"]
        let blockedStop = await KernelControlServer.handle(
            request: ControlRequest(id: "bs", op: .stopService(serviceID: runningService.id, force: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!blockedStop.ok)
        #expect(blockedStop.error?.code == .commandNotAllowed)
        state.hidden = []

        // 显式授权 kill 后允许强制终止。
        state.allowed = ["\(owner).kill"]
        let killed = await KernelControlServer.handle(
            request: ControlRequest(id: "k", op: .stopService(serviceID: runningService.id, force: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(killed.ok)
        #expect(state.lastCommandID == "\(owner).kill")

        let badLogs = await KernelControlServer.handle(
            request: ControlRequest(id: "bl", op: .readServiceLogs(serviceID: runningService.id, lines: 0)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(badLogs.error?.code == .invalidRequest)

        let tooManyLogs = await KernelControlServer.handle(
            request: ControlRequest(id: "tml", op: .readServiceLogs(serviceID: runningService.id, lines: 501)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(tooManyLogs.error?.code == .invalidRequest)

        let logsResp = await KernelControlServer.handle(
            request: ControlRequest(id: "l", op: .readServiceLogs(serviceID: runningService.id, lines: 20)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(logsResp.ok)
        #expect(state.lastCommandID == "\(owner).logs")
        #expect(state.lastPaths == [runningService.id, "20"])

        kernel.clearOwner(owner)
        #expect(kernel.servicesSnapshot == ServicesSnapshot())
    }

    @Test("PortScanner 保护自身与祖先进程组且单趟快照枚举成功")
    func testPortScannerGroupGuards() {
        #expect(PortScanner.isProtectedProcessGroup(0))
        #expect(PortScanner.isProtectedProcessGroup(1))
        #expect(PortScanner.isProtectedProcessGroup(getpgrp()))
        #expect(PortScanner.isProtectedProcessGroup(getpid()))
        let snap = PortScanner.snapshotProcessGroups([getpgrp()])
        #expect(snap.enumeratedOK)
        #expect(!(snap.groups[getpgrp()]?.members.isEmpty ?? true))
    }
}
