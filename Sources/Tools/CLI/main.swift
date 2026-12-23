import CanopyToolWire
import Foundation

/// CanopyDeck 本地控制面 CLI，复用 `ControlClient` 与宿主共享同一套协议和权限开关。
enum CanopyCLIMain {
    static let EXIT_OK: Int32 = 0
    static let EXIT_FAILURE: Int32 = 1
    static let EXIT_USAGE: Int32 = 2
    static let EXIT_NOT_RUNNING: Int32 = 3

    enum Command {
        case help
        case operation(ControlOperation)
    }

    struct Invocation {
        let command: Command
        let json: Bool
    }

    struct ParseError: Error {
        let message: String
        let json: Bool
    }

    static func run(args: [String]) -> Int32 {
        ProcessLocalization.bootstrapFromEnvironment()
        let invocation: Invocation
        switch parse(args) {
        case .success(let value):
            invocation = value
        case .failure(let error):
            if error.json {
                let response = ControlResponse.failure(id: "", code: .invalidRequest, message: error.message)
                writeStdout(ControlClient.encodeCompactJSON(response))
            } else {
                writeStderr("\(error.message)\n\(usageText())")
            }
            return EXIT_USAGE
        }

        switch invocation.command {
        case .help:
            writeStdout(usageText())
            return EXIT_OK
        case .operation(let op):
            let response = ControlClient.send(op)
            if invocation.json {
                writeStdout(ControlClient.encodeCompactJSON(response))
            } else if response.ok, let payload = response.payload {
                writeStdout(formatPayload(payload))
            } else {
                let code = response.error?.code.rawValue ?? ControlErrorCode.transportError.rawValue
                let message = response.error?.message ?? ProcessLocalization.string("未知错误", bundle: .module)
                writeStderr("[\(code)] \(message)")
            }

            if response.ok {
                return EXIT_OK
            }
            return response.error?.code == .notRunning ? EXIT_NOT_RUNNING : EXIT_FAILURE
        }
    }

    static func parse(_ args: [String]) -> Result<Invocation, ParseError> {
        var json = false
        var positional: [String] = []
        var index = 0
        while index < args.count {
            let arg = args[index]
            if arg == "--json" {
                json = true
                index += 1
            } else {
                positional.append(arg)
                index += 1
            }
        }

        guard let subcommand = positional.first else {
            return .success(Invocation(command: .help, json: json))
        }
        let rest = Array(positional.dropFirst())

        switch subcommand {
        case "help", "-h", "--help":
            return .success(Invocation(command: .help, json: json))

        case "ping":
            guard rest.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("ping 不接受额外参数", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.ping), json: json))

