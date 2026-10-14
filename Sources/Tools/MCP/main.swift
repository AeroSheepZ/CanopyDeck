import CanopyToolWire
import Darwin
import Foundation

/// 标准输入上的 MCP。真正的登记表在正在运行的 CanopyDeck 里，这里只转发。
enum CanopyMCPMain {
    static func main() {
        let input = FileHandle.standardInput
        while let body = readMessage(from: input) {
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { continue }
            let method = object["method"] as? String ?? ""
            if object["id"] == nil {
                continue
            }
            switch method {
            case "initialize":
                write(result: [
                    "protocolVersion": "2024-11-05",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "canopydeck", "version": "1"]
                ], id: object["id"] as Any)
            case "tools/list":
                write(result: ["tools": toolList()], id: object["id"] as Any)
            case "tools/call":
                let params = object["params"] as? [String: Any] ?? [:]
                let name = params["name"] as? String ?? ""
                let arguments = params["arguments"] as? [String: Any] ?? [:]
                let text = call(name, arguments: arguments)
                write(result: [
                    "content": [["type": "text", "text": text]]
                ], id: object["id"] as Any)
            default:
                write(error: "不认识的方法", id: object["id"] as Any)
            }
        }
    }

    static func toolList() -> [[String: Any]] {
        [
            tool("list_commands", "列出设置里对 MCP 开放的命令", [:]),
            tool("call_command", "执行一条命令", [
                "commandID": ["type": "string"],
                "paths": ["type": "array", "items": ["type": "string"]]
            ], required: ["commandID"]),
            tool("read_logs", "读取插件日志", [:]),
            tool("read_status", "读取已登记的指标", [:]),
            tool("reload_plugins", "重载插件文件夹", [:]),
            tool("plugin_template", "返回一份脚本插件模板", [:]),
            tool("write_plugin", "把脚本写进插件文件夹并重载", [
                "name": ["type": "string"],
                "contents": ["type": "string"]
            ], required: ["name", "contents"])
        ]
    }

    static func tool(_ name: String, _ description: String, _ properties: [String: Any], required: [String] = []) -> [String: Any] {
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

    static func call(_ name: String, arguments: [String: Any]) -> String {
        switch name {
        case "list_commands":
            return ask(["op": "list"])
        case "call_command":
            var payload: [String: Any] = ["op": "call", "commandID": arguments["commandID"] as? String ?? ""]
            if let paths = arguments["paths"] as? [String] {
                payload["paths"] = paths
            }
            return ask(payload)
        case "read_logs":
            return ask(["op": "logs"])
        case "read_status":
            return ask(["op": "status"])
        case "reload_plugins":
            return ask(["op": "reload"])
        case "plugin_template":
            return ask(["op": "template"])
        case "write_plugin":
            return ask([
                "op": "write",
                "name": arguments["name"] as? String ?? "",
                "contents": arguments["contents"] as? String ?? ""
            ])
        default:
            return "未知工具"
        }
    }

    static func ask(_ fields: [String: Any]) -> String {
        var payload = fields
        payload["id"] = UUID().uuidString
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return "无法编码" }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return "无法连接" }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = CanopySupportPaths.socketFile().path
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { return "套接字路径过长" }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            path.withCString { source in
                _ = strncpy(UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: CChar.self), source, capacity - 1)
            }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return "CanopyDeck 没有在运行" }
        var packet = data
        packet.append(10)
        let written = packet.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return Darwin.write(fd, base, raw.count)
        }
        guard written == packet.count else { return "无法写入" }
        var buffer = Data()
        var byte: UInt8 = 0
        while buffer.count < 1_000_000 {
            let count = read(fd, &byte, 1)
            if count <= 0 { break }
            if byte == 10 { break }
            buffer.append(byte)
        }
        guard let object = try? JSONSerialization.jsonObject(with: buffer) as? [String: Any],
              let text = object["text"] as? String else {
            return "没有回应"
        }
        return text
    }

    static func readMessage(from handle: FileHandle) -> Data? {
        var header = Data()
        while header.count < 8_192 {
            guard let chunk = try? handle.read(upToCount: 1), let byte = chunk.first else { return nil }
            header.append(byte)
            if header.suffix(4) == Data("\r\n\r\n".utf8) { break }
        }
        let text = String(data: header, encoding: .utf8) ?? ""
        var length = 0
        for line in text.split(separator: "\r\n") where line.lowercased().hasPrefix("content-length:") {
            length = Int(line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
        }
        guard length > 0 else { return nil }
        return try? handle.read(upToCount: length)
    }

    static func write(result: [String: Any], id: Any) {
        writeObject(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func write(error: String, id: Any) {
        writeObject(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": error]])
    }

    static func writeObject(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        let header = "Content-Length: \(data.count)\r\n\r\n"
        FileHandle.standardOutput.write(Data(header.utf8))
        FileHandle.standardOutput.write(data)
    }
}

CanopyMCPMain.main()
