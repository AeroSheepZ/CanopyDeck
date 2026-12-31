import CanopyToolWire
import Darwin
import Foundation

/// 标准 MCP stdio 转发器：换行分隔 UTF-8 JSON-RPC 2.0，底层复用 `ControlClient`。
enum CanopyMCPMain {
    static let SUPPORTED_PROTOCOL_VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let DEFAULT_PROTOCOL_VERSION = "2025-11-25"
    static let READ_CHUNK_SIZE = 16_384
    /// `tools/list` 探测宿主开放命令的短超时（秒），防止宿主繁忙时卡死 MCP 循环。
    static let TOOL_LIST_TIMEOUT_SECONDS = 2

    static func main() {
        var buffer = Data()
        while let lineResult = readNextLine(from: STDIN_FILENO, buffer: &buffer) {
            switch lineResult {
            case .line(let line):
                if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }
                if let reply = handleMessage(
                    line,
                    send: { ControlClient.send($0) },
                    probeCommands: { ControlClient.send($0, readTimeoutSeconds: TOOL_LIST_TIMEOUT_SECONDS) }
                ) {
                    writeLine(reply)
                }
            case .tooLarge:
                writeObject(errorObject(
                    id: NSNull(),
                    code: -32700,
                    message: ProcessLocalization.string("单条消息超过大小上限", bundle: .module)
                ))
            }
        }
    }

    enum LineReadResult {
        case line(String)
        case tooLarge
    }

    /// 基于分块缓冲读取 `\n` 分隔的单行 UTF-8 文本，避免逐字节系统调用。
    static func readNextLine(from fd: Int32, buffer: inout Data) -> LineReadResult? {
        while true {
            if let newlineIndex = buffer.firstIndex(of: 0x0A) {
                var lineData = buffer[..<newlineIndex]
                buffer.removeSubrange(...newlineIndex)
                if lineData.last == 0x0D {
                    lineData = lineData.dropLast()
                }
                let text = String(data: lineData, encoding: .utf8) ?? ""
                return .line(text)
            }
            if buffer.count > CONTROL_MAX_FRAME_BYTES {
                buffer.removeAll(keepingCapacity: false)
                discardUntilNewline(from: fd)
                return .tooLarge
            }

            var chunk = [UInt8](repeating: 0, count: READ_CHUNK_SIZE)
            let count = Darwin.read(fd, &chunk, READ_CHUNK_SIZE)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 {
                guard !buffer.isEmpty else { return nil }
                var lineData = buffer
                buffer.removeAll(keepingCapacity: false)
                if lineData.last == 0x0D {
                    lineData = lineData.dropLast()
                }
                let text = String(data: lineData, encoding: .utf8) ?? ""
                return .line(text)
            }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }

    private static func discardUntilNewline(from fd: Int32) {
        var chunk = [UInt8](repeating: 0, count: READ_CHUNK_SIZE)
        while true {
            let count = Darwin.read(fd, &chunk, READ_CHUNK_SIZE)
            if count < 0 {
                if errno == EINTR { continue }
                return
            }
            if count == 0 { return }
            if chunk[0..<count].contains(0x0A) { return }
        }
    }

    /// 处理一条 JSON-RPC 2.0 文本消息；通知消息返回 nil。
    static func handleMessage(
        _ line: String,
        send: (ControlOperation) -> ControlResponse,
        probeCommands: ((ControlOperation) -> ControlResponse)? = nil
    ) -> [String: Any]? {
        guard let data = line.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return errorObject(
                id: NSNull(),
                code: -32700,
                message: ProcessLocalization.string("无法解析 JSON", bundle: .module)
            )
        }
        guard let object = parsed as? [String: Any] else {
            return errorObject(
                id: NSNull(),
                code: -32600,
                message: ProcessLocalization.string("无效的 JSON-RPC 请求", bundle: .module)
            )
        }
        guard (object["jsonrpc"] as? String) == "2.0",
              let method = object["method"] as? String,
              !method.isEmpty else {
            let id = object["id"] ?? NSNull()
            return errorObject(
                id: id,
                code: -32600,
                message: ProcessLocalization.string("无效的 JSON-RPC 请求", bundle: .module)
            )
        }
        // 没有 id 字段的是通知，按 JSON-RPC 2.0 规范不回包。
        guard let id = object["id"] else {
            return nil
        }

        let params = object["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String
            let negotiated = (requested.flatMap { SUPPORTED_PROTOCOL_VERSIONS.contains($0) ? $0 : nil })
                ?? DEFAULT_PROTOCOL_VERSION
            return resultObject(id: id, result: [
                "protocolVersion": negotiated,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "canopydeck", "version": "\(CONTROL_PROTOCOL_VERSION)"]
            ])

        case "ping":
            return resultObject(id: id, result: [:])

        case "tools/list":
            let tools: [[String: Any]]
            if let probeCommands {
                tools = toolList(send: probeCommands)
            } else {
                tools = toolList(send: send)
            }
            return resultObject(id: id, result: ["tools": tools])

        case "tools/call":
            guard let name = params["name"] as? String, !name.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("缺少工具名称", bundle: .module)
                )
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            return handleToolCall(id: id, name: name, arguments: arguments, send: send)

        default:
            return errorObject(
                id: id,
                code: -32601,
                message: ProcessLocalization.string("不认识的方法", bundle: .module)
            )
        }
    }

    private static func handleToolCall(
        id: Any,
        name: String,
        arguments: [String: Any],
        send: (ControlOperation) -> ControlResponse
    ) -> [String: Any] {
        let operation: ControlOperation
        switch name {
        case "ping":
            operation = .ping

        case "list_plugins":
            operation = .listPlugins

        case "list_commands":
            operation = .listCommands

        case "call_command":
            guard let commandID = arguments["commandID"] as? String, !commandID.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("commandID 必须是非空字符串", bundle: .module)
                )
            }
            let paths: [String]?
            if let rawPaths = arguments["paths"] {
                guard let array = rawPaths as? [String] else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("paths 必须是字符串数组", bundle: .module)
                    )
                }
                paths = array
            } else {
                paths = nil
            }
            operation = .callCommand(commandID: commandID, paths: paths)

        case "read_status":
            let includeAlertsOnly: Bool
            if let raw = arguments["includeAlertsOnly"] {
                guard CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID(),
                      let flag = raw as? Bool else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("includeAlertsOnly 必须是布尔值", bundle: .module)
                    )
                }
                includeAlertsOnly = flag
            } else {
                includeAlertsOnly = true
            }
            operation = .readStatus(includeAlertsOnly: includeAlertsOnly)

        case "read_logs":
            let limit: Int?
            if let raw = arguments["limit"] {
                guard let number = parseNonNegativeInt(raw) else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("limit 必须是非负整数", bundle: .module)
                    )
                }
                limit = number
            } else {
                limit = nil
            }
            operation = .readLogs(limit: limit)

        case "list_ports":
            let loopbackOnly: Bool
            if let raw = arguments["loopbackOnly"] {
                guard CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID(),
                      let flag = raw as? Bool else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("loopbackOnly 必须是布尔值", bundle: .module)
                    )
                }
                loopbackOnly = flag
            } else {
                loopbackOnly = false
            }
            operation = .listPorts(loopbackOnly: loopbackOnly)

        case "stop_port":
            guard let pidValue = arguments["pid"].flatMap(parseNonNegativeInt),
                  pidValue > 0,
                  let pid = Int32(exactly: pidValue) else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("pid 必须是正整数", bundle: .module)
                )
            }
            guard let port = arguments["port"].flatMap(parseNonNegativeInt),
                  (1...65535).contains(port) else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("port 必须是 1 到 65535 的整数", bundle: .module)
                )
            }
            let force: Bool
            if let raw = arguments["force"] {
                guard CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID(),
                      let flag = raw as? Bool else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("force 必须是布尔值", bundle: .module)
                    )
                }
                force = flag
            } else {
                force = false
            }
            let expectedStartTimeSec: UInt64?
            if let raw = arguments["expectedStartTimeSec"] {
                guard let value = parseUInt64(raw) else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("expectedStartTimeSec 必须是非负整数", bundle: .module)
                    )
                }
                expectedStartTimeSec = value
            } else {
                expectedStartTimeSec = nil
            }
            let expectedStartTimeUsec: UInt64?
            if let raw = arguments["expectedStartTimeUsec"] {
                guard let value = parseUInt64(raw) else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("expectedStartTimeUsec 必须是非负整数", bundle: .module)
                    )
                }
                expectedStartTimeUsec = value
            } else {
                expectedStartTimeUsec = nil
            }
            guard (expectedStartTimeSec == nil) == (expectedStartTimeUsec == nil) else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("expectedStartTimeSec 与 expectedStartTimeUsec 必须同时提供", bundle: .module)
                )
            }
            operation = .stopPort(
                pid: pid,
                port: port,
                force: force,
                expectedStartTimeSec: expectedStartTimeSec,
                expectedStartTimeUsec: expectedStartTimeUsec
            )

        case "list_services":
            operation = .listServices

        case "list_service_exits":
            operation = .listServiceExits

        case "dismiss_service_exit":
            guard let rawServiceID = arguments["serviceID"] as? String else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            let serviceID = rawServiceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !serviceID.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            operation = .dismissServiceExit(serviceID: serviceID)

        case "list_projects":
            let query: String?
            if let raw = arguments["query"] {
                guard let text = raw as? String else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("query 必须是字符串", bundle: .module)
                    )
                }
                query = text
            } else {
                query = nil
            }
            operation = .listProjects(query: query)

        case "ensure_service":
            guard let rawProject = arguments["project"] as? String else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("project 必须是非空字符串", bundle: .module)
                )
            }
            let project = rawProject.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !project.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("project 必须是非空字符串", bundle: .module)
                )
            }
            guard let rawScript = arguments["script"] as? String else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("script 必须是非空字符串", bundle: .module)
                )
            }
            let script = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !script.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("script 必须是非空字符串", bundle: .module)
                )
            }
            operation = .ensureService(project: project, script: script, source: .ai)

        case "restart_service":
            guard let rawServiceID = arguments["serviceID"] as? String else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            let serviceID = rawServiceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !serviceID.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            operation = .restartService(serviceID: serviceID)

        case "stop_service":
            guard let rawServiceID = arguments["serviceID"] as? String else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            let serviceID = rawServiceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !serviceID.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            let force: Bool
            if let raw = arguments["force"] {
                guard CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID(),
                      let flag = raw as? Bool else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("force 必须是布尔值", bundle: .module)
                    )
                }
                force = flag
            } else {
                force = false
            }
            operation = .stopService(serviceID: serviceID, force: force)

        case "read_service_logs":
            guard let rawServiceID = arguments["serviceID"] as? String else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            let serviceID = rawServiceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !serviceID.isEmpty else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("serviceID 必须是非空字符串", bundle: .module)
                )
            }
            let lines: Int?
            if let raw = arguments["lines"] {
                guard let value = parseNonNegativeInt(raw), value > 0, value <= 500 else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("lines 必须是 1 到 500 的整数", bundle: .module)
                    )
                }
                lines = value
            } else {
                lines = nil
            }
            let grep: String?
            if let raw = arguments["grep"] {
                guard let text = raw as? String else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("grep 必须是字符串", bundle: .module)
                    )
                }
                grep = text
            } else {
                grep = nil
            }
            let sinceOffset: UInt64?
            if let raw = arguments["sinceOffset"] {
                guard let offset = parseUInt64(raw) else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("sinceOffset 必须是非负整数", bundle: .module)
                    )
                }
                sinceOffset = offset
            } else {
                sinceOffset = nil
            }
            let sinceToken: String?
            if let raw = arguments["sinceToken"] {
                guard let text = raw as? String else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("sinceToken 必须是字符串", bundle: .module)
                    )
                }
                sinceToken = text
            } else {
                sinceToken = nil
            }
            operation = .readServiceLogs(serviceID: serviceID, lines: lines, grep: grep, sinceOffset: sinceOffset, sinceToken: sinceToken)

        case "list_clipboard":
            let query = arguments["query"] as? String
            if arguments["query"] != nil && query == nil {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("query 必须是字符串", bundle: .module))
            }
            if let query, query.utf8.count > AssistantPayloadLimits.MAX_CLIPBOARD_QUERY_BYTES {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("query 长度超出上限（%lld 字节）", bundle: .module, AssistantPayloadLimits.MAX_CLIPBOARD_QUERY_BYTES)
                )
            }
            let category = arguments["category"] as? String
            if arguments["category"] != nil && category == nil {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("category 必须是字符串", bundle: .module))
            }
            let limit: Int?
            if let raw = arguments["limit"] {
                guard let value = parseNonNegativeInt(raw), (1...AssistantPayloadLimits.MAX_CLIPBOARD_LIST_LIMIT).contains(value) else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("limit 必须是 1 到 %lld 的整数", bundle: .module, AssistantPayloadLimits.MAX_CLIPBOARD_LIST_LIMIT)
                    )
                }
                limit = value
            } else {
                limit = nil
            }
            operation = .listClipboard(query: query, category: category, limit: limit)

        case "get_clipboard_item":
            guard let rawID = arguments["id"] as? String else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            let itemID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            operation = .getClipboardItem(id: itemID)

        case "pin_clipboard_item":
            guard let rawID = arguments["id"] as? String else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            let itemID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            guard let rawPinned = arguments["pinned"],
                  CFGetTypeID(rawPinned as CFTypeRef) == CFBooleanGetTypeID(),
                  let pinned = rawPinned as? Bool else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("pinned 必须是布尔值", bundle: .module))
            }
            operation = .pinClipboardItem(id: itemID, pinned: pinned)

        case "delete_clipboard_item":
            guard let rawID = arguments["id"] as? String else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            let itemID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            operation = .deleteClipboardItem(id: itemID)

        case "restore_clipboard_item":
            guard let rawID = arguments["id"] as? String else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            let itemID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            operation = .restoreClipboardItem(id: itemID)

        case "list_shelf":
            operation = .listShelf

        case "add_shelf_items":
            let files: [String]?
            if let raw = arguments["files"] {
                guard let parsed = parseStringArray(raw, maxCount: AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS) else {
                    return errorObject(id: id, code: -32602, message: ProcessLocalization.string("files 必须是字符串数组且单次最多 %lld 项", bundle: .module, AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS))
                }
                files = parsed
            } else {
                files = nil
            }
            let texts: [String]?
            if let raw = arguments["texts"] {
                guard let parsed = parseStringArray(raw, maxCount: AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS) else {
                    return errorObject(id: id, code: -32602, message: ProcessLocalization.string("texts 必须是字符串数组且单次最多 %lld 项", bundle: .module, AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS))
                }
                texts = parsed
            } else {
                texts = nil
            }
            let links: [String]?
            if let raw = arguments["links"] {
                guard let parsed = parseStringArray(raw, maxCount: AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS) else {
                    return errorObject(id: id, code: -32602, message: ProcessLocalization.string("links 必须是字符串数组且单次最多 %lld 项", bundle: .module, AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS))
                }
                links = parsed
            } else {
                links = nil
            }
            let totalCount = (files?.count ?? 0) + (texts?.count ?? 0) + (links?.count ?? 0)
            guard totalCount > 0, totalCount <= AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS else {
                return errorObject(
                    id: id,
                    code: -32602,
                    message: ProcessLocalization.string("至少提供 1 项且单次最多 %lld 项", bundle: .module, AssistantPayloadLimits.MAX_SHELF_BATCH_ITEMS)
                )
            }
            operation = .addShelfItems(files: files, texts: texts, links: links)

        case "remove_shelf_item":
            guard let rawID = arguments["id"] as? String else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            let itemID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return errorObject(id: id, code: -32602, message: ProcessLocalization.string("id 必须是非空字符串", bundle: .module))
            }
            operation = .removeShelfItem(id: itemID)

        case "clear_shelf":
            operation = .clearShelf

        default:
            return errorObject(
                id: id,
                code: -32602,
                message: ProcessLocalization.string("未知工具", bundle: .module)
            )
        }

        let response = send(operation)
        let text = ControlClient.encodeCompactJSON(response)
        var result: [String: Any] = [
            "content": [["type": "text", "text": text]]
        ]
        if !response.ok {
            result["isError"] = true
        }
        return resultObject(id: id, result: result)
    }

    /// 动态查询宿主当前已开放命令，仅暴露实际可用的端口工具（未开启或已停用时不暴露）。
    static func toolList(send: (ControlOperation) -> ControlResponse) -> [[String: Any]] {
        var tools: [[String: Any]] = [
            tool("ping", ProcessLocalization.string("检查 CanopyDeck 运行状态与协议版本", bundle: .module), [:]),
            tool("list_plugins", ProcessLocalization.string("列出已安装插件、启用状态与依赖状态", bundle: .module), [:]),
            tool("list_commands", ProcessLocalization.string("列出设置里对本机助手开放的命令", bundle: .module), [:]),
            tool("call_command", ProcessLocalization.string("执行一条对本机助手开放的命令", bundle: .module), [
                "commandID": ["type": "string"],
                "paths": ["type": "array", "items": ["type": "string"]]
            ], required: ["commandID"]),
            tool("read_status", ProcessLocalization.string("读取已登记状态摘要", bundle: .module), [
                "includeAlertsOnly": ["type": "boolean"]
            ]),
            tool("read_logs", ProcessLocalization.string("读取最近日志", bundle: .module), [
                "limit": ["type": "integer", "minimum": 0]
            ])
        ]

        let response = send(.listCommands)
        guard response.ok, case .commands(let commands) = response.payload else {
            return tools
        }
        let openIDs = Set(commands.map(\.id))
        if openIDs.contains("com.canopydeck.plugin.ports.refresh") {
            tools.append(tool("list_ports", ProcessLocalization.string("列出当前用户正在监听的 TCP 端口", bundle: .module), [
                "loopbackOnly": ["type": "boolean"]
            ]))
        }
        let allowsStop = openIDs.contains("com.canopydeck.plugin.ports.stop")
        let allowsKill = openIDs.contains("com.canopydeck.plugin.ports.kill")
        if allowsStop || allowsKill {
            var properties: [String: Any] = [
                "pid": ["type": "integer", "minimum": 1],
                "port": ["type": "integer", "minimum": 1, "maximum": 65535],
                "expectedStartTimeSec": ["type": "integer", "minimum": 0],
                "expectedStartTimeUsec": ["type": "integer", "minimum": 0]
            ]
            var required = ["pid", "port"]
            let description: String
            if allowsStop && allowsKill {
                properties["force"] = ["type": "boolean"]
                description = ProcessLocalization.string("停止监听指定端口的进程（force=true 为 SIGKILL）", bundle: .module)
            } else if allowsKill {
                properties["force"] = ["type": "boolean", "enum": [true]]
                required.append("force")
                description = ProcessLocalization.string("当前仅授权强制终止（SIGKILL），须传 force=true", bundle: .module)
            } else {
                description = ProcessLocalization.string("优雅停止监听指定端口的进程（SIGTERM）", bundle: .module)
            }
            tools.append(tool("stop_port", description, properties, required: required))
        }
        if openIDs.contains("com.canopydeck.plugin.services.refresh") {
            tools.append(tool("list_services", ProcessLocalization.string("列出运行中的受管开发服务及端口", bundle: .module), [:]))
            tools.append(tool("list_service_exits", ProcessLocalization.string("列出最近异常退出或已完成的一次性开发任务", bundle: .module), [:]))
            tools.append(tool("list_projects", ProcessLocalization.string("列出已扫描项目与已登记自定义服务", bundle: .module), [
                "query": ["type": "string"]
            ]))
        }
        if openIDs.contains("com.canopydeck.plugin.services.ensure") {
            tools.append(tool("ensure_service", ProcessLocalization.string("幂等启动或复用开发服务（快速完成的一次性任务返回 completedExit 且 service.isRunning=false）", bundle: .module), [
                "project": ["type": "string"],
                "script": ["type": "string"]
            ], required: ["project", "script"]))
        }
        let requiredForRestart = AssistantCommandPolicy.requiredCommandIDs(for: AssistantCommandPolicy.servicesRestart)
        if requiredForRestart.allSatisfy({ openIDs.contains($0) }) {
            tools.append(tool("restart_service", ProcessLocalization.string("原子重启运行中的受管开发服务（沿用原启动来源）", bundle: .module), [
                "serviceID": ["type": "string"]
            ], required: ["serviceID"]))
        }
        let allowsServiceStop = openIDs.contains("com.canopydeck.plugin.services.stop")
        let allowsServiceKill = openIDs.contains("com.canopydeck.plugin.services.kill")
        if allowsServiceStop || allowsServiceKill {
            var properties: [String: Any] = [
                "serviceID": ["type": "string"]
            ]
            var required = ["serviceID"]
            let description: String
            if allowsServiceStop && allowsServiceKill {
                properties["force"] = ["type": "boolean"]
                description = ProcessLocalization.string("停止受管开发服务进程组（force=true 立即发送 SIGKILL）", bundle: .module)
            } else if allowsServiceKill {
                properties["force"] = ["type": "boolean", "enum": [true]]
                required.append("force")
                description = ProcessLocalization.string("当前仅授权强制终止服务（SIGKILL），须传 force=true", bundle: .module)
            } else {
                description = ProcessLocalization.string("优雅停止受管开发服务进程组（SIGTERM，超时升级 SIGKILL）", bundle: .module)
            }
            tools.append(tool("stop_service", description, properties, required: required))
        }
        if allowsServiceStop {
            tools.append(tool("dismiss_service_exit", ProcessLocalization.string("忽略指定服务的退出记录（异常或已完成）", bundle: .module), [
                "serviceID": ["type": "string"]
            ], required: ["serviceID"]))
        }
        if openIDs.contains("com.canopydeck.plugin.services.logs") {
            tools.append(tool("read_service_logs", ProcessLocalization.string("读取受管开发服务的最近日志或增量输出", bundle: .module), [
                "serviceID": ["type": "string"],
                "lines": ["type": "integer", "minimum": 1, "maximum": 500],
                "grep": ["type": "string"],
                "sinceOffset": ["type": "integer", "minimum": 0],
                "sinceToken": ["type": "string"]
            ], required: ["serviceID"]))
        }
        if openIDs.contains(AssistantCommandPolicy.clipboardList) {
            tools.append(tool("list_clipboard", ProcessLocalization.string("检索剪贴板历史摘要（不含正文；需在助手页显式开启）", bundle: .module), [
                "query": ["type": "string"],
                "category": ["type": "string"],
                "limit": ["type": "integer", "minimum": 1, "maximum": AssistantPayloadLimits.MAX_CLIPBOARD_LIST_LIMIT]
            ]))
        }
        if openIDs.contains(AssistantCommandPolicy.clipboardGet) {
            tools.append(tool("get_clipboard_item", ProcessLocalization.string("按 ID 读取单条剪贴板原文（需在助手页显式开启）", bundle: .module), [
                "id": ["type": "string"]
            ], required: ["id"]))
        }
        if openIDs.contains(AssistantCommandPolicy.clipboardPin) {
            tools.append(tool("pin_clipboard_item", ProcessLocalization.string("幂等固定或取消固定剪贴板项（需在助手页显式开启）", bundle: .module), [
                "id": ["type": "string"],
                "pinned": ["type": "boolean"]
            ], required: ["id", "pinned"]))
        }
        if openIDs.contains(AssistantCommandPolicy.clipboardDelete) {
            tools.append(tool("delete_clipboard_item", ProcessLocalization.string("删除指定剪贴板记录（需在助手页显式开启）", bundle: .module), [
                "id": ["type": "string"]
            ], required: ["id"]))
        }
        if openIDs.contains(AssistantCommandPolicy.clipboardRestore) {
            tools.append(tool("restore_clipboard_item", ProcessLocalization.string("将记录写回剪贴板但不自动粘贴（需在助手页显式开启）", bundle: .module), [
                "id": ["type": "string"]
            ], required: ["id"]))
        }
        if openIDs.contains(AssistantCommandPolicy.shelfList) {
            tools.append(tool("list_shelf", ProcessLocalization.string("列出暂存架中的文件、文本与链接摘要", bundle: .module), [:]))
        }
        if openIDs.contains(AssistantCommandPolicy.shelfAdd) {
            tools.append(tool("add_shelf_items", ProcessLocalization.string("向暂存架加入常规文件、文本或 http(s) 链接（拒绝符号链接）", bundle: .module), [
                "files": ["type": "array", "items": ["type": "string"]],
                "texts": ["type": "array", "items": ["type": "string"]],
                "links": ["type": "array", "items": ["type": "string"]]
            ]))
        }
        if openIDs.contains(AssistantCommandPolicy.shelfRemove) {
            tools.append(tool("remove_shelf_item", ProcessLocalization.string("移除指定暂存架条目", bundle: .module), [
                "id": ["type": "string"]
            ], required: ["id"]))
        }
        if openIDs.contains(AssistantCommandPolicy.shelfClear) {
            tools.append(tool("clear_shelf", ProcessLocalization.string("清空暂存架全部条目（需在助手页显式开启）", bundle: .module), [:]))
        }
        return tools
    }

    private static func parseStringArray(_ raw: Any, maxCount: Int) -> [String]? {
        guard let values = raw as? [Any], values.count <= maxCount else { return nil }
        var output: [String] = []
        output.reserveCapacity(values.count)
        for item in values {
            guard let text = item as? String else { return nil }
            output.append(text)
        }
        return output
    }

    private static func parseUInt64(_ raw: Any) -> UInt64? {
        guard CFGetTypeID(raw as CFTypeRef) == CFNumberGetTypeID(),
              let number = raw as? NSNumber,
              !CFNumberIsFloatType(number) else {
            return nil
        }
        let text = number.stringValue
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return UInt64(text)
    }

    private static func parseNonNegativeInt(_ raw: Any) -> Int? {
        guard let value = parseUInt64(raw) else { return nil }
        return Int(exactly: value)
    }

    static func tool(
        _ name: String,
        _ description: String,
        _ properties: [String: Any],
        required: [String] = []
    ) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": [
                "type": "object",
                "properties": properties,
                "required": required
            ]
        ]
    }

    private static func resultObject(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func errorObject(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private static func writeLine(_ object: [String: Any]) {
        writeObject(object)
    }

    private static func writeObject(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return
        }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }
}

CanopyMCPMain.main()
