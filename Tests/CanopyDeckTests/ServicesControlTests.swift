@testable import CanopyProcessKit
import CanopyToolWire
import Darwin
import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("开发服务控制面与权限门控测试")
struct ServicesControlTests {
    @Test("控制协议 v7 服务载荷扁平 JSON 往返且不含 _0 包裹")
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
                text: "运行中的开发服务",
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

    @Test("ManagedService isStarting 与 customServiceID 协议往返及分组键一致")
    func testManagedServiceStartingAndCustomIdentity() throws {
        let project = ProjectSummary(
            name: "api-server",
            path: "/Users/test/app",
            packageManager: .custom,
            scripts: [CustomServiceSpec.DEFAULT_SCRIPT],
            customServiceID: "svc-api"
        )
        #expect(project.id == "custom:svc-api")
        #expect(project.matches(query: "custom"))
        #expect(project.matches(query: "API-SERVER"))

        let startingService = ManagedService(
            id: "1122334455667788",
            projectName: "api-server",
            projectPath: "/Users/test/app",
            script: CustomServiceSpec.DEFAULT_SCRIPT,
            packageManager: .custom,
            pid: 1234,
            pgid: 1234,
            startTimeSec: 1_700_000_000,
            startTimeUsec: 123,
            startedBy: .user,
            startedAt: 1_700_000_000,
            ports: [],
            openURL: nil,
            logPath: "/tmp/1122334455667788.log",
            isRunning: true,
            isStarting: true,
            customServiceID: "svc-api"
        )
        #expect(startingService.projectGroupKey == project.id)

        let resp = ControlResponse.success(id: "m1", payload: .services([startingService]))
        let json = ControlClient.encodeCompactJSON(resp)
        let decoded = try JSONDecoder().decode(ControlResponse.self, from: Data(json.utf8))
        #expect(decoded == resp)

        let runningPortless = ManagedService(
            id: "1122334455667788",
            projectName: "mp-weixin",
            projectPath: "/Users/test/uni-app",
            script: "dev:mp-weixin",
            packageManager: .npm,
            pid: 2345,
            pgid: 2345,
            startTimeSec: 1_700_000_000,
            startTimeUsec: 456,
            startedBy: .user,
            startedAt: 1_700_000_000,
            ports: [],
            logPath: "/tmp/uni.log",
            isRunning: true,
            isStarting: false
        )
        #expect(runningPortless.projectGroupKey == "/Users/test/uni-app")
        #expect(!runningPortless.isStarting)
    }

    @Test("CustomServiceSpec 字段校验覆盖非法输入、ID 约束、保留前缀、重名与 sanitizeList")
    func testCustomServiceSpecValidation() throws {
        let existing = CustomServiceSpec(
            id: "api-1",
            name: "API Server",
            workingDirectory: "/tmp/api",
            command: "uv run uvicorn app:app"
        )

        #expect(!CustomServiceSpec.isValidID(" api-1 "))
        #expect(CustomServiceSpec.validateFields(id: "  ", name: "ok", workingDirectory: "/tmp/a", command: "echo ok") == .failure(.invalidID))
        #expect(CustomServiceSpec.validateFields(id: "bad id!", name: "ok", workingDirectory: "/tmp/a", command: "echo ok") == .failure(.invalidID))
        #expect(CustomServiceSpec.validateFields(name: "  ", workingDirectory: "/tmp/a", command: "echo ok") == .failure(.emptyName))
        #expect(CustomServiceSpec.validateFields(name: "bad\nname", workingDirectory: "/tmp/a", command: "echo ok") == .failure(.invalidName))
        #expect(CustomServiceSpec.validateFields(name: "Custom:foo", workingDirectory: "/tmp/a", command: "echo ok") == .failure(.reservedNamePrefix))
        #expect(CustomServiceSpec.validateFields(name: String(repeating: "a", count: CustomServiceSpec.MAX_NAME_LENGTH + 1), workingDirectory: "/tmp/a", command: "echo ok") == .failure(.invalidName))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: " ", command: "echo ok") == .failure(.emptyDirectory))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: "relative/path", command: "echo ok") == .failure(.relativeDirectory))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: "/", command: "echo ok") == .failure(.invalidDirectory))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: "/tmp/a\0evil", command: "echo ok") == .failure(.invalidDirectory))
        let multiByteDir = "/" + String(repeating: "项", count: 400)
        #expect(multiByteDir.count < CustomServiceSpec.MAX_DIRECTORY_LENGTH)
        #expect(multiByteDir.utf8.count > CustomServiceSpec.MAX_DIRECTORY_LENGTH)
        #expect(CustomServiceSpec.validateDirectoryText(multiByteDir) == .failure(.invalidDirectory))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: "/tmp/a", command: "  ") == .failure(.emptyCommand))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: "/tmp/a", command: "echo\0bad") == .failure(.invalidCommand))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: "/tmp/a", command: "echo\u{07}bell") == .failure(.invalidCommand))
        #expect(CustomServiceSpec.validateFields(name: "ok", workingDirectory: "/tmp/a", command: String(repeating: "x", count: CustomServiceSpec.MAX_COMMAND_LENGTH + 1)) == .failure(.invalidCommand))
        #expect(CustomServiceSpec.validateFields(name: "api server", workingDirectory: "/tmp/b", command: "echo 2", existing: [existing]) == .failure(.duplicateName))

        let full = (0..<CustomServiceSpec.MAX_CUSTOM_SERVICES).map { idx in
            CustomServiceSpec(id: "svc-\(idx)", name: "Svc \(idx)", workingDirectory: "/tmp/s\(idx)", command: "echo \(idx)")
        }
        #expect(CustomServiceSpec.validateFields(name: "overflow", workingDirectory: "/tmp/ov", command: "echo ov", existing: full) == .failure(.tooManyServices))

        let edited = try CustomServiceSpec.validateFields(
            id: existing.id,
            name: "API Server",
            workingDirectory: "/tmp/api",
            command: "uv run uvicorn app:app --reload",
            existing: [existing]
        ).get()
        #expect(edited.id == existing.id)
        #expect(edited.command == "uv run uvicorn app:app --reload")

        let sanitized = CustomServiceSpec.sanitizeList([
            existing,
            CustomServiceSpec(id: "api-1", name: "Duplicate ID", workingDirectory: "/tmp/dup", command: "echo 1"),
            CustomServiceSpec(id: " api-1 ", name: "Padded Duplicate ID", workingDirectory: "/tmp/pad", command: "echo pad"),
            CustomServiceSpec(id: "bad/id", name: "Bad ID", workingDirectory: "/tmp/bad", command: "echo 2"),
            CustomServiceSpec(id: "nul-cmd", name: "Bad Cmd", workingDirectory: "/tmp/nul", command: "echo\0x"),
            CustomServiceSpec(id: "valid-2", name: "Worker", workingDirectory: "/tmp/w", command: "echo ok")
        ])
        #expect(sanitized.valid.map(\.id) == ["api-1", "valid-2"])
        #expect(sanitized.rejectedCount == 4)

        let overLimit = (0..<(CustomServiceSpec.MAX_CUSTOM_SERVICES + 2)).map { idx in
            CustomServiceSpec(id: "lim-\(idx)", name: "Limit \(idx)", workingDirectory: "/tmp/l\(idx)", command: "echo \(idx)")
        }
        let limited = CustomServiceSpec.sanitizeList(overLimit)
        #expect(limited.valid.count == CustomServiceSpec.MAX_CUSTOM_SERVICES)
        #expect(limited.rejectedCount == 2)
    }

