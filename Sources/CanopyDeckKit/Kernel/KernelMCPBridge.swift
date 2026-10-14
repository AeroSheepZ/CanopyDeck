import CanopyToolWire
import Darwin
import Foundation

/// 本地套接字。CanopyMCP 把 MCP 的 tools/call 转成这里的一行 JSON。
@MainActor
public enum KernelMCPBridge {
    private static var started = false

    public static func start() {
        guard !started else { return }
        started = true
        let path = CanopySupportPaths.socketFile().path
        try? FileManager.default.createDirectory(at: CanopySupportPaths.root(), withIntermediateDirectories: true)
        DispatchQueue.global(qos: .utility).async {
            serve(path)
        }
    }

    nonisolated private static func serve(_ path: String) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        unlink(path)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            path.withCString { source in
                _ = strncpy(UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: CChar.self), source, capacity - 1)
            }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            return
        }
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { continue }
            var buffer = Data()
            var byte: UInt8 = 0
            while buffer.count < 1_000_000 {
                let count = read(client, &byte, 1)
                if count <= 0 { break }
                if byte == 10 { break }
                buffer.append(byte)
            }
            let line = String(data: buffer, encoding: .utf8) ?? ""
            let semaphore = DispatchSemaphore(value: 0)
            let box = MCPResponseBox()
            Task { @MainActor in
                box.text = await reply(to: line)
                semaphore.signal()
            }
            semaphore.wait()
            let response = Data((box.text + "\n").utf8)
            response.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                _ = Darwin.write(client, base, raw.count)
            }
            close(client)
        }
    }

    static func reply(to line: String) async -> String {
        let kernel = Kernel.shared
        guard let data = line.data(using: .utf8),
              let request = try? JSONDecoder().decode(MCPRequest.self, from: data) else {
            return encode(MCPReply(id: "", text: "无法解析"))
        }
        let text: String
        switch request.op {
        case "list":
            text = kernel.commandsForLocalAgent().map { "\($0.id)\t\($0.title)" }.joined(separator: "\n")
        case "call":
            guard let commandID = request.commandID,
                  kernel.commandsForLocalAgent().contains(where: { $0.id == commandID }) else {
                text = "这条命令没有对 MCP 开放"
                break
            }
            await kernel.performCommand(commandID, paths: request.paths)
            text = kernel.lastResultMessage
        case "logs":
            text = kernel.logs.joined(separator: "\n")
        case "status":
            text = statusReport(kernel)
        case "reload":
            scriptPlugin()?.reload()
            text = "已重载"
        case "template":
            text = ScriptFolderPlugin.templateSource()
        case "write":
            guard let name = request.name, let contents = request.contents, let scripts = scriptPlugin() else {
                text = "脚本插件未安装"
                break
            }
            text = scripts.writeScript(named: name, contents: contents)
        default:
            text = "未知操作"
        }
        return encode(MCPReply(id: request.id, text: text))
    }

    /// 把登记表里的状态写成文本。图只留下说明和排行，不交曲线采样。
    private static func statusReport(_ kernel: Kernel) -> String {
        if kernel.statuses.isEmpty {
            return "没有正在登记的状态"
        }
        return kernel.statuses.map { statusBlock($0, kernel: kernel) }.joined(separator: "\n\n")
    }

    private static func statusBlock(_ status: StatusContribution, kernel: Kernel) -> String {
        let name = kernel.plugins.first { $0.id == status.ownerID }?.displayName ?? status.ownerID
        var lines = ["\(name)\t\(levelTitle(status.level))"]
        if !status.indicator.isEmpty {
            lines[0] += "\t\(status.indicator)"
        }
        if status.figures.isEmpty {
            if !status.text.isEmpty, status.text != name, status.text != status.indicator {
                lines.append(status.text)
            }
            for reading in status.readings {
                lines.append("\(reading.label)\t\(reading.value)")
            }
        } else {
            lines.append(contentsOf: figureLines(status.figures))
        }
        return lines.joined(separator: "\n")
    }

    private static func figureLines(_ figures: [StatusFigure]) -> [String] {
        figures.flatMap { figure -> [String] in
            switch figure {
            case .cores(let label, _, let detail, _, _):
                return ["\(label)\t\(detail)"]
            case .stacked(let label, _, let detail, _):
                return ["\(label)\t\(detail)"]
            case .meter(let label, _, let detail, _):
                return ["\(label)\t\(detail)"]
            case .rates(let label, let detail, _):
                return ["\(label)\t\(detail)"]
            case .ranks(let label, let rows):
                return [label] + rows.map { "\($0.name)\t\($0.value)" }
            }
        }
    }

    private static func levelTitle(_ level: StatusLevel) -> String {
        switch level {
        case .quiet: return "静默"
        case .notice: return "提示"
        case .warning: return "告警"
        case .critical: return "严重"
        }
    }

    private static func scriptPlugin() -> ScriptFolderPlugin? {
        Kernel.shared.plugins.first { $0.id == ScriptFolderPlugin.PLUGIN_ID } as? ScriptFolderPlugin
    }

    private static func encode(_ reply: MCPReply) -> String {
        guard let data = try? JSONEncoder().encode(reply) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

struct MCPRequest: Codable {
    var id: String
    var op: String
    var commandID: String?
    var paths: [String]?
    var name: String?
    var contents: String?
}

struct MCPReply: Codable {
    var id: String
    var text: String
}

final class MCPResponseBox: @unchecked Sendable {
    var text = ""
}
