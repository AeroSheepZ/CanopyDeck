import CanopyToolWire
import Darwin
import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("ControlWire 与控制面服务端测试")
struct ControlWireTests {
    private func makeTempSocketURL() -> URL {
        // 使用 /tmp 短路径，避免超过 macOS sockaddr_un.sun_path 104 字节上限。
        URL(fileURLWithPath: "/tmp/canopy-ctrl-\(UUID().uuidString.prefix(8)).sock")
    }

    @Test("控制面帧编码与解码往返一致")
    func testControlPacketRoundTrip() throws {
        let request = ControlRequest(
            id: "req-1",
            op: .callCommand(commandID: "com.example.run", paths: ["/tmp/a", "/tmp/b"])
        )
        let packet = try ToolFraming.encodePacket(request, maxBytes: CONTROL_MAX_FRAME_BYTES)
        let header = packet.prefix(MemoryLayout<UInt32>.size)
        let length = try ToolFraming.decodeLengthPrefix(Data(header), maxBytes: CONTROL_MAX_FRAME_BYTES)
        let body = packet.dropFirst(MemoryLayout<UInt32>.size)
        #expect(body.count == length)
        let decoded = try JSONDecoder().decode(ControlRequest.self, from: body)
        #expect(decoded == request)

        let pingResponse = ControlResponse.success(
            id: "resp-1",
            payload: .ping(ControlPingInfo(
                appVersion: "vtest",
                protocolVersion: CONTROL_PROTOCOL_VERSION,
                pluginCount: 1,
                openCommandCount: 2
            ))
        )
        let compactJSON = ControlClient.encodeCompactJSON(pingResponse)
        #expect(!compactJSON.contains("\"_0\""))
        let decodedResponse = try JSONDecoder().decode(ControlResponse.self, from: Data(compactJSON.utf8))
        #expect(decodedResponse == pingResponse)

        let restartRequest = ControlRequest(
            id: "req-restart",
            op: .restartService(serviceID: "0123456789abcdef")
        )
        let restartJSON = ControlClient.encodeCompactJSON(restartRequest)
        let decodedRestart = try JSONDecoder().decode(ControlRequest.self, from: Data(restartJSON.utf8))
        #expect(decodedRestart == restartRequest)
        #expect(decodedRestart.protocolVersion == CONTROL_PROTOCOL_VERSION)
    }