        case "plugins":
            guard rest.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("plugins 不接受额外参数", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.listPlugins), json: json))

        case "commands":
            guard rest.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("commands 不接受额外参数", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.listCommands), json: json))

        case "call":
            return parseCall(rest, json: json)

        case "status":
            return parseStatus(rest, json: json)

        case "logs":
            return parseLogs(rest, json: json)

        case "ports":
            return parsePorts(rest, json: json)

        case "port-stop":
            return parsePortStop(rest, json: json)

        case "services":
            return parseServices(rest, json: json)

        default:
            return .failure(ParseError(
                message: ProcessLocalization.string("未知子命令：%@", bundle: .module, subcommand),
                json: json
            ))
        }
    }

    private static func parseCall(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        guard let commandID = args.first, !commandID.hasPrefix("-") else {
            return .failure(ParseError(message: ProcessLocalization.string("用法：canopy call <commandID> [--path <path> ...]", bundle: .module), json: json))
        }
        var paths: [String] = []
        var index = 1
        while index < args.count {
            let flag = args[index]
            guard flag == "--path" else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知参数：%@", bundle: .module, flag),
                    json: json
                ))
            }
            guard index + 1 < args.count else {
                return .failure(ParseError(message: ProcessLocalization.string("--path 缺少路径值", bundle: .module), json: json))
            }
            paths.append(args[index + 1])
            index += 2
        }
        return .success(Invocation(
            command: .operation(.callCommand(commandID: commandID, paths: paths.isEmpty ? nil : paths)),
            json: json
        ))
    }

    private static func parseStatus(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        var includeAlertsOnly = true
        for flag in args {
            if flag == "--no-alerts" {
                includeAlertsOnly = false
            } else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知参数：%@", bundle: .module, flag),
                    json: json
                ))
            }
        }
        return .success(Invocation(command: .operation(.readStatus(includeAlertsOnly: includeAlertsOnly)), json: json))
    }

    private static func parseLogs(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        var limit: Int?
        var index = 0
        while index < args.count {
            let flag = args[index]
            guard flag == "--limit" else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知参数：%@", bundle: .module, flag),
                    json: json
                ))
            }
            guard index + 1 < args.count,
                  let value = Int(args[index + 1]),
                  value >= 0 else {
                return .failure(ParseError(message: ProcessLocalization.string("--limit 必须是非负整数", bundle: .module), json: json))
            }
            limit = value
            index += 2
        }
        return .success(Invocation(command: .operation(.readLogs(limit: limit)), json: json))
    }

    private static func parsePorts(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        var loopbackOnly = false
        for flag in args {
            if flag == "--loopback" {
                loopbackOnly = true
            } else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知参数：%@", bundle: .module, flag),
                    json: json
                ))
            }
        }
        return .success(Invocation(command: .operation(.listPorts(loopbackOnly: loopbackOnly)), json: json))
    }

    private static func isPureDigits(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static let MAX_SERVICE_LOG_LINES = 500

    private static func sanitizeTSVField(_ text: String) -> String {
        sanitizeTerminalText(text, collapseNewlines: true)
    }

    /// 剥离 ANSI CSI/OSC 转义序列与 C0/C1/行分隔控制字符；未闭合序列有界回退避免吞掉后续输出。
    private static func sanitizeTerminalText(_ text: String, collapseNewlines: Bool) -> String {
        let scalars = Array(text.unicodeScalars)
        var output = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar.value == 0x1B {
                if index + 1 < scalars.count && scalars[index + 1].value == 0x5B {
                    var scan = index + 2
                    var terminated = false
                    while scan < scalars.count && scan - (index + 2) < 64 {
                        let code = scalars[scan].value
                        if code == 0x0A || code == 0x0D || code == 0x1B { break }
                        scan += 1
                        if (0x40...0x7E).contains(code) {
                            terminated = true
                            break
                        }
                    }
                    index = terminated ? scan : index + 2
                    continue
                }
                if index + 1 < scalars.count && scalars[index + 1].value == 0x5D {
                    var scan = index + 2
                    var terminated = false
                    while scan < scalars.count && scan - (index + 2) < 256 {
                        let code = scalars[scan].value
                        if code == 0x0A || code == 0x0D { break }
                        if code == 0x07 {
                            scan += 1
                            terminated = true
                            break
                        }
                        if code == 0x1B && scan + 1 < scalars.count && scalars[scan + 1].value == 0x5C {
                            scan += 2
                            terminated = true
                            break
                        }
                        scan += 1
                    }
                    index = terminated ? scan : index + 2
                    continue
                }
                index += 1
                continue
            }
            let value = scalar.value
            if value == 0x0A || value == 0x0D || value == 0x2028 || value == 0x2029 {
                if collapseNewlines {
                    output.append(Unicode.Scalar(0x20)!)
                } else if value == 0x0A {
                    output.append(scalar)
                }
                index += 1
                continue
            }
            if value == 0x09 {
                output.append(collapseNewlines ? Unicode.Scalar(0x20)! : scalar)
                index += 1
                continue
            }
            if value < 0x20 || (value >= 0x7F && value <= 0x9F) {
                index += 1
                continue
            }
            output.append(scalar)
            index += 1
        }
        return String(output)
    }

    private static func parsePortStop(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        var force = false
        var startSec: UInt64?
        var startUsec: UInt64?
        var positional: [String] = []
        var index = 0
        while index < args.count {
            let arg = args[index]
            if arg == "--force" {
                force = true
                index += 1
            } else if arg == "--start-sec" {
                guard index + 1 < args.count,
                      isPureDigits(args[index + 1]),
                      let value = UInt64(args[index + 1]) else {
                    return .failure(ParseError(
                        message: ProcessLocalization.string("--start-sec 必须是非负整数", bundle: .module),
                        json: json
                    ))
                }
                startSec = value
                index += 2
            } else if arg == "--start-usec" {
                guard index + 1 < args.count,
                      isPureDigits(args[index + 1]),
                      let value = UInt64(args[index + 1]) else {
                    return .failure(ParseError(
                        message: ProcessLocalization.string("--start-usec 必须是非负整数", bundle: .module),
                        json: json
                    ))
                }
                startUsec = value
                index += 2
            } else if arg.hasPrefix("-") {
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知参数：%@", bundle: .module, arg),
                    json: json
                ))
            } else {
                positional.append(arg)
                index += 1
            }
        }
        guard (startSec == nil) == (startUsec == nil) else {
            return .failure(ParseError(
                message: ProcessLocalization.string("--start-sec 与 --start-usec 必须同时提供", bundle: .module),
                json: json
            ))
        }
        guard positional.count == 2,
              isPureDigits(positional[0]),
              isPureDigits(positional[1]),
              let pid = Int32(positional[0]),
              pid > 0,
              let port = Int(positional[1]),
              (1...65535).contains(port) else {
            return .failure(ParseError(
                message: ProcessLocalization.string("用法：canopy port-stop <pid> <port> [--force] [--start-sec <n> --start-usec <n>]", bundle: .module),
                json: json
            ))
        }
        return .success(Invocation(
            command: .operation(.stopPort(
                pid: pid,
                port: port,
                force: force,
                expectedStartTimeSec: startSec,
                expectedStartTimeUsec: startUsec
            )),
            json: json
        ))
    }

    private static func parseServices(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        guard let action = args.first else {
            return .failure(ParseError(
                message: ProcessLocalization.string("用法：canopy services <list|projects|ensure|stop|logs> ...", bundle: .module),
                json: json
            ))
        }
        let rest = Array(args.dropFirst())
        switch action {
        case "list":
            guard rest.isEmpty else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("services list 不接受额外参数", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(command: .operation(.listServices), json: json))

        case "projects":
            var query: String?
            var index = 0
            while index < rest.count {
                let flag = rest[index]
                guard flag == "--query" else {
                    return .failure(ParseError(
                        message: ProcessLocalization.string("未知参数：%@", bundle: .module, flag),
                        json: json
                    ))
                }
                guard index + 1 < rest.count else {
                    return .failure(ParseError(
                        message: ProcessLocalization.string("--query 缺少关键词", bundle: .module),
                        json: json
                    ))
                }
                query = rest[index + 1]
                index += 2
            }
            return .success(Invocation(command: .operation(.listProjects(query: query)), json: json))

        case "ensure":
            guard rest.count == 2, !rest[0].isEmpty, !rest[1].isEmpty else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("用法：canopy services ensure <project> <script>", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(
                command: .operation(.ensureService(project: rest[0], script: rest[1], source: .ai)),
                json: json
            ))

        case "stop":
            var force = false
            var positional: [String] = []
            for arg in rest {
                if arg == "--force" {
                    force = true
                } else if arg.hasPrefix("-") {
                    return .failure(ParseError(
                        message: ProcessLocalization.string("未知参数：%@", bundle: .module, arg),
                        json: json
                    ))
                } else {
                    positional.append(arg)
                }
            }
            guard positional.count == 1, !positional[0].isEmpty else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("用法：canopy services stop <serviceID> [--force]", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(
                command: .operation(.stopService(serviceID: positional[0], force: force)),
                json: json
            ))

        case "logs":
            var lines: Int?
            var positional: [String] = []
            var index = 0
            while index < rest.count {
                let arg = rest[index]
                if arg == "--lines" {
                    guard index + 1 < rest.count,
                          isPureDigits(rest[index + 1]),
                          let value = Int(rest[index + 1]),
                          value > 0,
                          value <= MAX_SERVICE_LOG_LINES else {
                        return .failure(ParseError(
                            message: ProcessLocalization.string("--lines 必须是 1 到 500 的整数", bundle: .module),
                            json: json
                        ))
                    }
                    lines = value
                    index += 2
                } else if arg.hasPrefix("-") {
                    return .failure(ParseError(
                        message: ProcessLocalization.string("未知参数：%@", bundle: .module, arg),
                        json: json
                    ))
                } else {
                    positional.append(arg)
                    index += 1
                }
            }
            guard positional.count == 1, !positional[0].isEmpty else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("用法：canopy services logs <serviceID> [--lines <n>]", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(
                command: .operation(.readServiceLogs(serviceID: positional[0], lines: lines)),
                json: json
            ))

        default:
            return .failure(ParseError(
                message: ProcessLocalization.string("未知 services 子命令：%@", bundle: .module, action),
                json: json
            ))
        }
    }

    private static func formatPayload(_ payload: ControlPayload) -> String {
        switch payload {
        case .ping(let info):
            return "CanopyDeck \(info.appVersion) protocol=\(info.protocolVersion) plugins=\(info.pluginCount) commands=\(info.openCommandCount)"

        case .plugins(let plugins):
            if plugins.isEmpty {
                return ProcessLocalization.string("没有已安装插件", bundle: .module)
            }
            return plugins.map { plugin in
                let state = plugin.enabled ? "enabled" : "disabled"
                let deps = plugin.dependenciesMet ? "ready" : "waiting"
                return "\(state)\t\(deps)\t\(plugin.group.rawValue)\t\(plugin.id)\t\(plugin.displayName)"
            }.joined(separator: "\n")

        case .commands(let commands):
            if commands.isEmpty {
                return ProcessLocalization.string("没有对本机助手开放的命令", bundle: .module)
            }
            return commands.map { command in
                var fields = [command.id, command.ownerName, command.title]
                if command.needsFinderTargets {
                    fields.append("finder:\(command.finderPathUse?.rawValue ?? "any")")
                }
                if let shortcut = command.shortcut, !shortcut.isEmpty {
                    fields.append("key:\(shortcut)")
                }
                return fields.joined(separator: "\t")
            }.joined(separator: "\n")

        case .commandResult(let result):
            var lines = [sanitizeTerminalText(result.message, collapseNewlines: false)]
            for item in result.items {
                let id = sanitizeTSVField(item.id)
                let title = sanitizeTSVField(item.title)
                let subtitle = sanitizeTSVField(item.subtitle)
                lines.append(subtitle.isEmpty ? "\(id)\t\(title)" : "\(id)\t\(title)\t\(subtitle)")
            }
            return lines.joined(separator: "\n")

        case .status(let statuses):
            if statuses.isEmpty {
                return ProcessLocalization.string("没有正在登记的状态", bundle: .module)
            }
            return statuses.map { status in
                var header = "\(status.ownerName)\t\(status.level.rawValue)"
                if !status.indicator.isEmpty {
                    header += "\t\(status.indicator)"
                }
                var lines = [header]
                if !status.detail.isEmpty {
                    lines.append(status.detail)
                } else if status.figures.isEmpty, !status.text.isEmpty, status.text != status.ownerName, status.text != status.indicator {
                    lines.append(status.text)
                }
                for reading in status.readings {
                    lines.append("\(reading.label)\t\(reading.value)")
                }
                for figure in status.figures {
                    if figure.rows.isEmpty {
                        lines.append(figure.detail.isEmpty ? figure.label : "\(figure.label)\t\(figure.detail)")
                    } else {
                        lines.append(figure.label)
                        lines.append(contentsOf: figure.rows.map { "\($0.name)\t\($0.value)" })
                    }
                }
                return lines.joined(separator: "\n")
            }.joined(separator: "\n\n")

        case .logs(let logs):
            if logs.lines.isEmpty {
                return ProcessLocalization.string("没有日志", bundle: .module)
            }
            return logs.lines.map { sanitizeTerminalText($0, collapseNewlines: true) }.joined(separator: "\n")

        case .ports(let ports):
            if ports.isEmpty {
                return ProcessLocalization.string("没有正在监听的 TCP 端口", bundle: .module)
            }
            return ports.map { entry in
                let bind = sanitizeTSVField(entry.bindAddresses.joined(separator: ","))
                var fields = [":\(entry.port)", "pid:\(entry.pid)", bind, sanitizeTSVField(entry.processName)]
                if entry.startTimeSec > 0 || entry.startTimeUsec > 0 {
                    fields.append("start:\(entry.startTimeSec):\(entry.startTimeUsec)")
                }
                if !entry.workingDirectory.isEmpty {
                    fields.append(sanitizeTSVField(entry.workingDirectory))
                }
                return fields.joined(separator: "\t")
            }.joined(separator: "\n")

        case .services(let services):
            if services.isEmpty {
                return ProcessLocalization.string("没有运行中的受管服务", bundle: .module)
            }
            return services.map(formatServiceLine).joined(separator: "\n")

        case .projects(let projects):
            if projects.isEmpty {
                return ProcessLocalization.string("没有已扫描到的前端项目", bundle: .module)
            }
            return projects.map { project in
                let scripts = sanitizeTSVField(project.scripts.joined(separator: ","))
                var fields = [
                    sanitizeTSVField(project.name),
                    project.packageManager.rawValue,
                    scripts,
                    sanitizeTSVField(project.path)
                ]
                if let packageName = project.packageName {
                    let sanitizedPackage = sanitizeTSVField(packageName).trimmingCharacters(in: .whitespaces)
                    let sanitizedName = sanitizeTSVField(project.name).trimmingCharacters(in: .whitespaces)
                    if !sanitizedPackage.isEmpty && sanitizedPackage != sanitizedName {
                        fields.append("pkg:\(sanitizedPackage)")
                    }
                }
                return fields.joined(separator: "\t")
            }.joined(separator: "\n")

        case .serviceEnsure(let ensured):
            let tag = ensured.reused ? "reused" : "started"
            var lines = ["\(tag)\t\(formatServiceLine(ensured.service))"]
            if !ensured.logTail.isEmpty {
                lines.append(contentsOf: ensured.logTail.map { sanitizeTerminalText($0, collapseNewlines: true) })
            }
            return lines.joined(separator: "\n")

        case .serviceLogs(let tail):
            if tail.lines.isEmpty {
                return ProcessLocalization.string("没有日志", bundle: .module)
            }
            return tail.lines.map { sanitizeTerminalText($0, collapseNewlines: true) }.joined(separator: "\n")
        }
    }

    private static func formatServiceLine(_ service: ManagedService) -> String {
        let portText = service.ports.first.map { ":\($0.port)" } ?? "starting"
        var fields = [
            sanitizeTSVField(service.id),
            sanitizeTSVField(service.projectName),
            sanitizeTSVField(service.script),
            service.packageManager.rawValue,
            "pid:\(service.pid)",
            portText,
            "by:\(service.startedBy.rawValue)"
        ]
        if let openURL = service.openURL, !openURL.isEmpty {
            fields.append(sanitizeTSVField(openURL))
        }
        fields.append(sanitizeTSVField(service.projectPath))
        return fields.joined(separator: "\t")
    }

    private static func usageText() -> String {
        ProcessLocalization.string(
            "用法：canopy <ping|plugins|commands|call|status|logs|ports|port-stop|services> [--json]\n  ping                                                             检查运行状态与协议版本\n  plugins                                                          列出插件与启用状态\n  commands                                                         列出对本机助手开放的命令\n  call <commandID> [--path p]                                      执行已开放命令\n  status [--no-alerts]                                             读取状态摘要\n  logs [--limit n]                                                 读取最近日志\n  ports [--loopback]                                               列出监听 TCP 端口\n  port-stop <pid> <port> [--force] [--start-sec n --start-usec n]  停止监听进程（需在助手页显式开启）\n  services list                                                    列出运行中的受管前端服务\n  services projects [--query q]                                    列出已扫描的前端项目与脚本\n  services ensure <project> <script>                               幂等启动或复用前端服务\n  services stop <serviceID> [--force]                              停止受管服务（--force 需在助手页开启）\n  services logs <serviceID> [--lines n]                            读取受管服务日志尾",
            bundle: .module
        )
    }

    private static func writeStdout(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    private static func writeStderr(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

exit(CanopyCLIMain.run(args: Array(CommandLine.arguments.dropFirst())))
