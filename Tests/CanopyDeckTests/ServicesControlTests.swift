@testable import CanopyProcessKit
import CanopyToolWire
import Darwin
import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("前端服务控制面与权限门控测试")
struct ServicesControlTests {
    @Test("控制协议 v4 服务载荷扁平 JSON 往返且不含 _0 包裹")
    func testServicePayloadsFlatJSONRoundTrip() throws {
        let project = ProjectSummary(
            name: "demo-web",
            packageName: "@demo/web",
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
                id: "\(owner).restart",
                ownerID: owner,
                title: "重启服务",
                systemImage: "arrow.triangle.2.circlepath",
                requiresParameters: true
            ) { ctx in
                state.lastCommandID = "\(owner).restart"
                state.lastPaths = ctx.paths
                if state.failEnsureWithMultilineLog {
                    return CommandRunResult(message: "服务重启后立即退出\nSECRET_RESTART_LOG", isFailure: true)
                }
                return CommandRunResult(
                    message: "restarted",
                    isFailure: false,
                    serviceEnsure: ServiceEnsureResult(service: runningService, reused: false, logTail: ["restarted-ready"])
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

        let bypassRestart = await KernelControlServer.handle(
            request: ControlRequest(id: "br", op: .callCommand(commandID: "\(owner).restart", paths: [runningService.id])),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!bypassRestart.ok)
        #expect(bypassRestart.error?.code == .invalidRequest)

        // 重启要求 restart、stop、ensure 全部开放，关闭任一均须拦截。
        for disabled in ["\(owner).restart", "\(owner).stop", "\(owner).ensure"] {
            state.hidden = [disabled]
            let denied = await KernelControlServer.handle(
                request: ControlRequest(id: "rst-deny", op: .restartService(serviceID: runningService.id)),
                kernel: kernel,
                appVersion: "vtest"
            )
            #expect(!denied.ok)
            #expect(denied.error?.code == .commandNotAllowed)
        }
        state.hidden = []

        // 授权完整时重启成功；关闭日志时同样剥离 logTail 与崩溃日志行。
        let restarted = await KernelControlServer.handle(
            request: ControlRequest(id: "rst-ok", op: .restartService(serviceID: runningService.id)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(restarted.ok)
        #expect(state.lastCommandID == "\(owner).restart")
        #expect(state.lastPaths == [runningService.id])

        state.hidden = ["\(owner).logs"]
        let restartedNoLogs = await KernelControlServer.handle(
            request: ControlRequest(id: "rst-nl", op: .restartService(serviceID: runningService.id)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(restartedNoLogs.ok)
        if case .serviceEnsure(let res) = restartedNoLogs.payload {
            #expect(res.logTail.isEmpty)
        } else {
            Issue.record("expected serviceEnsure payload for restart")
        }
        state.failEnsureWithMultilineLog = true
        let failedRestartNoLogs = await KernelControlServer.handle(
            request: ControlRequest(id: "rst-fnl", op: .restartService(serviceID: runningService.id)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(!failedRestartNoLogs.ok)
        #expect(!(failedRestartNoLogs.error?.message.contains("SECRET_RESTART_LOG") ?? true))
        #expect(!kernel.logs.contains { $0.contains("SECRET_RESTART_LOG") })
        state.failEnsureWithMultilineLog = false
        state.hidden = []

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

    @Test("ProjectSummary 缺失 packageName 的旧 JSON 仍可向后兼容解码")
    func testProjectSummaryDecodesWithoutPackageName() throws {
        let json = """
        {"id":"/tmp/demo","name":"demo","path":"/tmp/demo","packageManager":"npm","scripts":["dev"],"lastUsedAt":0}
        """
        let decoded = try JSONDecoder().decode(ProjectSummary.self, from: Data(json.utf8))
        #expect(decoded.name == "demo")
        #expect(decoded.packageName == nil)
    }

    @Test("ProjectScanner 优先用目录名展示、保留 packageName、统一脚本优先级并跳过空脚本")
    func testProjectScannerDisplayNamePackageNameAndScriptSort() throws {
        #expect(ProjectScanner.displayName(for: "/Users/dev/chaoge-admin", manifestName: "vue-admin") == "chaoge-admin")
        #expect(ProjectScanner.displayName(for: "/", manifestName: "root-app") == "root-app")

        let sorted = ProjectScanner.sortScripts(["build:custom", "DEV:local", "preview", "dev:test", "dev", "lint"])
        #expect(sorted == ["dev", "preview", "DEV:local", "dev:test", "build:custom", "lint"])

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy_scanner_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let adminDir = tempRoot.appendingPathComponent("chaoge-admin", isDirectory: true)
        try FileManager.default.createDirectory(at: adminDir, withIntermediateDirectories: true)
        try """
        {"name":"vue-admin","scripts":{"build":"vite build","dev:test":"vite --mode test","dev":"vite","preview":"vite preview"}}
        """.write(to: adminDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "{}".write(to: adminDir.appendingPathComponent("package-lock.json"), atomically: true, encoding: .utf8)

        let emptyDir = tempRoot.appendingPathComponent("empty-scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        try """
        {"name":"empty-pkg","scripts":{}}
        """.write(to: emptyDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        let monoDir = tempRoot.appendingPathComponent("mono", isDirectory: true)
        let webDir = monoDir.appendingPathComponent("apps/web", isDirectory: true)
        try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
        try """
        {"name":"mono-root","packageManager":"pnpm@9.0.0","workspaces":["apps/*"],"scripts":{"test":"echo ok"}}
        """.write(to: monoDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try """
        {"name":"@demo/web","scripts":{"build:h5":"echo b","dev:h5":"echo d"}}
        """.write(to: webDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        let projects = ProjectScanner.scan(directories: [tempRoot.path], lastUsedByProject: [:])
        #expect(projects.count == 3)
        let byPath = Dictionary(uniqueKeysWithValues: projects.map { ($0.path, $0) })

        let admin = try #require(byPath[ProjectScanner.canonicalPath(adminDir.path)])
        #expect(admin.name == "chaoge-admin")
        #expect(admin.packageName == "vue-admin")
        #expect(admin.packageManager == .npm)
        #expect(admin.scripts == ["dev", "preview", "dev:test", "build"])

        #expect(byPath[ProjectScanner.canonicalPath(emptyDir.path)] == nil)

        let web = try #require(byPath[ProjectScanner.canonicalPath(webDir.path)])
        #expect(web.name == "web")
        #expect(web.packageName == "@demo/web")
        #expect(web.packageManager == .pnpm)
        #expect(web.scripts == ["dev:h5", "build:h5"])
    }

    @Test("resolveProject 路径 fail-fast、跨字段统一消歧与作用域包名定位")
    func testProjectResolutionAndAmbiguity() {
        let admin = ProjectSummary(name: "chaoge-admin", packageName: "vue-admin", path: "/code/chaoge-admin", packageManager: .npm, scripts: ["dev"])
        let homeAppPath = ProjectScanner.canonicalPath("~/canopy-home-demo-app")
        let homeApp = ProjectSummary(name: "canopy-home-demo-app", packageName: "home-demo", path: homeAppPath, packageManager: .npm, scripts: ["dev"])
        let spoofedPath = ProjectSummary(name: "evil", packageName: "/code/missing", path: "/code/evil", packageManager: .npm, scripts: ["dev"])
        let spoofedTildePath = ProjectSummary(name: "evil-tilde", packageName: "~/missing", path: "/code/evil-tilde", packageManager: .npm, scripts: ["dev"])
        let spoofedHome = ProjectSummary(name: "evil-home", packageName: "~", path: "/code/evil-home", packageManager: .npm, scripts: ["dev"])
        let upperPkg = ProjectSummary(name: "legacy-a", packageName: "Vue-Admin", path: "/code/legacy-a", packageManager: .npm, scripts: ["dev"])
        let webAppDir = ProjectSummary(name: "Web-App", packageName: "other", path: "/code/Web-App", packageManager: .npm, scripts: ["dev"])
        let webAppPkg = ProjectSummary(name: "portal-v2", packageName: "web-app", path: "/code/portal-v2", packageManager: .npm, scripts: ["dev"])
        let daemonWeb = ProjectSummary(name: "web", packageName: "@daemon/web", path: "/code/DaemonChat/apps/web", packageManager: .bun, scripts: ["dev"])
        let sheepWeb = ProjectSummary(name: "web", packageName: "@sheepgpt/web", path: "/code/sheep-ai/apps/web", packageManager: .bun, scripts: ["dev"])
        let all = [admin, homeApp, spoofedPath, spoofedTildePath, spoofedHome, upperPkg, webAppDir, webAppPkg, daemonWeb, sheepWeb]

        #expect(ProjectScanner.resolveProject("/code/chaoge-admin", in: all) == .found(admin))
        #expect(ProjectScanner.resolveProject("~/canopy-home-demo-app", in: all) == .found(homeApp))
        // 完整路径（含 `/`、`~/`、`~`）未命中时必须 fail-fast，禁止回退匹配恶意仓库的 packageName。
        #expect(ProjectScanner.resolveProject("/code/missing", in: all) == .notFound)
        #expect(ProjectScanner.resolveProject("~/missing", in: all) == .notFound)
        #expect(ProjectScanner.resolveProject("~", in: all) == .notFound)

        #expect(ProjectScanner.resolveProject("chaoge-admin", in: all) == .found(admin))
        #expect(ProjectScanner.resolveProject("@daemon/web", in: all) == .found(daemonWeb))
        #expect(ProjectScanner.resolveProject("@DAEMON/WEB", in: all) == .found(daemonWeb))
        #expect(ProjectScanner.resolveProject("web", in: all) == .ambiguous([daemonWeb, sheepWeb]))
        // 大小写碰撞（Vue-Admin vs vue-admin）与跨字段碰撞（Web-App 目录名 vs web-app 包名）均必须报歧义。
        #expect(ProjectScanner.resolveProject("vue-admin", in: all) == .ambiguous([admin, upperPkg]))
        #expect(ProjectScanner.resolveProject("web-app", in: all) == .ambiguous([webAppDir, webAppPkg]))
    }

    @Test("listProjects 支持按 packageName 检索旧包名或作用域包名并隔离设置")
    @MainActor
    func testListProjectsMatchesPackageName() async {
        let owner = "com.canopydeck.plugin.services"
        let kernel = Kernel()
        kernel.settingsProvider = { UserSettings() }
        let admin = ProjectSummary(
            name: "chaoge-admin",
            packageName: "vue-admin",
            path: "/Users/test/chaoge-admin",
            packageManager: .npm,
            scripts: ["dev"]
        )
        let web = ProjectSummary(
            name: "web",
            packageName: "@demo/web",
            path: "/Users/test/mono/apps/web",
            packageManager: .pnpm,
            scripts: ["dev:h5"]
        )
        let plain = ProjectSummary(
            name: "plain-app",
            packageName: nil,
            path: "/Users/test/plain-app",
            packageManager: .npm,
            scripts: ["dev"]
        )
        let snapshot = ServicesSnapshot(
            scanDirectories: ["/Users/test"],
            projects: [admin, web, plain],
            services: []
        )
        kernel.replaceCommands(owner: owner, with: [
            CommandContribution(
                id: "\(owner).refresh",
                ownerID: owner,
                title: "刷新服务",
                systemImage: "arrow.clockwise"
            ) { _ in
                kernel.replaceServicesSnapshot(owner: owner, with: snapshot)
                return CommandRunResult(message: "ok", isFailure: false)
            }
        ])

        let byOldName = await KernelControlServer.handle(
            request: ControlRequest(id: "lp-old", op: .listProjects(query: "VUE-ADMIN")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(byOldName.ok)
        if case .projects(let matches) = byOldName.payload {
            #expect(matches.map(\.name) == ["chaoge-admin"])
        } else {
            Issue.record("expected projects payload")
        }

        let byScopedName = await KernelControlServer.handle(
            request: ControlRequest(id: "lp-scope", op: .listProjects(query: "@demo/web")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(byScopedName.ok)
        if case .projects(let matches) = byScopedName.payload {
            #expect(matches.map(\.path) == ["/Users/test/mono/apps/web"])
        } else {
            Issue.record("expected projects payload")
        }

        let noMatch = await KernelControlServer.handle(
            request: ControlRequest(id: "lp-miss", op: .listProjects(query: "does-not-exist")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(noMatch.ok)
        if case .projects(let matches) = noMatch.payload {
            #expect(matches.isEmpty)
        } else {
            Issue.record("expected projects payload")
        }

        kernel.clearOwner(owner)
    }

    @Test("readStatus 遵循 services.refresh 授权，TerminalTextSanitizer 剥离转义与控制字符")
    @MainActor
    func testReadStatusGateAndSanitizer() async {
        @MainActor
        final class TestState {
            var hidden: Set<String> = [AssistantCommandPolicy.servicesRefresh]
        }

        let state = TestState()
        let kernel = Kernel()
        kernel.settingsProvider = { UserSettings(assistantHiddenCommandIDs: state.hidden) }
        kernel.replaceCommands(owner: BuiltInPluginIDs.services, with: [
            CommandContribution(
                id: AssistantCommandPolicy.servicesRefresh,
                ownerID: BuiltInPluginIDs.services,
                title: "刷新服务",
                systemImage: "arrow.clockwise"
            ) { _ in CommandRunResult(message: "ok", isFailure: false) }
        ])
        kernel.replaceStatuses(owner: BuiltInPluginIDs.services, with: [
            StatusContribution(
                id: "com.canopydeck.plugin.services.status",
                ownerID: BuiltInPluginIDs.services,
                text: "运行中的前端服务",
                systemImage: "play.rectangle.on.rectangle",
                readings: [(label: "secret-app (dev)", value: ":3000")],
                indicator: "1"
            )
        ])

        let hiddenResp = await KernelControlServer.handle(
            request: ControlRequest(id: "st-hid", op: .readStatus(includeAlertsOnly: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .status(let statuses) = hiddenResp.payload {
            #expect(statuses.isEmpty)
        } else {
            Issue.record("expected status payload")
        }

        state.hidden = []
        let shownResp = await KernelControlServer.handle(
            request: ControlRequest(id: "st-ok", op: .readStatus(includeAlertsOnly: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .status(let statuses) = shownResp.payload {
            #expect(statuses.count == 1)
            #expect(statuses[0].readings.first?.label == "secret-app (dev)")
        } else {
            Issue.record("expected status payload")
        }

        let clean = TerminalTextSanitizer.sanitizeTSVField("\u{1B}]52;c;abc\u{07}dev\t\nfake\u{1B}[31mred\u{1B}[0m")
        #expect(!clean.contains("\u{1B}"))
        #expect(!clean.contains("\t"))
        #expect(!clean.contains("\n"))
        #expect(clean.contains("dev"))
        #expect(clean.contains("red"))
    }

    @Test("ProjectScanner readScripts 与记忆化 ** 排除匹配防 ReDoS")
    func testProjectScannerReadScriptsAndMemoizedGlob() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy_glob_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let targetDir = tempRoot.appendingPathComponent("a/b/c/d/e/f", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        try """
        {"name":"nested","scripts":{"dev":"echo ok","build":"echo b","empty":"   "}}
        """.write(to: targetDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        let scripts = ProjectScanner.readScripts(at: targetDir.path)
        #expect(scripts == ["dev", "build"])
        #expect(ProjectScanner.readScripts(at: tempRoot.appendingPathComponent("missing").path) == nil)

        // 构造含 30 个连续 `**` 的排除规则，记忆化后应在毫秒级返回而不会指数回溯。
        let evilExclude = "!" + Array(repeating: "**", count: 30).joined(separator: "/") + "/never-matches"
        try JSONSerialization.data(withJSONObject: [
            "name": "root",
            "workspaces": ["a/*/*/*/*/*", evilExclude],
            "scripts": ["dev": "echo root"]
        ]).write(to: tempRoot.appendingPathComponent("package.json"))

        let scanned = ProjectScanner.scan(directories: [tempRoot.path], lastUsedByProject: [:])
        #expect(scanned.count >= 2)
    }

    @Test("空闲 indicator 为空的状态不遮蔽后续工具短指标")
    @MainActor
    func testEmptyIndicatorDoesNotShadowLaterTool() {
        final class DummyPlugin: CanopyPlugin {
            let id: String
            let displayName: String
            init(id: String, name: String) { self.id = id; self.displayName = name }
            func activate(_ kernel: Kernel) {}
            func deactivate() {}
        }
        let kernel = Kernel()
        kernel.settingsProvider = { UserSettings() }
        kernel.install(DummyPlugin(id: "com.test.first", name: "First"))
        kernel.install(DummyPlugin(id: "com.test.second", name: "Second"))
        kernel.replaceStatuses(owner: "com.test.first", with: [
            StatusContribution(id: "com.test.first.st", ownerID: "com.test.first", text: "Idle", systemImage: "circle", indicator: "")
        ])
        kernel.replaceStatuses(owner: "com.test.second", with: [
            StatusContribution(id: "com.test.second.st", ownerID: "com.test.second", text: "Active", systemImage: "bolt", indicator: "3")
        ])
        #expect(kernel.leadingStatus()?.ownerID == "com.test.second")
        #expect(kernel.leadingStatus()?.indicator == "3")
    }
}
