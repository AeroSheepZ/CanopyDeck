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

    private static func sanitizeTSVField(_ text: String) -> String {
        String(text.unicodeScalars.map { scalar in
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return Character(" ")
            }
            return Character(scalar)
        })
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
            var lines = [result.message]
            for item in result.items {
                lines.append(item.subtitle.isEmpty ? "\(item.id)\t\(item.title)" : "\(item.id)\t\(item.title)\t\(item.subtitle)")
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
            return logs.lines.joined(separator: "\n")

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
        }
    }

    private static func usageText() -> String {
        ProcessLocalization.string(
            "用法：canopy <ping|plugins|commands|call|status|logs|ports|port-stop> [--json]\n  ping                                                             检查运行状态与协议版本\n  plugins                                                          列出插件与启用状态\n  commands                                                         列出对本机助手开放的命令\n  call <commandID> [--path p]                                      执行已开放命令\n  status [--no-alerts]                                             读取状态摘要\n  logs [--limit n]                                                 读取最近日志\n  ports [--loopback]                                               列出监听 TCP 端口\n  port-stop <pid> <port> [--force] [--start-sec n --start-usec n]  停止监听进程（需在助手页显式开启）",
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