    @Test("旧配置缺失 customServices 时默认为空、往返一致且单条损坏不清空权限字段")
    func testCustomServicesSettingsDefaultAndRoundTrip() throws {
        let data = try #require("{\"launchAtLogin\":false}".data(using: .utf8))
        let decoded = try JSONDecoder().decode(UserSettings.self, from: data)
        #expect(decoded.customServices.isEmpty)

        let spec = CustomServiceSpec(
            id: "worker-1",
            name: "Worker",
            workingDirectory: "/tmp/worker",
            command: "go run ./cmd/worker"
        )
        let populated = UserSettings(customServices: [spec])
        let encoded = try JSONEncoder().encode(populated)
        let roundTripped = try JSONDecoder().decode(UserSettings.self, from: encoded)
        #expect(roundTripped.customServices == [spec])

        let mixedJSON = """
        {
          "assistantHiddenCommandIDs": ["com.canopydeck.plugin.services.logs"],
          "customServices": [
            {"id":"good-1","name":"Good","workingDirectory":"/tmp/good","command":"echo ok"},
            {"id":123,"name":"BrokenObj"},
            "not-an-object",
            [1, 2],
            null,
            {"id":"good-2","name":"Good 2","workingDirectory":"/tmp/good2","command":"sleep 10"}
          ]
        }
        """
        let lossyDecoded = try JSONDecoder().decode(UserSettings.self, from: Data(mixedJSON.utf8))
        #expect(lossyDecoded.assistantHiddenCommandIDs == ["com.canopydeck.plugin.services.logs"])
        #expect(lossyDecoded.customServices.map(\.id) == ["good-1", "good-2"])
    }

    @Test("ProjectScanner resolveProject 处理 custom:<id>、重复 ID 与跨类型大小写碰撞")
    func testProjectScannerResolveCustomServices() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy_resolve_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let canonical = ProjectScanner.canonicalPath(tempDir.path)

        let manifest = ProjectSummary(name: "shared", packageName: "@org/api", path: canonical, packageManager: .pnpm, scripts: ["dev"])
        let custom1 = CustomServiceSpec(id: "c1", name: "Backend", workingDirectory: canonical, command: "go run .").makeProjectSummary()
        let custom2 = CustomServiceSpec(id: "c2", name: "Worker", workingDirectory: canonical, command: "cargo run").makeProjectSummary()
        let custom1Dup = CustomServiceSpec(id: "c1", name: "Backend Dup", workingDirectory: canonical, command: "go run .").makeProjectSummary()
        let customCollide = CustomServiceSpec(id: "c3", name: "@ORG/API", workingDirectory: canonical, command: "echo api").makeProjectSummary()

