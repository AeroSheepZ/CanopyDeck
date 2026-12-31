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
                writeStderr("[\(code)] \(TerminalTextSanitizer.sanitize(message, collapseNewlines: false))")
            }

            if response.ok {
                return EXIT_OK
            }
            return response.error?.code == .notRunning ? EXIT_NOT_RUNNING : EXIT_FAILURE
        }
    }

    static func parse(_ args: [String]) -> Result<Invocation, ParseError> {
        var json = false
        var optionArgs: [String] = []
        var trailingArgs: [String] = []
        var valueFlagNext = false
        var valueFlagIsFreeText = false
        var stopOptionParsing = false
        let freeTextValueFlags: Set<String> = ["--query", "--grep", "--text"]
        let strictValueFlags: Set<String> = ["--path", "--limit", "--start-sec", "--start-usec", "--category", "--lines", "--since-offset", "--since-token", "--file", "--link"]
        let valueFlags = freeTextValueFlags.union(strictValueFlags)
        for arg in args {
            if stopOptionParsing {
                trailingArgs.append(arg)
                continue
            }
            if valueFlagNext {
                if !valueFlagIsFreeText && arg == "--json" {
                    // 避免 `canopy shelf add --file --json` 把全局输出开关吞成参数值。
                    json = true
                    valueFlagNext = false
                    valueFlagIsFreeText = false
                    continue
                }
                optionArgs.append(arg)
                valueFlagNext = false
                valueFlagIsFreeText = false
                continue
            }
            if arg == "--" {
                stopOptionParsing = true
                continue
            }
            if arg == "--json" {
                json = true
                continue
            }
            optionArgs.append(arg)
            if valueFlags.contains(arg) {
                valueFlagNext = true
                valueFlagIsFreeText = freeTextValueFlags.contains(arg)
            }
        }

        let positional = optionArgs + (trailingArgs.isEmpty ? [] : ["--"] + trailingArgs)
        guard let subcommand = optionArgs.first else {
            if let unexpected = trailingArgs.first {
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知子命令：%@", bundle: .module, unexpected),
                    json: json
                ))
            }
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

        case "clipboard":
            return parseClipboard(rest, json: json)

        case "shelf":
            return parseShelf(rest, json: json)

        default:
            return .failure(ParseError(
                message: ProcessLocalization.string("未知子命令：%@", bundle: .module, subcommand),
                json: json
            ))
        }
    }

    private static func stripLeadingTerminator(_ args: [String]) -> [String] {
        args.first == "--" ? Array(args.dropFirst()) : args
    }

    private static func parseCall(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        let normalized = stripLeadingTerminator(args)
        guard let commandID = normalized.first, !commandID.isEmpty, (args.first == "--" || !commandID.hasPrefix("-")) else {
            return .failure(ParseError(message: ProcessLocalization.string("用法：canopy call <commandID> [--path <path> ...]", bundle: .module), json: json))
        }
        var paths: [String] = []
        var index = 1
        while index < normalized.count {
            let flag = normalized[index]
            if flag == "--" {
                guard index + 1 < normalized.count else { break }
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知参数：%@", bundle: .module, normalized[index + 1]),
                    json: json
                ))
            }
            guard flag == "--path" else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("未知参数：%@", bundle: .module, flag),
                    json: json
                ))
            }
            guard index + 1 < normalized.count else {
                return .failure(ParseError(message: ProcessLocalization.string("--path 缺少路径值", bundle: .module), json: json))
            }
            paths.append(normalized[index + 1])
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
                  isPureDigits(args[index + 1]),
                  let value = Int(args[index + 1]) else {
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
        TerminalTextSanitizer.sanitizeTSVField(text)
    }

    private static func sanitizeTerminalText(_ text: String, collapseNewlines: Bool) -> String {
        TerminalTextSanitizer.sanitize(text, collapseNewlines: collapseNewlines)
    }

    private static func parsePortStop(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        var force = false
        var startSec: UInt64?
        var startUsec: UInt64?
        var positional: [String] = []
        var afterTerminator = false
        var index = 0
        while index < args.count {
            let arg = args[index]
            if afterTerminator {
                positional.append(arg)
                index += 1
                continue
            }
            if arg == "--" {
                afterTerminator = true
                index += 1
                continue
            }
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
                message: ProcessLocalization.string("用法：canopy services <list|exits|exit-dismiss|projects|ensure|restart|stop|logs> ...", bundle: .module),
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

        case "exits":
            guard rest.isEmpty else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("services exits 不接受额外参数", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(command: .operation(.listServiceExits), json: json))

        case "exit-dismiss":
            let normalized = stripLeadingTerminator(rest)
            guard normalized.count == 1, !normalized[0].isEmpty, (rest.first == "--" || !normalized[0].hasPrefix("-")) else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("用法：canopy services exit-dismiss <serviceID>", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(command: .operation(.dismissServiceExit(serviceID: normalized[0])), json: json))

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
            let normalized = stripLeadingTerminator(rest)
            guard normalized.count == 2, !normalized[0].isEmpty, !normalized[1].isEmpty else {
                return .failure(ParseError(
                    message: ProcessLocalization.string("用法：canopy services ensure <project> <script>", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(
                command: .operation(.ensureService(project: normalized[0], script: normalized[1], source: .ai)),
                json: json
            ))

        case "restart":
            var positional: [String] = []
            var afterTerminator = false
            for arg in rest {
                if afterTerminator {
                    positional.append(arg)
                } else if arg == "--" {
                    afterTerminator = true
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
                    message: ProcessLocalization.string("用法：canopy services restart <serviceID>", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(
                command: .operation(.restartService(serviceID: positional[0])),
                json: json
            ))

        case "stop":
            var force = false
            var positional: [String] = []
            var afterTerminator = false
            for arg in rest {
                if afterTerminator {
                    positional.append(arg)
                } else if arg == "--" {
                    afterTerminator = true
                } else if arg == "--force" {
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
            var grep: String?
            var sinceOffset: UInt64?
            var sinceToken: String?
            var positional: [String] = []
            var afterTerminator = false
            var index = 0
            while index < rest.count {
                let arg = rest[index]
                if afterTerminator {
                    positional.append(arg)
                    index += 1
                    continue
                }
                if arg == "--" {
                    afterTerminator = true
                    index += 1
                    continue
                }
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
                } else if arg == "--grep" {
                    guard index + 1 < rest.count, !rest[index + 1].isEmpty else {
                        return .failure(ParseError(
                            message: ProcessLocalization.string("--grep 缺少关键词", bundle: .module),
                            json: json
                        ))
                    }
                    grep = rest[index + 1]
                    index += 2
                } else if arg == "--since-offset" {
                    guard index + 1 < rest.count,
                          isPureDigits(rest[index + 1]),
                          let offset = UInt64(rest[index + 1]) else {
                        return .failure(ParseError(
                            message: ProcessLocalization.string("--since-offset 必须是非负整数", bundle: .module),
                            json: json
                        ))
                    }
                    sinceOffset = offset
                    index += 2
                } else if arg == "--since-token" {
                    guard index + 1 < rest.count, !rest[index + 1].isEmpty else {
                        return .failure(ParseError(
                            message: ProcessLocalization.string("--since-token 缺少令牌", bundle: .module),
                            json: json
                        ))
                    }
                    sinceToken = rest[index + 1]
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
                    message: ProcessLocalization.string("用法：canopy services logs <serviceID> [--lines <n>] [--grep <text>] [--since-offset <n>] [--since-token <t>]", bundle: .module),
                    json: json
                ))
            }
            return .success(Invocation(
                command: .operation(.readServiceLogs(serviceID: positional[0], lines: lines, grep: grep, sinceOffset: sinceOffset, sinceToken: sinceToken)),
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
                let owner = sanitizeTSVField(status.ownerName)
                let indicator = sanitizeTSVField(status.indicator)
                var header = "\(owner)\t\(status.level.rawValue)"
                if !indicator.isEmpty {
                    header += "\t\(indicator)"
                }
                var lines = [header]
                if !status.detail.isEmpty {
                    lines.append(sanitizeTSVField(status.detail))
                } else if status.figures.isEmpty, !status.text.isEmpty, status.text != status.ownerName, status.text != status.indicator {
                    lines.append(sanitizeTSVField(status.text))
                }
                for reading in status.readings {
                    lines.append("\(sanitizeTSVField(reading.label))\t\(sanitizeTSVField(reading.value))")
                }
                for figure in status.figures {
                    let label = sanitizeTSVField(figure.label)
                    let detail = sanitizeTSVField(figure.detail)
                    if figure.rows.isEmpty {
                        lines.append(detail.isEmpty ? label : "\(label)\t\(detail)")
                    } else {
                        lines.append(label)
                        lines.append(contentsOf: figure.rows.map { "\(sanitizeTSVField($0.name))\t\(sanitizeTSVField($0.value))" })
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
                var fields = [":\(entry.port)", "pid:\(entry.pid)", "cat:\(entry.category.rawValue)", bind, sanitizeTSVField(entry.processName)]
                if entry.startTimeSec > 0 || entry.startTimeUsec > 0 {
                    fields.append("start:\(entry.startTimeSec):\(entry.startTimeUsec)")
                }
                if !entry.workingDirectory.isEmpty {
                    fields.append(sanitizeTSVField(entry.workingDirectory))
                }
                if let serviceID = entry.managedServiceID,
                   let label = entry.managedServiceLabel,
                   !serviceID.isEmpty,
                   !label.isEmpty {
                    fields.append("service_id=\(sanitizeTSVField(serviceID))")
                    fields.append("service_label=\(sanitizeTSVField(label))")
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
                return ProcessLocalization.string("没有已扫描或已登记的项目", bundle: .module)
            }
            return projects.map(formatProjectLine).joined(separator: "\n")

        case .serviceEnsure(let ensured):
            var lines: [String]
            let tailToPrint: [String]
            if let completed = ensured.completedExit {
                lines = ["completed\t\(formatExitLine(completed))"]
                // formatExitLine 已输出末行 tail，避免单行重复打印。
                tailToPrint = (ensured.logTail.count == 1 && ensured.logTail.last == completed.errorTail.last)
                    ? []
                    : ensured.logTail
            } else {
                let tag = ensured.reused ? "reused" : "started"
                lines = ["\(tag)\t\(formatServiceLine(ensured.service))"]
                tailToPrint = ensured.logTail
            }
            if !tailToPrint.isEmpty {
                lines.append(contentsOf: tailToPrint.map { sanitizeTerminalText($0, collapseNewlines: true) })
            }
            return lines.joined(separator: "\n")

        case .serviceLogs(let tail):
            var outputLines: [String] = []
            if tail.didReset {
                outputLines.append("reset\toffset:\(tail.nextOffset)")
            }
            if tail.lines.isEmpty {
                if outputLines.isEmpty {
                    return ProcessLocalization.string("没有日志", bundle: .module)
                }
                return outputLines.joined(separator: "\n")
            }
            outputLines.append(contentsOf: tail.lines.map { sanitizeTerminalText($0, collapseNewlines: true) })
            return outputLines.joined(separator: "\n")

        case .serviceExits(let exits):
            if exits.isEmpty {
                return ProcessLocalization.string("没有退出记录", bundle: .module)
            }
            return exits.map(formatExitLine).joined(separator: "\n")

        case .clipboardItems(let items):
            if items.isEmpty {
                return ProcessLocalization.string("没有匹配的剪贴板记录", bundle: .module)
            }
            return items.map { item in
                let pinFlag = item.pinned ? "pin" : "-"
                return [
                    sanitizeTSVField(item.id),
                    item.category,
                    pinFlag,
                    sanitizeTSVField(item.preview)
                ].joined(separator: "\t")
            }.joined(separator: "\n")

        case .clipboardItem(let detail):
            var lines = [
                "\(sanitizeTSVField(detail.id))\t\(detail.category)\t\(detail.pinned ? "pin" : "-")\(detail.truncated ? "\ttruncated" : "")"
            ]
            if detail.kind == "file" {
                lines.append(contentsOf: detail.filePaths.map { sanitizeTerminalText($0, collapseNewlines: true) })
            } else if detail.kind == "image" {
                if let imagePath = detail.imagePath {
                    lines.append(sanitizeTerminalText(imagePath, collapseNewlines: true))
                }
            } else if !detail.body.isEmpty {
                lines.append(sanitizeTerminalText(detail.body, collapseNewlines: false))
            }
            return lines.joined(separator: "\n")

        case .shelfItems(let items):
            if items.isEmpty {
                return ProcessLocalization.string("暂存架为空", bundle: .module)
            }
            return items.map { item in
                var fields = [sanitizeTSVField(item.id), item.type, sanitizeTSVField(item.name)]
                if let path = item.path {
                    fields.append(sanitizeTSVField(path))
                } else if let url = item.url {
                    fields.append(sanitizeTSVField(url))
                } else if !item.preview.isEmpty {
                    fields.append(sanitizeTSVField(item.preview))
                }
                return fields.joined(separator: "\t")
            }.joined(separator: "\n")

        case .shelfMutation(let result):
            var parts: [String] = []
            if result.addedCount > 0 { parts.append("added:\(result.addedCount)") }
            if result.skippedCount > 0 { parts.append("skipped:\(result.skippedCount)") }
            if result.removedCount > 0 { parts.append("removed:\(result.removedCount)") }
            parts.append("total:\(result.items.count)")
            var line = parts.joined(separator: "\t")
            if !result.rejectedReasons.isEmpty {
                line += "\nrejected:\t" + result.rejectedReasons.map { sanitizeTSVField($0) }.joined(separator: "; ")
            }
            return line
        }
    }

    private static func parseClipboard(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        guard let action = args.first else {
            return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard <list|get|pin|delete|restore>", bundle: .module), json: json))
        }
        let rest = Array(args.dropFirst())
        switch action {
        case "list":
            var query: String?
            var category: String?
            var limit: Int?
            var index = 0
            while index < rest.count {
                let flag = rest[index]
                if flag == "--query" {
                    guard index + 1 < rest.count else {
                        return .failure(ParseError(message: ProcessLocalization.string("%@ 缺少参数值", bundle: .module, flag), json: json))
                    }
                    query = rest[index + 1]
                    index += 2
                } else if flag == "--category" {
                    guard index + 1 < rest.count else {
                        return .failure(ParseError(message: ProcessLocalization.string("%@ 缺少参数值", bundle: .module, flag), json: json))
                    }
                    category = rest[index + 1]
                    index += 2
                } else if flag == "--limit" {
                    guard index + 1 < rest.count else {
                        return .failure(ParseError(message: ProcessLocalization.string("%@ 缺少参数值", bundle: .module, flag), json: json))
                    }
                    let raw = rest[index + 1]
                    guard isPureDigits(raw),
                          let value = Int(raw),
                          (1...AssistantPayloadLimits.MAX_CLIPBOARD_LIST_LIMIT).contains(value) else {
                        return .failure(ParseError(
                            message: ProcessLocalization.string("--limit 必须是 1 到 %lld 的整数", bundle: .module, AssistantPayloadLimits.MAX_CLIPBOARD_LIST_LIMIT),
                            json: json
                        ))
                    }
                    limit = value
                    index += 2
                } else {
                    return .failure(ParseError(message: ProcessLocalization.string("未知或无效参数：%@", bundle: .module, flag), json: json))
                }
            }
            return .success(Invocation(command: .operation(.listClipboard(query: query, category: category, limit: limit)), json: json))

        case "get":
            let normalizedArgs = stripLeadingTerminator(rest)
            guard normalizedArgs.count == 1 else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard get <id>", bundle: .module), json: json))
            }
            let itemID = normalizedArgs[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard get <id>", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.getClipboardItem(id: itemID)), json: json))

        case "pin":
            let normalized = stripLeadingTerminator(rest)
            guard normalized.count == 2, (normalized[1] == "--on" || normalized[1] == "--off") else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard pin <id> --on|--off", bundle: .module), json: json))
            }
            let itemID = normalized[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard pin <id> --on|--off", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.pinClipboardItem(id: itemID, pinned: normalized[1] == "--on")), json: json))

        case "delete":
            let normalizedArgs = stripLeadingTerminator(rest)
            guard normalizedArgs.count == 1 else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard delete <id>", bundle: .module), json: json))
            }
            let itemID = normalizedArgs[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard delete <id>", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.deleteClipboardItem(id: itemID)), json: json))

        case "restore":
            let normalizedArgs = stripLeadingTerminator(rest)
            guard normalizedArgs.count == 1 else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard restore <id>", bundle: .module), json: json))
            }
            let itemID = normalizedArgs[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy clipboard restore <id>", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.restoreClipboardItem(id: itemID)), json: json))

        default:
            return .failure(ParseError(message: ProcessLocalization.string("未知 clipboard 子命令：%@", bundle: .module, action), json: json))
        }
    }

    private static func parseShelf(_ args: [String], json: Bool) -> Result<Invocation, ParseError> {
        guard let action = args.first else {
            return .failure(ParseError(message: ProcessLocalization.string("用法：canopy shelf <list|add|remove|clear>", bundle: .module), json: json))
        }
        let rest = Array(args.dropFirst())
        switch action {
        case "list":
            guard rest.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("shelf list 不接受额外参数", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.listShelf), json: json))

        case "add":
            var files: [String] = []
            var texts: [String] = []
            var links: [String] = []
            var index = 0
            while index < rest.count {
                let flag = rest[index]
                if flag == "--" {
                    guard index + 1 < rest.count else { break }
                    return .failure(ParseError(message: ProcessLocalization.string("未知参数：%@", bundle: .module, rest[index + 1]), json: json))
                }
                guard flag == "--file" || flag == "--text" || flag == "--link" else {
                    return .failure(ParseError(message: ProcessLocalization.string("未知参数：%@", bundle: .module, flag), json: json))
                }
                guard index + 1 < rest.count else {
                    return .failure(ParseError(message: ProcessLocalization.string("%@ 缺少参数值", bundle: .module, flag), json: json))
                }
                if flag == "--file" {
                    files.append(rest[index + 1])
                } else if flag == "--text" {
                    texts.append(rest[index + 1])
                } else {
                    links.append(rest[index + 1])
                }
                index += 2
            }
            guard !files.isEmpty || !texts.isEmpty || !links.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy shelf add [--file <p>] [--text <t>] [--link <u>]", bundle: .module), json: json))
            }
            return .success(Invocation(
                command: .operation(.addShelfItems(
                    files: files.isEmpty ? nil : files,
                    texts: texts.isEmpty ? nil : texts,
                    links: links.isEmpty ? nil : links
                )),
                json: json
            ))

        case "remove":
            let normalizedArgs = stripLeadingTerminator(rest)
            guard normalizedArgs.count == 1 else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy shelf remove <id>", bundle: .module), json: json))
            }
            let itemID = normalizedArgs[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemID.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("用法：canopy shelf remove <id>", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.removeShelfItem(id: itemID)), json: json))

        case "clear":
            guard rest.isEmpty else {
                return .failure(ParseError(message: ProcessLocalization.string("shelf clear 不接受额外参数", bundle: .module), json: json))
            }
            return .success(Invocation(command: .operation(.clearShelf), json: json))

        default:
            return .failure(ParseError(message: ProcessLocalization.string("未知 shelf 子命令：%@", bundle: .module, action), json: json))
        }
    }

    private static func formatExitLine(_ exit: ExitedServiceRecord) -> String {
        let reason: String
        switch exit.exitReason {
        case .completed:
            reason = "ok:\(exit.durationSeconds)s"
        case .exitedNonZero:
            reason = "exit:\(exit.exitCode ?? -1)"
        case .signaled:
            reason = "sig:\(exit.signal ?? -1)"
        case .exitedUnknown:
            reason = "unknown"
        }
        var fields = [
            sanitizeTSVField(exit.serviceID),
            sanitizeTSVField(exit.projectName),
            sanitizeTSVField(exit.script),
            exit.packageManager.rawValue,
            reason,
            "by:\(exit.startedBy.rawValue)",
            sanitizeTSVField(exit.projectPath)
        ]
        if let lastLine = exit.errorTail.last, !lastLine.isEmpty {
            fields.append("tail:\(sanitizeTSVField(lastLine))")
        }
        return fields.joined(separator: "\t")
    }

    static func formatProjectLine(_ project: ProjectSummary) -> String {
        let scripts = sanitizeTSVField(project.scripts.joined(separator: ","))
        var fields = [
            sanitizeTSVField(project.name),
            project.packageManager.rawValue,
            scripts,
            sanitizeTSVField(project.path)
        ]
        if project.customServiceID != nil {
            fields.append("id:\(sanitizeTSVField(project.id))")
        } else if let packageName = project.packageName {
            let sanitizedPackage = sanitizeTSVField(packageName).trimmingCharacters(in: .whitespaces)
            let sanitizedName = sanitizeTSVField(project.name).trimmingCharacters(in: .whitespaces)
            if !sanitizedPackage.isEmpty && sanitizedPackage != sanitizedName {
                fields.append("pkg:\(sanitizedPackage)")
            }
        }
        return fields.joined(separator: "\t")
    }

    private static func formatServiceLine(_ service: ManagedService) -> String {
        let portText = service.ports.first.map { ":\($0.port)" }
            ?? (service.isStarting ? "starting" : "running")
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
            "用法：canopy <ping|plugins|commands|call|status|logs|ports|port-stop|services|clipboard|shelf> [--json]\n  ping                                                                      检查运行状态与协议版本\n  plugins                                                                   列出插件与启用状态\n  commands                                                                  列出对本机助手开放的命令\n  call <commandID> [--path p]                                               执行已开放命令\n  status [--no-alerts]                                                      读取状态摘要\n  logs [--limit n]                                                          读取最近日志\n  ports [--loopback]                                                        列出监听 TCP 端口（含 cat:<managed|dev|app|system>）\n  port-stop <pid> <port> [--force] [--start-sec n --start-usec n]           停止监听进程（需在助手页显式开启）\n  services list                                                             列出运行中的受管开发服务\n  services exits                                                            列出最近异常退出或已完成的一次性任务记录\n  services exit-dismiss <serviceID>                                         忽略指定退出记录\n  services projects [--query q]                                             列出已扫描项目与自定义服务\n  services ensure <project> <script>                                        幂等启动或复用开发服务\n  services restart <serviceID>                                              原子重启运行中的受管服务\n  services stop <serviceID> [--force]                                       停止受管服务（--force 需在助手页开启）\n  services logs <serviceID> [--lines n] [--grep text] [--since-offset n]    读取受管服务日志尾或增量（支持 --since-token）\n  clipboard list [--query q] [--category c] [--limit n]                     检索剪贴板摘要（默认关闭，需显式授权）\n  clipboard get <id>                                                        读取剪贴板原文（默认关闭，需显式授权）\n  clipboard pin <id> --on|--off                                             固定或取消固定剪贴板项（默认关闭，需显式授权）\n  clipboard delete <id>                                                     删除剪贴板记录（默认关闭，需显式授权）\n  clipboard restore <id>                                                    写回剪贴板但不自动粘贴（默认关闭，需显式授权）\n  shelf list                                                                列出暂存架条目\n  shelf add [--file p] [--text t] [--link u]                                加入常规文件、文本或 http(s) 链接\n  shelf remove <id>                                                         移除暂存架条目\n  shelf clear                                                               清空暂存架（默认关闭，需显式授权）",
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
