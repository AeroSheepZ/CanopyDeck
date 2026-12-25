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

    @Test("异常退出列表在 logs 关闭时剥离 errorTail，dismiss 受 stop 授权控制且协议 v6 往返一致")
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
}