        // 精确 custom:<id> 匹配（大小写不敏感拦截保留前缀）、未命中与重复 ID 歧义。
        let manifestWithCustomPkg = ProjectSummary(name: "pkg", packageName: "CUSTOM:c1", path: canonical + "/sub", packageManager: .npm, scripts: ["dev"])
        #expect(ProjectScanner.resolveProject("custom:c1", in: [manifest, custom1, custom2]) == .found(custom1))
        #expect(ProjectScanner.resolveProject("CUSTOM:c1", in: [manifestWithCustomPkg, custom1]) == .found(custom1))
        #expect(ProjectScanner.resolveProject("custom:missing", in: [manifest, custom1, custom2]) == .notFound)
        if case .ambiguous(let dupMatches) = ProjectScanner.resolveProject("custom:c1", in: [custom1, custom1Dup]) {
            #expect(dupMatches.count == 2)
        } else {
            Issue.record("expected ambiguous result for duplicate custom IDs")
        }

        // 自定义服务名与 manifest packageName 大小写碰撞返回歧义。
        if case .ambiguous(let collideMatches) = ProjectScanner.resolveProject("@org/api", in: [manifest, customCollide]) {
            #expect(Set(collideMatches.map(\.id)) == Set([manifest.id, customCollide.id]))
        } else {
            Issue.record("expected ambiguous result for custom name colliding with packageName")
        }

