import CanopyToolWire
import Darwin
import Foundation

/// 标准 MCP stdio 转发器：换行分隔 UTF-8 JSON-RPC 2.0，底层复用 `ControlClient`。
enum CanopyMCPMain {
    static let SUPPORTED_PROTOCOL_VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let DEFAULT_PROTOCOL_VERSION = "2025-11-25"
    static let READ_CHUNK_SIZE = 16_384

    static func main() {
        ProcessLocalization.bootstrapFromEnvironment()
        var buffer = Data()
        while let lineResult = readNextLine(from: STDIN_FILENO, buffer: &buffer) {
            switch lineResult {
            case .line(let line):
                if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }
                if let reply = handleMessage(line, send: { ControlClient.send($0) }) {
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
    static func handleMessage(_ line: String, send: (ControlOperation) -> ControlResponse) -> [String: Any]? {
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
            return resultObject(id: id, result: ["tools": toolList()])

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
                guard CFGetTypeID(raw as CFTypeRef) == CFNumberGetTypeID(),
                      let number = raw as? NSNumber,
                      !CFNumberIsFloatType(number),
                      number.intValue >= 0,
                      Double(number.intValue) == number.doubleValue else {
                    return errorObject(
                        id: id,
                        code: -32602,
                        message: ProcessLocalization.string("limit 必须是非负整数", bundle: .module)
                    )
                }
                limit = number.intValue
            } else {
                limit = nil
            }
            operation = .readLogs(limit: limit)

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

    static func toolList() -> [[String: Any]] {
        [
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