    @Test("服务端原子创建 0600 套接字，支持并发往返并在 stop 后清理")
    func testSocketServerLifecycleAndPermissions() throws {
        let socketURL = makeTempSocketURL()
        defer { unlink(socketURL.path) }

        let server = ControlSocketServer(socketURL: socketURL) { request in
            .success(
                id: request.id,
                payload: .ping(ControlPingInfo(
                    appVersion: "vtest",
                    protocolVersion: CONTROL_PROTOCOL_VERSION,
                    pluginCount: 2,
                    openCommandCount: 3
                ))
            )
        }
        #expect(server.start() == nil)

        var fileStat = stat()
        #expect(stat(socketURL.path, &fileStat) == 0)
        #expect((fileStat.st_mode & 0o777) == CONTROL_SOCKET_FILE_MODE)

        let response = ControlClient.send(.ping, socketURL: socketURL, id: "ping-1")
        #expect(response.ok)
        #expect(response.id == "ping-1")
        #expect(response.payload == .ping(ControlPingInfo(
            appVersion: "vtest",
            protocolVersion: CONTROL_PROTOCOL_VERSION,
            pluginCount: 2,
            openCommandCount: 3
        )))

        server.stop()
        #expect(!FileManager.default.fileExists(atPath: socketURL.path))

        let stoppedResponse = ControlClient.send(.ping, socketURL: socketURL, id: "ping-2")
        #expect(!stoppedResponse.ok)
        #expect(stoppedResponse.error?.code == .notRunning)
    }

    @Test("协议版本号不匹配时服务端与客户端均优先返回 protocol_mismatch")
    @MainActor
    func testProtocolMismatchRejected() async {
        let kernel = Kernel()
        let request = ControlRequest(protocolVersion: CONTROL_PROTOCOL_VERSION + 1, id: "bad-ver", op: .ping)
        let response = await KernelControlServer.handle(request: request, kernel: kernel, appVersion: "vtest")
        #expect(!response.ok)
        #expect(response.error?.code == .protocolMismatch)

        let mismatchedPayload = Data("{\"protocolVersion\":4,\"id\":\"cli-1\",\"ok\":true,\"payload\":{\"type\":\"services\",\"services\":[{\"id\":\"old\"}]}}".utf8)
        let clientDecoded = ControlClient.decodeResponseCheckingProtocol(mismatchedPayload, requestID: "cli-1")
        #expect(!clientDecoded.ok)
        #expect(clientDecoded.error?.code == .protocolMismatch)

        let corruptSameVersion = Data("{\"protocolVersion\":\(CONTROL_PROTOCOL_VERSION),\"id\":\"cli-2\",\"ok\":true,\"payload\":{\"type\":\"unknown\"}}".utf8)
        let corruptDecoded = ControlClient.decodeResponseCheckingProtocol(corruptSameVersion, requestID: "cli-2")
        #expect(!corruptDecoded.ok)
        #expect(corruptDecoded.error?.code == .transportError)

        let missingVersion = Data("{\"id\":\"cli-3\",\"ok\":true}".utf8)
        let missingDecoded = ControlClient.decodeResponseCheckingProtocol(missingVersion, requestID: "cli-3")
        #expect(!missingDecoded.ok)
        #expect(missingDecoded.error?.code == .transportError)
    }

    @Test("命令访问控制区分不存在、未开放与已开放，日志 limit 与状态过滤生效")
    @MainActor
    func testKernelControlServerDispatch() async {
        let kernel = Kernel()
        kernel.settingsProvider = {
            UserSettings(assistantHiddenCommandIDs: ["com.test.tool.hidden"])
        }
        kernel.replaceCommands(owner: "com.test.tool", with: [
            CommandContribution(id: "com.test.tool.allowed", ownerID: "com.test.tool", title: "允许", systemImage: "terminal") { ctx in
                CommandRunResult(message: "paths=\(ctx.paths.count)", isFailure: false)
            },
            CommandContribution(id: "com.test.tool.hidden", ownerID: "com.test.tool", title: "隐藏", systemImage: "eye.slash") { _ in
                CommandRunResult(message: "hidden", isFailure: false)
            },
            CommandContribution(id: "com.test.tool.unlisted", ownerID: "com.test.tool", title: "行内", systemImage: "pin", listed: false) { _ in
                CommandRunResult(message: "unlisted", isFailure: false)
            }
        ])
        kernel.replaceStatuses(owner: "com.test.tool", with: [
            StatusContribution(
                id: "com.test.tool.metric",
                ownerID: "com.test.tool",
                text: "CPU",
                systemImage: "cpu",
                figures: [.rates(label: "网络", detail: "1 MB/s", history: [0.1, 0.5, 0.9])],
                alertOnly: false
            ),
            StatusContribution(
                id: "com.test.tool.alert",
                ownerID: "com.test.tool",
                text: "提醒",
                systemImage: "bell",
                level: .notice,
                alertOnly: true,
                detail: "新条目"
            )
        ])
        kernel.log("line-1")
        kernel.log("line-2")
        kernel.log("line-3")

        let listResp = await KernelControlServer.handle(
            request: ControlRequest(id: "list", op: .listCommands),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .commands(let commands) = listResp.payload {
            #expect(commands.map(\.id) == ["com.test.tool.allowed"])
        } else {
            Issue.record("expected commands payload")
        }

        let missingResp = await KernelControlServer.handle(
            request: ControlRequest(id: "miss", op: .callCommand(commandID: "com.test.none", paths: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(missingResp.error?.code == .commandNotFound)

        let hiddenResp = await KernelControlServer.handle(
            request: ControlRequest(id: "hid", op: .callCommand(commandID: "com.test.tool.hidden", paths: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(hiddenResp.error?.code == .commandNotAllowed)

        let unlistedResp = await KernelControlServer.handle(
            request: ControlRequest(id: "unl", op: .callCommand(commandID: "com.test.tool.unlisted", paths: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(unlistedResp.error?.code == .commandNotAllowed)

        let allowedResp = await KernelControlServer.handle(
            request: ControlRequest(id: "ok", op: .callCommand(commandID: "com.test.tool.allowed", paths: ["/tmp/x"])),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(allowedResp.ok)
        if case .commandResult(let result) = allowedResp.payload {
            #expect(result.message == "paths=1")
            #expect(!result.isFailure)
        } else {
            Issue.record("expected commandResult payload")
        }

        let statusNoAlerts = await KernelControlServer.handle(
            request: ControlRequest(id: "st", op: .readStatus(includeAlertsOnly: false)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .status(let statuses) = statusNoAlerts.payload {
            #expect(statuses.count == 1)
            #expect(statuses[0].id == "com.test.tool.metric")
            #expect(statuses[0].figures == [ControlFigureSummary(label: "网络", detail: "1 MB/s")])
        } else {
            Issue.record("expected status payload")
        }

        let logsResp = await KernelControlServer.handle(
            request: ControlRequest(id: "logs", op: .readLogs(limit: 2)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .logs(let logs) = logsResp.payload {
            #expect(logs.totalCount == 4) // 含 allowed 命令执行写入的日志
            #expect(logs.lines.count == 2)
        } else {
            Issue.record("expected logs payload")
        }

        let invalidLogsResp = await KernelControlServer.handle(
            request: ControlRequest(id: "bad-logs", op: .readLogs(limit: -1)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(invalidLogsResp.error?.code == .invalidRequest)
    }

    @Test("退出记录列表在 logs 关闭时剥离 errorTail，dismiss 受 stop 授权控制且协议 v7 往返一致")
    @MainActor
    func testServiceExitsAndLogOptionsControlPlane() async throws {
        let exitRecord = ExitedServiceRecord(
            serviceID: "0123456789abcdef",
            projectName: "demo",
            projectPath: "/tmp/demo",
            script: "dev",
            packageManager: .npm,
            startedBy: .user,
            startedAt: 100,
            exitedAt: 120,
            exitCode: 1,
            signal: nil,
            exitReason: .exitedNonZero,
            logPath: "/tmp/demo.log",
            errorTail: ["boom"]
        )
        let exitsResp = ControlResponse.success(id: "ex-1", payload: .serviceExits([exitRecord]))
        let exitsJSON = ControlClient.encodeCompactJSON(exitsResp)
        let exitsDecoded = try JSONDecoder().decode(ControlResponse.self, from: Data(exitsJSON.utf8))
        #expect(exitsDecoded == exitsResp)

        let logTail = ServiceLogTail(
            serviceID: "0123456789abcdef",
            logPath: "/tmp/demo.log",
            lines: ["ERROR boom"],
            nextOffset: 128,
            didReset: true
        )
        let logTailDecoded = try JSONDecoder().decode(ServiceLogTail.self, from: JSONEncoder().encode(logTail))
        #expect(logTailDecoded == logTail)

        let legacyLogTail = try JSONDecoder().decode(
            ServiceLogTail.self,
            from: Data("{\"serviceID\":\"0123456789abcdef\",\"logPath\":\"/tmp/a.log\",\"lines\":[\"hi\"]}".utf8)
        )
        #expect(legacyLogTail.nextOffset == 0)
        #expect(!legacyLogTail.didReset)

        let kernel = Kernel()
        kernel.settingsProvider = {
            UserSettings(assistantHiddenCommandIDs: [AssistantCommandPolicy.servicesLogs])
        }
        var capturedLogPaths: [String] = []
        kernel.replaceCommands(owner: BuiltInPluginIDs.services, with: [
            CommandContribution(id: AssistantCommandPolicy.servicesRefresh, ownerID: BuiltInPluginIDs.services, title: "刷新", systemImage: "arrow.clockwise") { _ in
                CommandRunResult(message: "ok", isFailure: false)
            },
            CommandContribution(id: AssistantCommandPolicy.servicesStop, ownerID: BuiltInPluginIDs.services, title: "停止", systemImage: "stop.circle") { _ in
                CommandRunResult(message: "stopped", isFailure: false)
            },
            CommandContribution(id: AssistantCommandPolicy.servicesExitDismiss, ownerID: BuiltInPluginIDs.services, title: "忽略", systemImage: "checkmark.circle", listed: false) { _ in
                CommandRunResult(message: "dismissed", isFailure: false)
            },
            CommandContribution(id: AssistantCommandPolicy.servicesLogs, ownerID: BuiltInPluginIDs.services, title: "日志", systemImage: "doc.text") { ctx in
                capturedLogPaths = ctx.paths
                return CommandRunResult(message: "ok", isFailure: false, serviceLogs: logTail)
            }
        ])
        kernel.replaceServicesSnapshot(owner: BuiltInPluginIDs.services, with: ServicesSnapshot(recentExits: [exitRecord]))

        let redacted = await KernelControlServer.handle(
            request: ControlRequest(id: "e1", op: .listServiceExits),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .serviceExits(let items) = redacted.payload {
            #expect(items.count == 1)
            #expect(items[0].errorTail.isEmpty)
        } else {
            Issue.record("expected serviceExits payload")
        }

        kernel.settingsProvider = {
            UserSettings(assistantHiddenCommandIDs: [])
        }
        let full = await KernelControlServer.handle(
            request: ControlRequest(id: "e2", op: .listServiceExits),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .serviceExits(let items) = full.payload {
            #expect(items[0].errorTail == ["boom"])
        } else {
            Issue.record("expected serviceExits payload")
        }

        let logResp = await KernelControlServer.handle(
            request: ControlRequest(id: "l1", op: .readServiceLogs(serviceID: exitRecord.serviceID, lines: 20, grep: "ERROR", sinceOffset: 64, sinceToken: "1:2:3")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(logResp.ok)
        #expect(capturedLogPaths == [exitRecord.serviceID, "20", "64", "ERROR", "1:2:3"])

        let tooLongGrep = await KernelControlServer.handle(
            request: ControlRequest(id: "l2", op: .readServiceLogs(serviceID: exitRecord.serviceID, lines: nil, grep: String(repeating: "x", count: 201), sinceOffset: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(tooLongGrep.error?.code == .invalidRequest)

        let multiByteGrep = "e" + String(repeating: "\u{0301}", count: 120)
        #expect(multiByteGrep.count == 1)
        #expect(multiByteGrep.utf8.count > 200)
        let tooLongUTF8Grep = await KernelControlServer.handle(
            request: ControlRequest(id: "l3", op: .readServiceLogs(serviceID: exitRecord.serviceID, lines: nil, grep: multiByteGrep, sinceOffset: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(tooLongUTF8Grep.error?.code == .invalidRequest)

        let dismissAllowed = await KernelControlServer.handle(
            request: ControlRequest(id: "d1", op: .dismissServiceExit(serviceID: exitRecord.serviceID)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(dismissAllowed.ok)

        kernel.settingsProvider = {
            UserSettings(assistantHiddenCommandIDs: [AssistantCommandPolicy.servicesStop])
        }
        let dismissDenied = await KernelControlServer.handle(
            request: ControlRequest(id: "d2", op: .dismissServiceExit(serviceID: exitRecord.serviceID)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(dismissDenied.error?.code == .commandNotAllowed)

        let callBlocked = await KernelControlServer.handle(
            request: ControlRequest(id: "c1", op: .callCommand(commandID: AssistantCommandPolicy.servicesExitDismiss, paths: [exitRecord.serviceID])),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(callBlocked.error?.code == .invalidRequest)
    }

    @Test("剪贴板与暂存架控制面：v8 往返、call_command 拦截、默认显式授权与限制校验")
    @MainActor
    func testClipboardAndShelfControlPlaneGuards() async throws {
        let clipReq = ControlRequest(id: "clip-1", op: .listClipboard(query: "hello", category: "text", limit: 10))
        let clipJSON = ControlClient.encodeCompactJSON(clipReq)
        let clipDecoded = try JSONDecoder().decode(ControlRequest.self, from: Data(clipJSON.utf8))
        #expect(clipDecoded == clipReq)
        #expect(clipDecoded.protocolVersion == CONTROL_PROTOCOL_VERSION)

        let shelfReq = ControlRequest(id: "shelf-1", op: .addShelfItems(files: ["/tmp/a"], texts: ["hi"], links: ["https://example.com"]))
        let shelfJSON = ControlClient.encodeCompactJSON(shelfReq)
        let shelfDecoded = try JSONDecoder().decode(ControlRequest.self, from: Data(shelfJSON.utf8))
        #expect(shelfDecoded == shelfReq)

        final class FlagBox: @unchecked Sendable {
            var allowed: Set<String> = []
            var listPaths: [String] = []
        }
        let box = FlagBox()
        let kernel = Kernel()
        kernel.settingsProvider = {
            UserSettings(assistantHiddenCommandIDs: [], assistantAllowedCommandIDs: box.allowed)
        }
        let sampleSummary = ClipboardItemSummary(
            id: "c-1",
            kind: "text",
            category: "text",
            preview: "hello",
            pinned: false,
            createdAt: 100,
            charCount: 5
        )
        let extraSummaries = (1...5).map { index in
            ClipboardItemSummary(
                id: "c-\(index)",
                kind: "text",
                category: "text",
                preview: "item-\(index)",
                pinned: index <= 3,
                createdAt: Double(100 + index),
                charCount: 6
            )
        }
        kernel.replaceStatuses(owner: BuiltInPluginIDs.clipboard, with: [
            StatusContribution(
                id: "\(BuiltInPluginIDs.clipboard).status",
                ownerID: BuiltInPluginIDs.clipboard,
                text: "剪贴板",
                systemImage: "doc.on.clipboard",
                level: .notice,
                indicator: "secret-head",
                alertOnly: true,
                detail: "top-secret-clipboard-body"
            )
        ])
        kernel.replaceCommands(owner: BuiltInPluginIDs.clipboard, with: [
            CommandContribution(
                id: AssistantCommandPolicy.clipboardList,
                ownerID: BuiltInPluginIDs.clipboard,
                title: "读取剪贴板摘要",
                systemImage: "doc.text.magnifyingglass",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { ctx in
                box.listPaths = ctx.paths
                let requested = ctx.paths.count >= 3 ? (Int(ctx.paths[2]) ?? 5) : 5
                return CommandRunResult(
                    message: "",
                    isFailure: false,
                    clipboardItems: requested == 2 ? extraSummaries : [sampleSummary]
                )
            },
            CommandContribution(
                id: AssistantCommandPolicy.clipboardGet,
                ownerID: BuiltInPluginIDs.clipboard,
                title: "读取剪贴板原文",
                systemImage: "doc.plaintext",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { _ in
                CommandRunResult(
                    message: "",
                    isFailure: false,
                    clipboardItem: ClipboardItemDetail(
                        id: "c-1",
                        kind: "text",
                        category: "text",
                        preview: "hello",
                        body: "hello world",
                        pinned: false,
                        createdAt: 100
                    )
                )
            }
        ])
        kernel.replaceCommands(owner: BuiltInPluginIDs.shelf, with: [
            CommandContribution(
                id: AssistantCommandPolicy.shelfList,
                ownerID: BuiltInPluginIDs.shelf,
                title: "读取暂存架列表",
                systemImage: "tray",
                requiresParameters: true
            ) { _ in CommandRunResult(message: "", isFailure: false) },
            CommandContribution(
                id: AssistantCommandPolicy.shelfClear,
                ownerID: BuiltInPluginIDs.shelf,
                title: "清空暂存架",
                systemImage: "trash.slash",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { _ in CommandRunResult(message: "", isFailure: false) }
        ])

        // 专用命令严禁绕过 call_command。
        let bypassClip = await KernelControlServer.handle(
            request: ControlRequest(id: "bp1", op: .callCommand(commandID: AssistantCommandPolicy.clipboardList, paths: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(bypassClip.error?.code == .invalidRequest)
        let bypassShelf = await KernelControlServer.handle(
            request: ControlRequest(id: "bp2", op: .callCommand(commandID: AssistantCommandPolicy.shelfClear, paths: nil)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(bypassShelf.error?.code == .invalidRequest)

        // 剪贴板默认关闭，必须显式授权后才放行；readStatus 同口径门控。
        let deniedStatus = await KernelControlServer.handle(
            request: ControlRequest(id: "st-deny", op: .readStatus(includeAlertsOnly: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .status(let summaries) = deniedStatus.payload {
            #expect(!summaries.contains { $0.ownerID == BuiltInPluginIDs.clipboard })
        } else {
            Issue.record("expected status payload")
        }

        let deniedClip = await KernelControlServer.handle(
            request: ControlRequest(id: "dc1", op: .listClipboard(query: "he", category: nil, limit: 5)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(deniedClip.error?.code == .commandNotAllowed)

        // 单独开启 list 不应顺带放行 get，且 readStatus 必须脱敏 detail；同时服务端防御性截断超出 limit 的条目。
        box.allowed = [AssistantCommandPolicy.clipboardList]
        let listOnlyStatus = await KernelControlServer.handle(
            request: ControlRequest(id: "st-list", op: .readStatus(includeAlertsOnly: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .status(let summaries) = listOnlyStatus.payload {
            let clipStatus = try #require(summaries.first { $0.ownerID == BuiltInPluginIDs.clipboard })
            #expect(clipStatus.indicator == "secret-head")
            #expect(clipStatus.detail.isEmpty)
        } else {
            Issue.record("expected status payload")
        }

        let cappedList = await KernelControlServer.handle(
            request: ControlRequest(id: "cap1", op: .listClipboard(query: nil, category: nil, limit: 2)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .clipboardItems(let items) = cappedList.payload {
            #expect(items.count <= 2)
        } else {
            Issue.record("expected clipboardItems payload")
        }

        box.allowed = [AssistantCommandPolicy.clipboardList, AssistantCommandPolicy.clipboardGet]
        let getAllowedStatus = await KernelControlServer.handle(
            request: ControlRequest(id: "st-get", op: .readStatus(includeAlertsOnly: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        if case .status(let summaries) = getAllowedStatus.payload {
            let clipStatus = try #require(summaries.first { $0.ownerID == BuiltInPluginIDs.clipboard })
            #expect(clipStatus.detail == "top-secret-clipboard-body")
        } else {
            Issue.record("expected status payload")
        }
        box.allowed = [AssistantCommandPolicy.clipboardList]
        let allowedList = await KernelControlServer.handle(
            request: ControlRequest(id: "ac1", op: .listClipboard(query: "he", category: "text", limit: 5)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(allowedList.ok)
        #expect(box.listPaths == ["he", "text", "5"])
        if case .clipboardItems(let items) = allowedList.payload {
            #expect(items == [sampleSummary])
        } else {
            Issue.record("expected clipboardItems payload")
        }
        let deniedGet = await KernelControlServer.handle(
            request: ControlRequest(id: "dg1", op: .getClipboardItem(id: "c-1")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(deniedGet.error?.code == .commandNotAllowed)

        let badLimit = await KernelControlServer.handle(
            request: ControlRequest(id: "bl1", op: .listClipboard(query: nil, category: nil, limit: 101)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(badLimit.error?.code == .invalidRequest)

        let zeroLimit = await KernelControlServer.handle(
            request: ControlRequest(id: "bl0", op: .listClipboard(query: nil, category: nil, limit: 0)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(zeroLimit.error?.code == .invalidRequest)

        let hugeQuery = await KernelControlServer.handle(
            request: ControlRequest(id: "bq1", op: .listClipboard(query: String(repeating: "a", count: AssistantPayloadLimits.MAX_CLIPBOARD_QUERY_BYTES + 1), category: nil, limit: 5)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(hugeQuery.error?.code == .invalidRequest)

        let blankGet = await KernelControlServer.handle(
            request: ControlRequest(id: "bg1", op: .getClipboardItem(id: "   ")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(blankGet.error?.code == .invalidRequest)

        let blankPin = await KernelControlServer.handle(
            request: ControlRequest(id: "bp3", op: .pinClipboardItem(id: "  ", pinned: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(blankPin.error?.code == .invalidRequest)

        // 注册并验证剩余 pin/delete/restore 放行并核对转发参数，以及空白暂存架 ID 校验。
        let pinnedBox = FlagBox()
        kernel.replaceCommands(owner: BuiltInPluginIDs.clipboard, with: [
            CommandContribution(
                id: AssistantCommandPolicy.clipboardPin,
                ownerID: BuiltInPluginIDs.clipboard,
                title: "固定",
                systemImage: "pin",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { ctx in
                pinnedBox.listPaths = ctx.paths
                return CommandRunResult(message: "ok", isFailure: false)
            },
            CommandContribution(
                id: AssistantCommandPolicy.clipboardDelete,
                ownerID: BuiltInPluginIDs.clipboard,
                title: "删除",
                systemImage: "trash",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { ctx in
                pinnedBox.listPaths = ctx.paths
                return CommandRunResult(message: "ok", isFailure: false)
            },
            CommandContribution(
                id: AssistantCommandPolicy.clipboardRestore,
                ownerID: BuiltInPluginIDs.clipboard,
                title: "写回",
                systemImage: "arrow.uturn.backward.square",
                requiresExplicitAssistantOptIn: true,
                requiresParameters: true
            ) { ctx in
                pinnedBox.listPaths = ctx.paths
                return CommandRunResult(message: "ok", isFailure: false)
            }
        ])
        box.allowed = []
        let deniedPin = await KernelControlServer.handle(
            request: ControlRequest(id: "dp1", op: .pinClipboardItem(id: "c-1", pinned: true)),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(deniedPin.error?.code == .commandNotAllowed)

        let deniedDelete = await KernelControlServer.handle(
            request: ControlRequest(id: "dd1", op: .deleteClipboardItem(id: "c-1")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(deniedDelete.error?.code == .commandNotAllowed)

        let deniedRestore = await KernelControlServer.handle(
            request: ControlRequest(id: "dr1", op: .restoreClipboardItem(id: "c-1")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(deniedRestore.error?.code == .commandNotAllowed)

        box.allowed = [
            AssistantCommandPolicy.clipboardPin,
            AssistantCommandPolicy.clipboardDelete,
            AssistantCommandPolicy.clipboardRestore
        ]
        #expect((await KernelControlServer.handle(request: ControlRequest(id: "op-p", op: .pinClipboardItem(id: "c-1", pinned: true)), kernel: kernel, appVersion: "vtest")).ok)
        #expect(pinnedBox.listPaths == ["c-1", "1"])
        #expect((await KernelControlServer.handle(request: ControlRequest(id: "op-d", op: .deleteClipboardItem(id: "c-1")), kernel: kernel, appVersion: "vtest")).ok)
        #expect(pinnedBox.listPaths == ["c-1"])
        #expect((await KernelControlServer.handle(request: ControlRequest(id: "op-r", op: .restoreClipboardItem(id: "c-1")), kernel: kernel, appVersion: "vtest")).ok)
        #expect(pinnedBox.listPaths == ["c-1"])

        let blankShelfRemove = await KernelControlServer.handle(
            request: ControlRequest(id: "sr-blank", op: .removeShelfItem(id: "   ")),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(blankShelfRemove.error?.code == .invalidRequest)

        // 暂存架 clear 默认关闭。
        let deniedClear = await KernelControlServer.handle(
            request: ControlRequest(id: "ds1", op: .clearShelf),
            kernel: kernel,
            appVersion: "vtest"
        )
        #expect(deniedClear.error?.code == .commandNotAllowed)
    }

    @Test("ShelfStore 控制面校验常规文件/链接/文本、拒绝软链且 loadFailed 时拒写")
    @MainActor
    func testShelfStoreAssistantValidationAndLoadFailedGuard() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShelfStoreTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try SafeFileStore.ensureDirectory(tempDir)

        let regularFile = tempDir.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: regularFile)
        let symlinkFile = tempDir.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: regularFile)

        let store = ShelfStore(directory: tempDir.appendingPathComponent("Shelf", isDirectory: true))
        let addResult = store.assistantAdd(
            files: [regularFile.path, symlinkFile.path],
            texts: ["demo text", "   "],
            links: ["https://example.com", "file:///etc/passwd"]
        )
        guard case .success(let mutation) = addResult else {
            Issue.record("expected partial success mutation, got \(addResult)")
            return
        }
        #expect(mutation.addedCount == 3)
        #expect(mutation.rejectedReasons.count == 3)
        #expect(store.assistantSummaries().count == 3)

        // 重复添加应记 skipped 而非重复写入。
        let dupResult = store.assistantAdd(files: [], texts: ["demo text"], links: [])
        guard case .success(let dupMutation) = dupResult else {
            Issue.record("expected success on duplicate skip")
            return
        }
        #expect(dupMutation.addedCount == 0)
        #expect(dupMutation.skippedCount == 1)

        let removedID = try #require(store.assistantSummaries().first?.id)
        let removeResult = store.assistantRemove(id: removedID)
        guard case .success(let removeMutation) = removeResult else {
            Issue.record("expected remove success")
            return
        }
        #expect(removeMutation.removedCount == 1)
        #expect(store.assistantSummaries().count == 2)

        let clearResult = store.assistantClear()
        guard case .success(let clearMutation) = clearResult else {
            Issue.record("expected clear success")
            return
        }
        #expect(clearMutation.removedCount == 2)
        #expect(store.assistantSummaries().isEmpty)

        // 拒绝超长链接、带换行/凭据链接与超长 UTF-8 字节文本，且错误消息不得回显原文/凭据/控制字符。
        let hugeLink = "https://example.com/" + String(repeating: "a", count: AssistantPayloadLimits.MAX_SHELF_LINK_BYTES)
        let badLinksResult = store.assistantAdd(
            files: [],
            texts: [String(repeating: "中", count: 12_000)],
            links: [hugeLink, "https://example.com/a\nb", "https://alice:SuperSecretPass@example.com/p", "https://example.com/\u{202E}evil"]
        )
        if case .failure(let error) = badLinksResult {
            #expect(error.message.utf8.count < 512)
            #expect(!error.message.contains("SuperSecretPass"))
            #expect(!error.message.contains("alice"))
            #expect(!error.message.contains("\u{202E}"))
            #expect(!error.message.contains(String(repeating: "a", count: 256)))
        } else {
            Issue.record("expected failure for oversized UTF-8 text and invalid links")
        }

        let singleHugeLinkResult = store.assistantAdd(files: [], texts: [], links: [hugeLink])
        if case .failure(let error) = singleHugeLinkResult {
            #expect(error.message.utf8.count < 256)
            #expect(!error.message.contains(String(repeating: "a", count: 64)))
        } else {
            Issue.record("expected failure for single oversized link")
        }

        let tmpFile = URL(fileURLWithPath: "/tmp/canopy-dedup-\(UUID().uuidString).txt")
        try Data("dedup".utf8).write(to: tmpFile)
        defer { try? FileManager.default.removeItem(at: tmpFile) }
        let privateTmpPath = "/private" + tmpFile.path
        let dedupResult = store.assistantAdd(files: [tmpFile.path, privateTmpPath], texts: [], links: [])
        guard case .success(let dedupMutation) = dedupResult else {
            Issue.record("expected dedup success, got \(dedupResult)")
            return
        }
        #expect(dedupMutation.addedCount == 1)
        #expect(dedupMutation.skippedCount == 1)

        // name 已截断至 512B 后每条约 64KB；分两批写入突破 MAX_ITEMS_FILE_BYTES 时必须拒绝写入且保持原内存不变。
        let batch1 = (0..<45).map { idx in
            let prefix = String(format: "b1-%02d-", idx)
            return prefix + String(repeating: "a", count: AssistantPayloadLimits.MAX_SHELF_TEXT_BYTES - prefix.utf8.count)
        }
        guard case .success = store.assistantAdd(files: [], texts: batch1, links: []) else {
            Issue.record("expected first batch under 4MB limit to succeed")
            return
        }
        #expect(store.assistantSummaries().count == 46)
        let batch2 = (0..<30).map { idx in
            let prefix = String(format: "b2-%02d-", idx)
            return prefix + String(repeating: "b", count: AssistantPayloadLimits.MAX_SHELF_TEXT_BYTES - prefix.utf8.count)
        }
        if case .success = store.assistantAdd(files: [], texts: batch2, links: []) {
            Issue.record("expected failure when items.json payload exceeds MAX_ITEMS_FILE_BYTES")
        }
        #expect(store.assistantSummaries().count == 46)

        // 运行期 items.json 被替换为软链导致 save 失败时，assistantAdd/Remove/Clear 不得假成功或篡改内存。
        let itemsURL = tempDir.appendingPathComponent("Shelf/items.json")
        let dummyTarget = tempDir.appendingPathComponent("dummy.json")
        try Data("[]".utf8).write(to: dummyTarget)
        try FileManager.default.removeItem(at: itemsURL)
        try FileManager.default.createSymbolicLink(at: itemsURL, withDestinationURL: dummyTarget)
        let savedID = try #require(store.assistantSummaries().first?.id)
        if case .success = store.assistantAdd(files: [], texts: ["must-fail"], links: []) {
            Issue.record("expected save failure on add when items.json is symlink")
        }
        if case .success = store.assistantRemove(id: savedID) {
            Issue.record("expected save failure on remove when items.json is symlink")
        }
        if case .success = store.assistantClear() {
            Issue.record("expected save failure on clear when items.json is symlink")
        }
        #expect(store.assistantSummaries().count == 46)
        #expect(try String(contentsOf: dummyTarget, encoding: .utf8) == "[]")

        // loadFailed 守卫下必须拒绝所有读写操作（含 list）。
        let brokenStore = ShelfStore(
            directory: tempDir.appendingPathComponent("BrokenShelf", isDirectory: true),
            forceLoadFailed: true
        )
        if case .success = brokenStore.assistantList() {
            Issue.record("expected list failure when loadFailed")
        }
        if case .success = brokenStore.assistantAdd(files: [], texts: ["x"], links: []) {
            Issue.record("expected add failure when loadFailed")
        }
        if case .success = brokenStore.assistantRemove(id: "any") {
            Issue.record("expected remove failure when loadFailed")
        }
        if case .success = brokenStore.assistantClear() {
            Issue.record("expected clear failure when loadFailed")
        }

        // UTF-8 截断按字形簇保护，不劈开多字节字符、零字节或 ZWJ emoji。
        let truncated = AssistantPayloadLimits.truncateUTF8("你好世界", maxBytes: 7)
        #expect(truncated.text == "你好")
        #expect(truncated.truncated)
        let zeroTrunc = AssistantPayloadLimits.truncateUTF8("abc", maxBytes: 0)
        #expect(zeroTrunc.text.isEmpty && zeroTrunc.truncated)
        let emojiTrunc = AssistantPayloadLimits.truncateUTF8("A👨‍👩‍👧‍👦B", maxBytes: 10)
        #expect(emojiTrunc.text == "A" && emojiTrunc.truncated)
        let encodedLinkOverflow = "https://example.com/" + String(repeating: "中", count: 1_500)
        if case .success = store.assistantAdd(files: [], texts: [], links: [encodedLinkOverflow]) {
            Issue.record("expected failure when percent-encoded link exceeds MAX_SHELF_LINK_BYTES")
        }
    }
}