        // 同目录存在 manifest 与 custom 时，路径查询优先命中 manifest。
        #expect(ProjectScanner.resolveProject(tempDir.path, in: [custom1, manifest]) == .found(manifest))
        // 仅单个 custom 时，路径查询命中该 custom。
        #expect(ProjectScanner.resolveProject(tempDir.path, in: [custom1]) == .found(custom1))
        // 仅多个 custom 共用目录时，路径查询报歧义。
        if case .ambiguous(let matches) = ProjectScanner.resolveProject(tempDir.path, in: [custom1, custom2]) {
            #expect(matches.map(\.id) == ["custom:c1", "custom:c2"])
        } else {
            Issue.record("expected ambiguous result for two custom services sharing one directory")
        }
    }

    @Test("CustomServiceEditorLogic 校验目录、符号链接规范化，并在运行或启动中阻止编辑/删除")
    @MainActor
    func testCustomServiceEditorLogicSaveAndDelete() throws {
        let suiteName = "com.canopydeck.tests.custom-service.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SettingsStore(userDefaults: defaults)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy_editor_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let linkDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy_editor_link_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: tempDir)
        defer {
            try? FileManager.default.removeItem(at: linkDir)
            try? FileManager.default.removeItem(at: tempDir)
        }

        if case .failure = CustomServiceEditorLogic.save(
            editingID: nil,
            name: "Rel",
            workingDirectory: "relative/dir",
            command: "echo ok",
            settingsStore: store
        ) {} else {
            Issue.record("expected failure for relative directory")
        }

        if case .failure = CustomServiceEditorLogic.save(
            editingID: nil,
            name: "Root",
            workingDirectory: "/",
            command: "echo ok",
            settingsStore: store
        ) {} else {
            Issue.record("expected failure for root directory")
        }

        if case .failure = CustomServiceEditorLogic.save(
            editingID: nil,
            name: "NulPath",
            workingDirectory: tempDir.path + "\0evil",
            command: "echo ok",
            settingsStore: store
        ) {} else {
            Issue.record("expected failure for directory containing NUL")
        }

        if case .failure = CustomServiceEditorLogic.save(
            editingID: nil,
            name: "Missing",
            workingDirectory: tempDir.appendingPathComponent("nonexistent").path,
            command: "echo ok",
            settingsStore: store
        ) {} else {
            Issue.record("expected failure for missing directory")
        }

        // 通过符号链接传入目录时，落盘必须为 realpath 规范化路径。
        let created: CustomServiceSpec
        if case .saved(let spec) = CustomServiceEditorLogic.save(
            editingID: nil,
            name: "Demo Worker",
            workingDirectory: linkDir.path,
            command: "sleep 30",
            settingsStore: store
        ) {
            created = spec
        } else {
            Issue.record("expected save success")
            return
        }
        #expect(store.settings.customServices == [created])
        #expect(created.workingDirectory == ProjectScanner.canonicalPath(tempDir.path))

        let running = ManagedService(
            id: "deadbeef00112233",
            projectName: created.name,
            projectPath: created.workingDirectory,
            script: CustomServiceSpec.DEFAULT_SCRIPT,
            packageManager: .custom,
            pid: 7777,
            pgid: 7777,
            startTimeSec: 1_700_000_000,
            startTimeUsec: 0,
            startedBy: .user,
            startedAt: 1_700_000_000,
            logPath: "/tmp/demo.log",
            isRunning: true,
            isStarting: false,
            customServiceID: created.id
        )

        if case .blockedRunning = CustomServiceEditorLogic.delete(created, runningServices: [running], settingsStore: store) {
            #expect(store.settings.customServices.count == 1)
        } else {
            Issue.record("expected delete blocked while running")
        }

        if case .blockedRunning = CustomServiceEditorLogic.delete(created, runningServices: [], isStarting: true, settingsStore: store) {
            #expect(store.settings.customServices.count == 1)
        } else {
            Issue.record("expected delete blocked while starting")
        }

        if case .failure = CustomServiceEditorLogic.save(
            editingID: created.id,
            name: "Renamed",
            workingDirectory: created.workingDirectory,
            command: "sleep 60",
            runningServices: [running],
            settingsStore: store
        ) {} else {
            Issue.record("expected edit blocked while running")
        }

        #expect(ServicesViewModel.hasNoConfiguredEntries(scanDirectories: [], customServices: [], runningServices: []))
        #expect(!ServicesViewModel.hasNoConfiguredEntries(scanDirectories: [], customServices: [created], runningServices: []))
        #expect(!ServicesViewModel.hasNoConfiguredEntries(scanDirectories: [], customServices: [], runningServices: [running]))

        #expect(CustomServiceEditorLogic.delete(created, runningServices: [], settingsStore: store) == .deleted)
        #expect(store.settings.customServices.isEmpty)

        // 验证按索引删除仅删目标条目，不误删同 ID 副本，越界与 ID 不匹配返回 .notFound。
        store.update { settings in
            settings.customServices = [created, CustomServiceSpec(id: created.id, name: "Dup", workingDirectory: created.workingDirectory, command: "echo dup")]
        }
        #expect(CustomServiceEditorLogic.deleteByIndex(at: 99, specID: created.id, runningServices: [], settingsStore: store) == .notFound)
        #expect(CustomServiceEditorLogic.deleteByIndex(at: 1, specID: "wrong-id", runningServices: [], settingsStore: store) == .notFound)
        #expect(CustomServiceEditorLogic.deleteByIndex(at: 1, specID: created.id, runningServices: [], settingsStore: store) == .deleted)
        #expect(store.settings.customServices.count == 1)
        #expect(store.settings.customServices.first?.name == "Demo Worker")
    }

    @Test("ExternalToolPlugin 在工具未启动或已退出时不误报自定义服务同步失败")
    @MainActor
    func testExternalToolPluginPushPreferencesWithoutSession() {
        let kernel = Kernel()
        let plugin = ExternalToolPlugin(
            id: "com.test.services-no-session",
            displayName: "测试服务",
            executableName: "CanopyDoesNotExist",
            receivesScanDirectories: true
        )
        plugin.activate(kernel)
        let logCountBefore = kernel.logs.count
        plugin.pushPreferences()
        #expect(kernel.logs.count == logCountBefore)
        plugin.deactivate()
    }

    @Test("ProjectScriptClassifier 统一语义分类、排序与默认脚本回退")
    func testProjectScriptClassifier() {
        let project = ProjectSummary(
            name: "demo",
            path: "/tmp/demo",
            packageManager: .pnpm,
            scripts: ProjectScriptClassifier.sortScripts([
                "lint", "build", "build:prod", "dev:mp-weixin", "developer", "dev", "dev-server", "start", "test", "type-check", "clean"
            ])
        )
        #expect(project.scripts.first == "dev")
        #expect(ProjectScriptClassifier.category(for: "dev") == .dev)
        #expect(ProjectScriptClassifier.category(for: "dev:mp-weixin") == .dev)
        #expect(ProjectScriptClassifier.category(for: "dev-server") == .dev)
        #expect(ProjectScriptClassifier.category(for: "build:prod") == .build)
        #expect(ProjectScriptClassifier.category(for: "type-check") == .check)
        #expect(ProjectScriptClassifier.category(for: "developer") == .general)
        let grouped = ProjectScriptClassifier.grouped(for: project)
        #expect(grouped.map(\.category) == [.dev, .build, .check, .general])
        #expect(grouped[0].scripts == ["dev", "start", "dev-server", "dev:mp-weixin"])
        #expect(grouped[1].scripts == ["build", "build:prod"])
        #expect(grouped[2].scripts == ["lint", "test", "type-check"])
        #expect(grouped[3].scripts == ["clean", "developer"])

        #expect(ProjectScriptClassifier.defaultScript(for: project, preferredByProject: [:]) == "dev")
        #expect(ProjectScriptClassifier.defaultScript(for: project, preferredByProject: [project.id: "dev:mp-weixin"]) == "dev:mp-weixin")
        #expect(ProjectScriptClassifier.defaultScript(for: project, preferredByProject: [project.id: "deleted-script"]) == "dev")

        let customProject = ProjectSummary(
            name: "api",
            path: "/tmp/api",
            packageManager: .custom,
            scripts: [CustomServiceSpec.DEFAULT_SCRIPT],
            customServiceID: "api-1"
        )
        let customGrouped = ProjectScriptClassifier.grouped(for: customProject)
        #expect(customGrouped.count == 1)
        #expect(customGrouped[0].category == .dev)
        #expect(customGrouped[0].scripts == [CustomServiceSpec.DEFAULT_SCRIPT])

        // 大小写碰撞时保持确定性字典序（"DEV" < "dev"）。
        let tiedA = ProjectScriptClassifier.sortScripts(["dev", "DEV"])
        let tiedB = ProjectScriptClassifier.sortScripts(["DEV", "dev"])
        #expect(tiedA == tiedB)
        #expect(tiedA == ["DEV", "dev"])
    }

    @Test("validatedLogFileURL 仅放行受控日志目录内的普通 .log 文件，拒绝软链/越界/可执行文件")
    @MainActor
    func testValidatedLogFileURLRejectsUnsafeTargets() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy_log_check_\(UUID().uuidString)", isDirectory: true)
        let logsDir = root.appendingPathComponent("Services/logs", isDirectory: true)
        let outsideDir = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let validLog = logsDir.appendingPathComponent("0123456789abcdef.log")
        try "ok\n".write(to: validLog, atomically: true, encoding: .utf8)
        let cmdFile = logsDir.appendingPathComponent("evil.command")
        try "#!/bin/sh\necho hi\n".write(to: cmdFile, atomically: true, encoding: .utf8)
        let outsideLog = outsideDir.appendingPathComponent("other.log")
        try "secret\n".write(to: outsideLog, atomically: true, encoding: .utf8)
        let symlinkLog = logsDir.appendingPathComponent("link.log")
        try FileManager.default.createSymbolicLink(atPath: symlinkLog.path, withDestinationPath: outsideLog.path)

        #expect(ServicesViewModel.validatedLogFileURL(validLog.path, allowedLogsRoot: logsDir) != nil)
        #expect(ServicesViewModel.validatedLogFileURL("", allowedLogsRoot: logsDir) == nil)
        #expect(ServicesViewModel.validatedLogFileURL(cmdFile.path, allowedLogsRoot: logsDir) == nil)
        #expect(ServicesViewModel.validatedLogFileURL(outsideLog.path, allowedLogsRoot: logsDir) == nil)
        #expect(ServicesViewModel.validatedLogFileURL(symlinkLog.path, allowedLogsRoot: logsDir) == nil)
    }

    @Test("删除自定义服务与移除扫描目录会清理对应 pinnedProjectIDs 与 lastScriptByProject")
    @MainActor
    func testDeleteCustomServiceAndRemoveDirPrunePreferences() {
        let suiteName = "test.canopydeck.prune.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(userDefaults: defaults)

        let spec = CustomServiceSpec(id: "svc-a", name: "SvcA", workingDirectory: "/tmp/a", command: "echo a")
        store.update { settings in
            settings.serviceScanDirectories = ["/tmp/root-a", "/tmp/root-a/nested"]
            settings.customServices = [spec]
            settings.pinnedProjectIDs = [spec.projectID, "/tmp/root-a/app1", "/tmp/root-a/nested/app2"]
            settings.lastScriptByProject = [
                spec.projectID: "run",
                "/tmp/root-a/app1": "dev",
                "/tmp/root-a/nested/app2": "start"
            ]
        }

        #expect(CustomServiceEditorLogic.delete(spec, runningServices: [], settingsStore: store) == .deleted)
        #expect(!store.settings.pinnedProjectIDs.contains(spec.projectID))
        #expect(store.settings.lastScriptByProject[spec.projectID] == nil)

        ServiceDirectoryPicker.removeDirectory("/tmp/root-a", from: store)
        #expect(!store.settings.pinnedProjectIDs.contains("/tmp/root-a/app1"))
        #expect(store.settings.lastScriptByProject["/tmp/root-a/app1"] == nil)
        // 仍被剩余扫描目录 `/tmp/root-a/nested` 覆盖的条目不应被误删。
        #expect(store.settings.pinnedProjectIDs.contains("/tmp/root-a/nested/app2"))
        #expect(store.settings.lastScriptByProject["/tmp/root-a/nested/app2"] == "start")

        // 空路径、空格路径或根目录不得误删其他置顶项；剩余扫描目录含空串或根目录时也不得禁用正常裁剪。
        store.update { settings in
            settings.serviceScanDirectories = ["", "   ", "/", "/tmp/root-b"]
            settings.pinnedProjectIDs = ["/tmp/root-b/app3", "/tmp/other/app4"]
        }
        ServiceDirectoryPicker.removeDirectory("", from: store)
        #expect(store.settings.pinnedProjectIDs == ["/tmp/root-b/app3", "/tmp/other/app4"])
        ServiceDirectoryPicker.removeDirectory("   ", from: store)
        #expect(store.settings.pinnedProjectIDs == ["/tmp/root-b/app3", "/tmp/other/app4"])
        ServiceDirectoryPicker.removeDirectory("/", from: store)
        #expect(store.settings.pinnedProjectIDs == ["/tmp/root-b/app3", "/tmp/other/app4"])
        store.update { settings in
            settings.serviceScanDirectories = ["", "/", "/tmp/root-b"]
        }
        #expect(store.settings.serviceScanDirectories.contains(""))
        #expect(store.settings.serviceScanDirectories.contains("/"))
        ServiceDirectoryPicker.removeDirectory("/tmp/root-b", from: store)
        #expect(store.settings.pinnedProjectIDs == ["/tmp/other/app4"])
    }

    @Test("boundedDisplayLine 与 TerminalTextSanitizer 截断 CSI/OSC/ST 转义序列时不泄漏参数文本")
    func testBoundedDisplayLineStripsPartialEscapeSequence() {
        let byteLimit = FluidTheme.Dimension.SERVICES_LOG_DISPLAY_LINE_MAX_CHARS * 8
        let ansiUnit = "\u{1B}[31m"
        let visiblePrefix = "OK-"

        // 构造字节 4096 恰好落在 `\u{1B}[38;5` 之后（`\u{1B}[38;5` 占 6 字节，故前缀凑到 4090 字节）。
        let csiTargetPrefixBytes = byteLimit - 6
        let csiPadCount = (csiTargetPrefixBytes - visiblePrefix.utf8.count) / ansiUnit.utf8.count
        let csiFillerBytes = csiTargetPrefixBytes - visiblePrefix.utf8.count - csiPadCount * ansiUnit.utf8.count
        let csiLine = visiblePrefix
            + String(repeating: ansiUnit, count: csiPadCount)
            + String(repeating: "x", count: csiFillerBytes)
            + "\u{1B}[38;5;196mTAIL"
        let csiSlice = String(decoding: csiLine.utf8.prefix(byteLimit), as: UTF8.self)
        #expect(csiLine.utf8.count > byteLimit)
        #expect(csiSlice.hasSuffix("\u{1B}[38;5"))
        let csiDisplay = ServicePresentationHelper.boundedDisplayLine(csiLine)
        #expect(csiDisplay.hasPrefix("OK-"))
        #expect(!csiDisplay.contains("38;5"))
        #expect(!csiDisplay.contains("\u{1B}"))
        #expect(csiDisplay.hasSuffix("…"))

        // 构造字节 4096 恰好劈开 OSC 的 ST 终止符（`ESC \`），使预截断结尾为 `\u{1B}]8;;https://example.com\u{1B}`。
        let partialOSC = "\u{1B}]8;;https://example.com\u{1B}"
        let oscTargetPrefixBytes = byteLimit - partialOSC.utf8.count
        let oscPadCount = (oscTargetPrefixBytes - visiblePrefix.utf8.count) / ansiUnit.utf8.count
        let oscFillerBytes = oscTargetPrefixBytes - visiblePrefix.utf8.count - oscPadCount * ansiUnit.utf8.count
        let oscLine = visiblePrefix
            + String(repeating: ansiUnit, count: oscPadCount)
            + String(repeating: "x", count: oscFillerBytes)
            + partialOSC + "\\TAIL"
        let oscSlice = String(decoding: oscLine.utf8.prefix(byteLimit), as: UTF8.self)
        #expect(oscLine.utf8.count > byteLimit)
        #expect(oscSlice.hasSuffix(partialOSC))
        let oscDisplay = ServicePresentationHelper.boundedDisplayLine(oscLine)
        #expect(oscDisplay.hasPrefix("OK-"))
        #expect(!oscDisplay.contains("example.com"))
        #expect(!oscDisplay.contains("8;;"))
        #expect(!oscDisplay.contains("\u{1B}"))
        #expect(oscDisplay.hasSuffix("…"))

        // <= 4096 字节路径（如上游 truncateUTF8 1024B 截断后的 errorTail）也必须在源头剥离未闭合 CSI/OSC/ST。
        #expect(ServicePresentationHelper.boundedDisplayLine("OK-\u{1B}[38;5;196") == "OK-")
        #expect(ServicePresentationHelper.boundedDisplayLine("OK-\u{1B}]8;;https://example.com") == "OK-")
        #expect(ServicePresentationHelper.boundedDisplayLine("OK-\u{1B}]8;;https://example.com\u{1B}") == "OK-")
        // 配对正向用例：完整转义后的正文必须保留，且换行后的正文不得被未闭合 CSI 吞掉。
        #expect(ServicePresentationHelper.boundedDisplayLine("OK-\u{1B}[31mTAIL\u{1B}[0m") == "OK-TAIL")
        let newlineSafe = TerminalTextSanitizer.sanitize("A\u{1B}[38;5;196\nKEEP", collapseNewlines: true)
        #expect(newlineSafe.contains("KEEP"))
        #expect(!newlineSafe.contains("\u{1B}"))
    }

    @Test("ProjectsWindowView.resolveSelection 在自定义服务异步同步期间保留新建项选中态")
    @MainActor
    func testProjectsWindowResolveSelectionPreservesPendingCustomService() {
        let existing: ProjectsWindowView.SelectionTarget = .project("/tmp/existing")
        let pendingID = "\(CustomServiceSpec.ID_PREFIX)new-svc"
        let pendingTarget: ProjectsWindowView.SelectionTarget = .project(pendingID)

        // 无豁免时（旧行为）会被覆写为 validTargets.first。
        let withoutPending = ProjectsWindowView.resolveSelection(
            current: pendingTarget,
            validTargets: [existing],
            pendingCustomProjectID: nil,
            knownProjectIDs: ["/tmp/existing"],
            customProjectIDs: [pendingID]
        )
        #expect(withoutPending.selection == existing)
        #expect(withoutPending.nextPendingID == nil)

        // 新建后、snapshot.projects 尚未包含时，必须保留选中态并维持 pending。
        let waitingSync = ProjectsWindowView.resolveSelection(
            current: pendingTarget,
            validTargets: [existing],
            pendingCustomProjectID: pendingID,
            knownProjectIDs: ["/tmp/existing"],
            customProjectIDs: [pendingID]
        )
        #expect(waitingSync.selection == pendingTarget)
        #expect(waitingSync.nextPendingID == pendingID)

        // 快照同步到达且满足筛选条件：保留选中并清除 pending。
        let syncedVisible = ProjectsWindowView.resolveSelection(
            current: pendingTarget,
            validTargets: [existing, pendingTarget],
            pendingCustomProjectID: pendingID,
            knownProjectIDs: ["/tmp/existing", pendingID],
            customProjectIDs: [pendingID]
        )
        #expect(syncedVisible.selection == pendingTarget)
        #expect(syncedVisible.nextPendingID == nil)

        // 快照同步到达但被筛选条件排除：清除 pending 并回退至首个有效项。
        let syncedFilteredOut = ProjectsWindowView.resolveSelection(
            current: pendingTarget,
            validTargets: [existing],
            pendingCustomProjectID: pendingID,
            knownProjectIDs: ["/tmp/existing", pendingID],
            customProjectIDs: [pendingID]
        )
        #expect(syncedFilteredOut.selection == existing)
        #expect(syncedFilteredOut.nextPendingID == nil)

        // 同步前已从 customServices 删除：立即清除 pending 并回退至首个有效项。
        let deletedBeforeSync = ProjectsWindowView.resolveSelection(
            current: pendingTarget,
            validTargets: [existing],
            pendingCustomProjectID: pendingID,
            knownProjectIDs: ["/tmp/existing"],
            customProjectIDs: []
        )
        #expect(deletedBeforeSync.selection == existing)
        #expect(deletedBeforeSync.nextPendingID == nil)
    }

    @Test("ServicesViewModel.pruneStaleState 会清理失效的 recent/search/running 展开态")
    @MainActor
    func testPruneStaleStateClearsExpandedProjectKey() {
        let kernel = Kernel()
        let vm = ServicesViewModel(kernel: kernel)
        let project = ProjectSummary(name: "demo", path: "/tmp/demo", packageManager: .npm, scripts: ["dev"])
        let running = ManagedService(
            id: "svc-1",
            projectName: "demo",
            projectPath: "/tmp/demo",
            script: "dev",
            packageManager: .npm,
            pid: 100,
            pgid: 100,
            startTimeSec: 1,
            startTimeUsec: 0,
            startedBy: .user,
            startedAt: 10,
            logPath: "/tmp/svc-1.log"
        )

        vm.expandedProjectKey = "recent:\(project.id)"
        vm.pruneStaleState(for: [], exits: [], projects: [project])
        #expect(vm.expandedProjectKey == "recent:\(project.id)")
        vm.pruneStaleState(for: [running], exits: [], projects: [project])
        #expect(vm.expandedProjectKey == nil)

        vm.expandedProjectKey = "search:\(project.id)"
        vm.pruneStaleState(for: [], exits: [], projects: [project])
        #expect(vm.expandedProjectKey == "search:\(project.id)")
        vm.pruneStaleState(for: [], exits: [], projects: [])
        #expect(vm.expandedProjectKey == nil)

        vm.expandedProjectKey = "running:\(ServicesViewModel.instanceKey(for: running))"
        vm.pruneStaleState(for: [], exits: [], projects: [project])
        #expect(vm.expandedProjectKey == nil)
    }

    @Test("一次性任务分类、durationSeconds 溢出防护与 completedExit 协议 v7 往返及日志脱敏")
    @MainActor
    func testOneShotTaskClassificationAndCompletedExitRecord() async throws {
        #expect(ProjectScriptClassifier.isOneShotTask("build", packageManager: .pnpm))
        #expect(ProjectScriptClassifier.isOneShotTask("build:prod", packageManager: .npm))
        #expect(ProjectScriptClassifier.isOneShotTask("test", packageManager: .bun))
        #expect(ProjectScriptClassifier.isOneShotTask("lint", packageManager: .yarn))
        #expect(ProjectScriptClassifier.isOneShotTask("docker:build", packageManager: .npm))
        #expect(ProjectScriptClassifier.isOneShotTask("build:ui", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("dev", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("start", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("build", packageManager: .custom))
        #expect(!ProjectScriptClassifier.isOneShotTask("build:watch", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("build-watch", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("test:watch", packageManager: .bun))
        #expect(!ProjectScriptClassifier.isOneShotTask("tsc:watch", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("lint:watch", packageManager: .yarn))
        #expect(!ProjectScriptClassifier.isOneShotTask("build:serve", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("build:dev", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("build:preview", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("dist:preview", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("build:run", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("app:build:watch", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("docker", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("docker:dev", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("docker:build:up", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("docker:build:run", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("docker:build:compose", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("test:ui", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("test:e2e:ui", packageManager: .pnpm))
        #expect(!ProjectScriptClassifier.isOneShotTask("e2e:ui", packageManager: .npm))
        #expect(!ProjectScriptClassifier.isOneShotTask("storybook:build", packageManager: .npm))

        let completed = ExitedServiceRecord(
            serviceID: "build-01",
            projectName: "demo",
            projectPath: "/tmp/demo",
            script: "build",
            packageManager: .pnpm,
            startedBy: .user,
            startedAt: 100.0,
            exitedAt: 112.4,
            exitCode: 0,
            signal: nil,
            exitReason: .completed,
            logPath: "/tmp/build-01.log",
            errorTail: ["build ok"]
        )
        #expect(!completed.exitReason.isFailure)
        #expect(completed.durationSeconds == 12)
        #expect(ServiceExitReason.exitedNonZero.isFailure)
        #expect(ServiceExitReason.signaled.isFailure)
        #expect(ServiceExitReason.exitedUnknown.isFailure)

        // 极端与非法时间戳不得触发 Int 强转崩溃。
        let overflow = ExitedServiceRecord(
            serviceID: "ovf",
            projectName: "demo",
            projectPath: "/tmp/demo",
            script: "build",
            packageManager: .pnpm,
            startedBy: .user,
            startedAt: 0,
            exitedAt: 1e20,
            exitCode: 0,
            exitReason: .completed,
            logPath: "/tmp/ovf.log"
        )
        #expect(overflow.durationSeconds == Int.max)

        let negative = ExitedServiceRecord(
            serviceID: "neg",
            projectName: "demo",
            projectPath: "/tmp/demo",
            script: "build",
            packageManager: .pnpm,
            startedBy: .user,
            startedAt: 200,
            exitedAt: 100,
            exitCode: 0,
            exitReason: .completed,
            logPath: "/tmp/neg.log"
        )
        #expect(negative.durationSeconds == 0)

        let nanRecord = ExitedServiceRecord(
            serviceID: "nan",
            projectName: "demo",
            projectPath: "/tmp/demo",
            script: "build",
            packageManager: .pnpm,
            startedBy: .user,
            startedAt: .nan,
            exitedAt: .infinity,
            exitCode: 0,
            exitReason: .completed,
            logPath: "/tmp/nan.log"
        )
        #expect(nanRecord.durationSeconds == 0)

        let encoded = try JSONEncoder().encode(ControlResponse.success(id: "done-1", payload: .serviceExits([completed])))
        let decoded = try JSONDecoder().decode(ControlResponse.self, from: encoded)
        #expect(decoded.protocolVersion == CONTROL_PROTOCOL_VERSION)
        if case .serviceExits(let items)? = decoded.payload {
            #expect(items == [completed])
        } else {
            Issue.record("expected serviceExits payload")
        }

        // Fast-completed ServiceEnsureResult 协议往返及 logs 关闭时剥离 completedExit.errorTail。
        let finishedService = ManagedService(
            id: "build-01",
            projectName: "demo",
            projectPath: "/tmp/demo",
            script: "build",
            packageManager: .pnpm,
            pid: 999,
            pgid: 999,
            startTimeSec: 100,
            startTimeUsec: 0,
            startedBy: .ai,
            startedAt: 100,
            ports: [],
            logPath: "/tmp/build-01.log",
            isRunning: false,
            isStarting: false
        )
        let ensureResult = ServiceEnsureResult(
            service: finishedService,
            reused: false,
            logTail: ["secret tail"],
            completedExit: completed
        )
        let ensureResp = ControlResponse.success(id: "ens-1", payload: .serviceEnsure(ensureResult))
        let ensureDecoded = try JSONDecoder().decode(ControlResponse.self, from: JSONEncoder().encode(ensureResp))
        #expect(ensureDecoded == ensureResp)

        let owner = BuiltInPluginIDs.services
        let kernel = Kernel()
        kernel.settingsProvider = {
            UserSettings(assistantHiddenCommandIDs: [AssistantCommandPolicy.servicesLogs])
        }
        kernel.replaceCommands(owner: owner, with: [
            CommandContribution(
                id: AssistantCommandPolicy.servicesEnsure,
                ownerID: owner,
                title: "启动或复用服务",
                systemImage: "play.circle",
                requiresParameters: true
            ) { _ in
                CommandRunResult(message: "已完成 demo（build）", isFailure: false, serviceEnsure: ensureResult)
            },
            CommandContribution(
                id: AssistantCommandPolicy.servicesRestart,
                ownerID: owner,
                title: "重启服务",
                systemImage: "arrow.triangle.2.circlepath",
                requiresParameters: true
            ) { _ in
                CommandRunResult(message: "已完成 demo（build）", isFailure: false, serviceEnsure: ensureResult)
            },
            CommandContribution(
                id: AssistantCommandPolicy.servicesStop,
                ownerID: owner,
                title: "停止服务",
                systemImage: "stop.circle",
                requiresParameters: true
            ) { _ in
                CommandRunResult(message: "ok", isFailure: false)
            },
            CommandContribution(
                id: AssistantCommandPolicy.servicesLogs,
                ownerID: owner,
                title: "读取服务日志",
                systemImage: "doc.text",
                requiresParameters: true
            ) { _ in
                CommandRunResult(message: "ok", isFailure: false)
            }
        ])
        let redactedResp = await KernelControlServer.handle(
            request: ControlRequest(id: "ens-redacted", op: .ensureService(project: "demo", script: "build", source: .ai)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(redactedResp.ok)
        if case .serviceEnsure(let payload)? = redactedResp.payload {
            #expect(payload.service.isRunning == false)
            #expect(payload.logTail.isEmpty)
            #expect(payload.completedExit?.errorTail.isEmpty == true)
        } else {
            Issue.record("expected redacted serviceEnsure payload")
        }

        let redactedRestartResp = await KernelControlServer.handle(
            request: ControlRequest(id: "rst-redacted", op: .restartService(serviceID: "build-01")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(redactedRestartResp.ok)
        if case .serviceEnsure(let payload)? = redactedRestartResp.payload {
            #expect(payload.service.isRunning == false)
            #expect(payload.logTail.isEmpty)
            #expect(payload.completedExit?.errorTail.isEmpty == true)
        } else {
            Issue.record("expected redacted restart serviceEnsure payload")
        }

        // 配对正例：开放 services.logs 时必须完整保留 logTail 与 completedExit.errorTail。
        kernel.settingsProvider = { UserSettings() }
        let allowedResp = await KernelControlServer.handle(
            request: ControlRequest(id: "ens-allowed", op: .ensureService(project: "demo", script: "build", source: .ai)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(allowedResp.ok)
        if case .serviceEnsure(let payload)? = allowedResp.payload {
            #expect(payload.logTail == ["secret tail"])
            #expect(payload.completedExit?.errorTail == ["build ok"])
        } else {
            Issue.record("expected unredacted serviceEnsure payload")
        }
    }
}
