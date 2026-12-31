import Darwin
import Foundation

/// 控制面协议版本号。宿主、CLI 与 MCP 严格校验一致。
public let CONTROL_PROTOCOL_VERSION = 8

/// 内置控制面插件与复合命令授权的唯一真源，避免宿主、MCP 与设置页各自硬编码规则。
public enum BuiltInPluginIDs {
    public static let ports = "com.canopydeck.plugin.ports"
    public static let portsPanel = "com.canopydeck.plugin.ports.panel"
    public static let services = "com.canopydeck.plugin.services"
    public static let servicesPanel = "com.canopydeck.plugin.services.panel"
    public static let clipboard = "com.canopydeck.plugin.clipboard"
    public static let clipboardPanel = "com.canopydeck.plugin.clipboard.panel"
    public static let shelf = "com.canopydeck.plugin.airdrop"
    public static let openInTerminal = "com.canopydeck.plugin.openinterminal"
}

public enum AssistantCommandPolicy {
    public static let portsRefresh = "com.canopydeck.plugin.ports.refresh"
    public static let portsStop = "com.canopydeck.plugin.ports.stop"
    public static let portsKill = "com.canopydeck.plugin.ports.kill"
    public static let servicesRefresh = "com.canopydeck.plugin.services.refresh"
    public static let servicesEnsure = "com.canopydeck.plugin.services.ensure"
    public static let servicesRestart = "com.canopydeck.plugin.services.restart"
    public static let servicesStop = "com.canopydeck.plugin.services.stop"
    public static let servicesKill = "com.canopydeck.plugin.services.kill"
    public static let servicesLogs = "com.canopydeck.plugin.services.logs"
    public static let servicesExitDismiss = "com.canopydeck.plugin.services.exit-dismiss"
    public static let servicesOpen = "com.canopydeck.plugin.services.open"
    public static let clipboardList = "com.canopydeck.plugin.clipboard.assistant-list"
    public static let clipboardGet = "com.canopydeck.plugin.clipboard.assistant-get"
    public static let clipboardPin = "com.canopydeck.plugin.clipboard.assistant-pin"
    public static let clipboardDelete = "com.canopydeck.plugin.clipboard.assistant-delete"
    public static let clipboardRestore = "com.canopydeck.plugin.clipboard.assistant-restore"
    public static let shelfList = "com.canopydeck.plugin.airdrop.assistant-list"
    public static let shelfAdd = "com.canopydeck.plugin.airdrop.assistant-add"
    public static let shelfRemove = "com.canopydeck.plugin.airdrop.assistant-remove"
    public static let shelfClear = "com.canopydeck.plugin.airdrop.assistant-clear"
    public static let openInTerminal = "com.canopydeck.plugin.openinterminal.openInTerminal"
    public static let openInEditor = "com.canopydeck.plugin.openinterminal.openInEditor"

    public static let typedServiceCommands: Set<String> = [
        servicesEnsure,
        servicesRestart,
        servicesStop,
        servicesKill,
        servicesLogs,
        servicesExitDismiss
    ]

    public static let typedClipboardCommands: Set<String> = [
        clipboardList,
        clipboardGet,
        clipboardPin,
        clipboardDelete,
        clipboardRestore
    ]

    public static let typedShelfCommands: Set<String> = [
        shelfList,
        shelfAdd,
        shelfRemove,
        shelfClear
    ]

    /// 复合命令需同时满足全部前置授权，防止关闭 `stop` 或 `ensure` 后经 `restart` 绕过。
    public static func prerequisiteCommandIDs(for commandID: String) -> [String] {
        if commandID == servicesRestart {
            return [servicesStop, servicesEnsure]
        }
        return []
    }

    public static func requiredCommandIDs(for commandID: String) -> [String] {
        [commandID] + prerequisiteCommandIDs(for: commandID)
    }
}

/// 控制面单帧字节上限，与工具管道保持一致。
public let CONTROL_MAX_FRAME_BYTES = ToolFraming.maxFrameBytes

/// 服务端读取客户端请求超时（秒）。防止空连接占用工作线程。
public let CONTROL_SERVER_READ_TIMEOUT_SECONDS = 5

/// 服务端回写响应超时（秒）。
public let CONTROL_SERVER_WRITE_TIMEOUT_SECONDS = 10

/// 客户端等待服务端响应超时（秒）。留足空间给访达授权弹窗等耗时命令。
public let CONTROL_CLIENT_READ_TIMEOUT_SECONDS = 30

/// 本地控制面套接字权限：仅限当前用户读写。
public let CONTROL_SOCKET_FILE_MODE: mode_t = 0o600

/// 本地控制面请求操作。CLI 与 MCP 均与本枚举 1:1 对齐。
public enum ControlOperation: Codable, Sendable, Equatable {
    case ping
    case listPlugins
    case listCommands
    case callCommand(commandID: String, paths: [String]?)
    case readStatus(includeAlertsOnly: Bool)
    case readLogs(limit: Int?)
    case listPorts(loopbackOnly: Bool)
    case stopPort(pid: Int32, port: Int, force: Bool, expectedStartTimeSec: UInt64? = nil, expectedStartTimeUsec: UInt64? = nil)
    case listServices
    case listProjects(query: String?)
    case ensureService(project: String, script: String, source: ServiceStarter)
    case restartService(serviceID: String)
    case stopService(serviceID: String, force: Bool)
    case readServiceLogs(serviceID: String, lines: Int?, grep: String? = nil, sinceOffset: UInt64? = nil, sinceToken: String? = nil)
    case listServiceExits
    case dismissServiceExit(serviceID: String)
    case listClipboard(query: String?, category: String?, limit: Int?)
    case getClipboardItem(id: String)
    case pinClipboardItem(id: String, pinned: Bool)
    case deleteClipboardItem(id: String)
    case restoreClipboardItem(id: String)
    case listShelf
    case addShelfItems(files: [String]?, texts: [String]?, links: [String]?)
    case removeShelfItem(id: String)
    case clearShelf
}

/// 控制面请求信封。
public struct ControlRequest: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var id: String
    public var op: ControlOperation

    public init(
        protocolVersion: Int = CONTROL_PROTOCOL_VERSION,
        id: String = UUID().uuidString,
        op: ControlOperation
    ) {
        self.protocolVersion = protocolVersion
        self.id = id
        self.op = op
    }
}

/// 稳定错误码，供 CLI 退出码与 MCP `isError` 判定使用。
public enum ControlErrorCode: String, Codable, Sendable, Equatable {
    case invalidRequest = "invalid_request"
    case protocolMismatch = "protocol_mismatch"
    case notRunning = "not_running"
    case transportError = "transport_error"
    case commandNotFound = "command_not_found"
    case commandNotAllowed = "command_not_allowed"
    case commandFailed = "command_failed"
}

public struct ControlError: Codable, Sendable, Equatable {
    public var code: ControlErrorCode
    public var message: String

    public init(code: ControlErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

public struct ControlPingInfo: Codable, Sendable, Equatable {
    public var appVersion: String
    public var protocolVersion: Int
    public var pluginCount: Int
    public var openCommandCount: Int

    public init(appVersion: String, protocolVersion: Int, pluginCount: Int, openCommandCount: Int) {
        self.appVersion = appVersion
        self.protocolVersion = protocolVersion
        self.pluginCount = pluginCount
        self.openCommandCount = openCommandCount
    }
}

public enum ControlPluginGroup: String, Codable, Sendable, Equatable {
    case tool
    case service
    case viewport
}

public struct ControlPluginSummary: Codable, Sendable, Equatable {
    public var id: String
    public var displayName: String
    public var group: ControlPluginGroup
    public var enabled: Bool
    public var dependenciesMet: Bool

    public init(
        id: String,
        displayName: String,
        group: ControlPluginGroup,
        enabled: Bool,
        dependenciesMet: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.group = group
        self.enabled = enabled
        self.dependenciesMet = dependenciesMet
    }
}

public struct ControlCommandSummary: Codable, Sendable, Equatable {
    public var id: String
    public var ownerID: String
    public var ownerName: String
    public var title: String
    public var needsFinderTargets: Bool
    public var showsPage: Bool
    public var finderPathUse: FinderPathUse?
    public var shortcut: String?

    public init(
        id: String,
        ownerID: String,
        ownerName: String,
        title: String,
        needsFinderTargets: Bool,
        showsPage: Bool,
        finderPathUse: FinderPathUse?,
        shortcut: String?
    ) {
        self.id = id
        self.ownerID = ownerID
        self.ownerName = ownerName
        self.title = title
        self.needsFinderTargets = needsFinderTargets
        self.showsPage = showsPage
        self.finderPathUse = finderPathUse
        self.shortcut = shortcut
    }
}

public struct ControlCommandResult: Codable, Sendable, Equatable {
    public var commandID: String
    public var title: String
    public var message: String
    public var isFailure: Bool
    public var items: [ToolListItem]

    public init(
        commandID: String,
        title: String,
        message: String,
        isFailure: Bool,
        items: [ToolListItem] = []
    ) {
        self.commandID = commandID
        self.title = title
        self.message = message
        self.isFailure = isFailure
        self.items = items
    }
}

public struct ControlRankRow: Codable, Sendable, Equatable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// 剥离曲线采样点后的紧凑图表摘要，控制 Token 开销。
public struct ControlFigureSummary: Codable, Sendable, Equatable {
    public var label: String
    public var detail: String
    public var rows: [ControlRankRow]

    public init(label: String, detail: String = "", rows: [ControlRankRow] = []) {
        self.label = label
        self.detail = detail
        self.rows = rows
    }
}

public struct ControlStatusSummary: Codable, Sendable, Equatable {
    public var id: String
    public var ownerID: String
    public var ownerName: String
    public var text: String
    public var indicator: String
    public var level: StatusLevel
    public var alertOnly: Bool
    public var detail: String
    public var readings: [ToolReading]
    public var figures: [ControlFigureSummary]

    public init(
        id: String,
        ownerID: String,
        ownerName: String,
        text: String,
        indicator: String,
        level: StatusLevel,
        alertOnly: Bool,
        detail: String,
        readings: [ToolReading] = [],
        figures: [ControlFigureSummary] = []
    ) {
        self.id = id
        self.ownerID = ownerID
        self.ownerName = ownerName
        self.text = text
        self.indicator = indicator
        self.level = level
        self.alertOnly = alertOnly
        self.detail = detail
        self.readings = readings
        self.figures = figures
    }
}

public struct ControlLogsSummary: Codable, Sendable, Equatable {
    public var totalCount: Int
    public var lines: [String]

    public init(totalCount: Int, lines: [String]) {
        self.totalCount = totalCount
        self.lines = lines
    }
}

/// 监听端口单轴语义分类（UI 与 CLI/MCP 唯一真源）。
public enum PortCategory: String, Codable, Sendable, Equatable, CaseIterable {
    case managed
    case dev
    case app
    case system

    /// 位于桌面应用 Bundle 内的主程序、Helper 与内嵌后端归为应用类；仅按最内层 `.app/Contents/` 排除 Xcode 工具链 CLI。
    public static func isDesktopAppBundlePath(_ executablePath: String) -> Bool {
        let lower = executablePath.lowercased()
        if let lastContents = lower.range(of: ".app/contents/", options: .backwards) {
            let suffix = lower[lastContents.upperBound...]
            return !suffix.hasPrefix("developer/")
        }
        return lower.contains(".app/wrapper/")
    }

    public static func classify(
        isSystemProcess: Bool,
        executablePath: String,
        managedServiceID: String?
    ) -> PortCategory {
        if let managedServiceID, !managedServiceID.isEmpty {
            return .managed
        }
        if isSystemProcess {
            return .system
        }
        if isDesktopAppBundlePath(executablePath) {
            return .app
        }
        return .dev
    }
}

/// 一条按 `(pid, port)` 合并双栈后的监听 TCP 端口记录。工具进程与控制面共用。
public struct ListeningPort: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var pid: Int32
    public var port: Int
    public var bindAddresses: [String]
    public var families: [String]
    public var isLoopback: Bool
    public var isSystemProcess: Bool
    public var processName: String
    public var executablePath: String
    public var workingDirectory: String
    public var openURL: String
    /// 进程启动时间（`PROC_PIDTBSDINFO`），用于在终止进程前核验身份防 PID 复用。
    public var startTimeSec: UInt64
    public var startTimeUsec: UInt64
    /// 若该端口归属某个 `CanopyServices` 受管开发服务，由宿主在对齐快照后回填。
    public var managedServiceID: String?
    public var managedServiceLabel: String?

    /// 按 `managedServiceID > isSystemProcess > .app/Contents/ > dev` 单轴派生分类。
    public var category: PortCategory {
        PortCategory.classify(
            isSystemProcess: isSystemProcess,
            executablePath: executablePath,
            managedServiceID: managedServiceID
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case pid
        case port
        case bindAddresses
        case families
        case isLoopback
        case isSystemProcess
        case processName
        case executablePath
        case workingDirectory
        case openURL
        case startTimeSec
        case startTimeUsec
        case managedServiceID
        case managedServiceLabel
        case category
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        pid = try container.decode(Int32.self, forKey: .pid)
        port = try container.decode(Int.self, forKey: .port)
        bindAddresses = try container.decode([String].self, forKey: .bindAddresses)
        families = try container.decode([String].self, forKey: .families)
        isLoopback = try container.decode(Bool.self, forKey: .isLoopback)
        isSystemProcess = try container.decode(Bool.self, forKey: .isSystemProcess)
        processName = try container.decode(String.self, forKey: .processName)
        executablePath = try container.decode(String.self, forKey: .executablePath)
        workingDirectory = try container.decode(String.self, forKey: .workingDirectory)
        openURL = try container.decode(String.self, forKey: .openURL)
        startTimeSec = try container.decode(UInt64.self, forKey: .startTimeSec)
        startTimeUsec = try container.decode(UInt64.self, forKey: .startTimeUsec)
        managedServiceID = try container.decodeIfPresent(String.self, forKey: .managedServiceID)
        managedServiceLabel = try container.decodeIfPresent(String.self, forKey: .managedServiceLabel)
        // category 为严格派生值，解码时忽略冗余字段以防止载荷与真实属性失配。
        _ = try container.decodeIfPresent(PortCategory.self, forKey: .category)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(pid, forKey: .pid)
        try container.encode(port, forKey: .port)
        try container.encode(bindAddresses, forKey: .bindAddresses)
        try container.encode(families, forKey: .families)
        try container.encode(isLoopback, forKey: .isLoopback)
        try container.encode(isSystemProcess, forKey: .isSystemProcess)
        try container.encode(processName, forKey: .processName)
        try container.encode(executablePath, forKey: .executablePath)
        try container.encode(workingDirectory, forKey: .workingDirectory)
        try container.encode(openURL, forKey: .openURL)
        try container.encode(startTimeSec, forKey: .startTimeSec)
        try container.encode(startTimeUsec, forKey: .startTimeUsec)
        try container.encodeIfPresent(managedServiceID, forKey: .managedServiceID)
        try container.encodeIfPresent(managedServiceLabel, forKey: .managedServiceLabel)
        try container.encode(category, forKey: .category)
    }

    public init(
        pid: Int32,
        port: Int,
        bindAddresses: [String],
        families: [String],
        isLoopback: Bool,
        isSystemProcess: Bool,
        processName: String,
        executablePath: String,
        workingDirectory: String,
        openURL: String,
        startTimeSec: UInt64 = 0,
        startTimeUsec: UInt64 = 0,
        managedServiceID: String? = nil,
        managedServiceLabel: String? = nil
    ) {
        self.id = "\(pid):\(port)"
        self.pid = pid
        self.port = port
        self.bindAddresses = bindAddresses
        self.families = families
        self.isLoopback = isLoopback
        self.isSystemProcess = isSystemProcess
        self.processName = processName
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.openURL = openURL
        self.startTimeSec = startTimeSec
        self.startTimeUsec = startTimeUsec
        self.managedServiceID = managedServiceID
        self.managedServiceLabel = managedServiceLabel
    }
}

/// 服务运行器/包管理器枚举（含显式登记的自定义前台命令）。
public enum PackageManagerKind: String, Codable, Sendable, Equatable {
    case bun
    case pnpm
    case yarn
    case npm
    case custom
}

/// 用户显式登记的自定义前台开发服务条目。
/// CLI / MCP 仅允许按已登记条目启停，绝不接受外部传入任意 shell 命令。
public struct CustomServiceSpec: Codable, Sendable, Equatable, Identifiable {
    public static let DEFAULT_SCRIPT = "run"
    public static let ID_PREFIX = "custom:"
    public static let MAX_CUSTOM_SERVICES = 64
    public static let MAX_NAME_LENGTH = 80
    public static let MAX_DIRECTORY_LENGTH = 1024
    public static let MAX_COMMAND_LENGTH = 1024

    public var id: String
    public var name: String
    public var workingDirectory: String
    public var command: String

    public init(id: String = UUID().uuidString.lowercased(), name: String, workingDirectory: String, command: String) {
        self.id = id
        self.name = name
        self.workingDirectory = workingDirectory
        self.command = command
    }

    public var projectID: String {
        "\(Self.ID_PREFIX)\(id)"
    }

    public func makeProjectSummary(lastUsedAt: TimeInterval = 0) -> ProjectSummary {
        ProjectSummary(
            name: name,
            packageName: nil,
            path: workingDirectory,
            packageManager: .custom,
            scripts: [Self.DEFAULT_SCRIPT],
            lastUsedAt: lastUsedAt,
            customServiceID: id
        )
    }

    public enum ValidationError: Error, Equatable, Sendable {
        case invalidID
        case duplicateID
        case emptyName
        case invalidName
        case reservedNamePrefix
        case emptyDirectory
        case relativeDirectory
        case invalidDirectory
        case emptyCommand
        case invalidCommand
        case duplicateName
        case tooManyServices
    }

    /// 纯字段校验（不访问文件系统），供表单弹窗、控制层、服务端与单元测试共用。
    public static func validateFields(
        id: String? = nil,
        name rawName: String,
        workingDirectory rawDir: String,
        command rawCommand: String,
        existing: [CustomServiceSpec] = []
    ) -> Result<CustomServiceSpec, ValidationError> {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .failure(.emptyName) }
        guard name.count <= MAX_NAME_LENGTH,
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return .failure(.invalidName)
        }
        guard !name.lowercased().hasPrefix(ID_PREFIX) else {
            return .failure(.reservedNamePrefix)
        }

        let dir: String
        switch validateDirectoryText(rawDir) {
        case .success(let validDir):
            dir = validDir
        case .failure(let error):
            return .failure(error)
        }

        let command = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return .failure(.emptyCommand) }
        guard command.count <= MAX_COMMAND_LENGTH,
              !command.unicodeScalars.contains(where: { scalar in
                  scalar.value == 0x7F || (scalar.value < 0x20 && scalar.value != 0x09 && scalar.value != 0x0A)
              }) else {
            return .failure(.invalidCommand)
        }

        let effectiveID: String
        let isEditingExisting: Bool
        if let id {
            guard isValidID(id) else {
                return .failure(.invalidID)
            }
            effectiveID = id
            isEditingExisting = existing.contains { $0.id == id }
        } else {
            effectiveID = UUID().uuidString.lowercased()
            isEditingExisting = false
        }
        if !isEditingExisting, existing.count >= MAX_CUSTOM_SERVICES {
            return .failure(.tooManyServices)
        }
        if id == nil && existing.contains(where: { $0.id == effectiveID }) {
            return .failure(.duplicateID)
        }
        let hasDuplicate = existing.contains { item in
            item.id != effectiveID && item.name.caseInsensitiveCompare(name) == .orderedSame
        }
        guard !hasDuplicate else { return .failure(.duplicateName) }
        return .success(CustomServiceSpec(
            id: effectiveID,
            name: name,
            workingDirectory: dir,
            command: command
        ))
    }

    /// 拆分自定义服务列表为有效项与无效/重复项（供服务端与 L3 窗口共享唯一真源）。
    public static func partitionList(_ specs: [CustomServiceSpec]) -> (
        valid: [CustomServiceSpec],
        invalid: [(index: Int, spec: CustomServiceSpec)]
    ) {
        var accepted: [CustomServiceSpec] = []
        var invalid: [(index: Int, spec: CustomServiceSpec)] = []
        var seenIDs = Set<String>()
        for (index, spec) in specs.enumerated() {
            guard isValidID(spec.id), !seenIDs.contains(spec.id) else {
                invalid.append((index: index, spec: spec))
                continue
            }
            switch validateFields(
                id: spec.id,
                name: spec.name,
                workingDirectory: spec.workingDirectory,
                command: spec.command,
                existing: accepted
            ) {
            case .success(let normalized):
                seenIDs.insert(normalized.id)
                accepted.append(normalized)
            case .failure:
                invalid.append((index: index, spec: spec))
            }
        }
        return (accepted, invalid)
    }

    /// 校验并按 `id` 去重自定义服务列表（服务端与测试共用）。
    public static func sanitizeList(_ specs: [CustomServiceSpec]) -> (valid: [CustomServiceSpec], rejectedCount: Int) {
        let partitioned = partitionList(specs)
        return (partitioned.valid, partitioned.invalid.count)
    }

    /// 检查目录文本是否满足绝对路径、非根目录、无控制字符与 UTF-8 字节长度约束。
    public static func validateDirectoryText(_ rawDir: String) -> Result<String, ValidationError> {
        let dir = rawDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty else { return .failure(.emptyDirectory) }
        guard dir.utf8.count <= MAX_DIRECTORY_LENGTH,
              !dir.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return .failure(.invalidDirectory)
        }
        guard dir.hasPrefix("/") else { return .failure(.relativeDirectory) }
        guard dir != "/" else { return .failure(.invalidDirectory) }
        return .success(dir)
    }

    /// 严格校验 ID，禁止前后空白与非 ASCII 安全字符（与 `ServiceSupervisor.isValidServiceID` 口径一致）。
    public static func isValidID(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= 64 else { return false }
        return raw.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

/// 受管服务启动来源，用于 UI 展示低调 `AI` 标记。
public enum ServiceStarter: String, Codable, Sendable, Equatable {
    case user
    case ai
}

/// 自动发现的项目（含 workspace 子包）或用户显式登记的自定义开发服务条目。
public struct ProjectSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// `package.json` 中的原始 `name` 字段，供按旧包名或 monorepo 作用域包名检索与消歧。
    public var packageName: String?
    public var path: String
    public var packageManager: PackageManagerKind
    public var scripts: [String]
    public var lastUsedAt: TimeInterval
    /// 若为自定义命令服务，记录稳定 `CustomServiceSpec.id` 以防同目录撞键。
    public var customServiceID: String?

    public init(
        name: String,
        packageName: String? = nil,
        path: String,
        packageManager: PackageManagerKind,
        scripts: [String],
        lastUsedAt: TimeInterval = 0,
        customServiceID: String? = nil
    ) {
        self.id = customServiceID.map { "\(CustomServiceSpec.ID_PREFIX)\($0)" } ?? path
        self.name = name
        self.packageName = packageName
        self.path = path
        self.packageManager = packageManager
        self.scripts = scripts
        self.lastUsedAt = lastUsedAt
        self.customServiceID = customServiceID
    }

    /// 按显示名（目录名或自定义服务名）、原始包名（`package.json` `name`）、完整路径、脚本名或运行器名执行大小写不敏感检索。
    public func matches(query rawQuery: String) -> Bool {
        let needle = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return true }
        return name.lowercased().contains(needle)
            || (packageName?.lowercased().contains(needle) ?? false)
            || path.lowercased().contains(needle)
            || packageManager.rawValue.lowercased().contains(needle)
            || scripts.contains { $0.lowercased().contains(needle) }
    }
}

/// 一个由 `CanopyServices` 托管的运行中开发服务实例。
public struct ManagedService: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var projectName: String
    public var projectPath: String
    public var script: String
    public var packageManager: PackageManagerKind
    public var pid: Int32
    public var pgid: Int32
    public var startTimeSec: UInt64
    public var startTimeUsec: UInt64
    public var startedBy: ServiceStarter
    public var startedAt: TimeInterval
    public var ports: [ListeningPort]
    public var openURL: String?
    public var logPath: String
    public var isRunning: Bool
    /// 仅在启动后端口观察窗内为 `true`；无端口但存活的服务应展示「运行中」而非永久「启动中」。
    public var isStarting: Bool
    /// 若来自 `CustomServiceSpec`，记录稳定条目 ID 以避免与同目录其他服务混组。
    public var customServiceID: String?

    /// 与 `ProjectSummary.id` 对齐的分组键。
    public var projectGroupKey: String {
        customServiceID.map { "\(CustomServiceSpec.ID_PREFIX)\($0)" } ?? projectPath
    }

    public init(
        id: String,
        projectName: String,
        projectPath: String,
        script: String,
        packageManager: PackageManagerKind,
        pid: Int32,
        pgid: Int32,
        startTimeSec: UInt64,
        startTimeUsec: UInt64,
        startedBy: ServiceStarter,
        startedAt: TimeInterval,
        ports: [ListeningPort] = [],
        openURL: String? = nil,
        logPath: String,
        isRunning: Bool = true,
        isStarting: Bool = false,
        customServiceID: String? = nil
    ) {
        self.id = id
        self.projectName = projectName
        self.projectPath = projectPath
        self.script = script
        self.packageManager = packageManager
        self.pid = pid
        self.pgid = pgid
        self.startTimeSec = startTimeSec
        self.startTimeUsec = startTimeUsec
        self.startedBy = startedBy
        self.startedAt = startedAt
        self.ports = ports
        self.openURL = openURL
        self.logPath = logPath
        self.isRunning = isRunning
        self.isStarting = isStarting
        self.customServiceID = customServiceID
    }
}

/// `ensureService` 的幂等返回：复用已有实例时 `reused == true`；快速完成的一次性任务会填入 `completedExit` 且 `service.isRunning == false`。
public struct ServiceEnsureResult: Codable, Sendable, Equatable {
    public var service: ManagedService
    public var reused: Bool
    public var logTail: [String]
    public var completedExit: ExitedServiceRecord?

    public init(
        service: ManagedService,
        reused: Bool,
        logTail: [String] = [],
        completedExit: ExitedServiceRecord? = nil
    ) {
        self.service = service
        self.reused = reused
        self.logTail = logTail
        self.completedExit = completedExit
    }
}

/// 服务/任务退出原因分类：
/// - `completed`：一次性任务（打包、检查与测试等）自然以退出码 0 结束。
/// - `exitedNonZero` / `signaled` / `exitedUnknown`：非主动停止的异常退出。
public enum ServiceExitReason: String, Codable, Sendable, Equatable {
    case completed
    case exitedNonZero
    case signaled
    case exitedUnknown

    public var isFailure: Bool {
        self != .completed
    }
}

/// 一条服务或一次性任务的退出记录（含异常退出与自然完成，按 `serviceID` 去重，各自保留最近若干条）。
public struct ExitedServiceRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { serviceID }
    public var serviceID: String
    public var projectName: String
    public var projectPath: String
    public var script: String
    public var packageManager: PackageManagerKind
    public var startedBy: ServiceStarter
    public var startedAt: TimeInterval
    public var exitedAt: TimeInterval
    public var exitCode: Int32?
    public var signal: Int32?
    public var exitReason: ServiceExitReason
    public var logPath: String
    public var errorTail: [String]
    public var customServiceID: String?

    public var projectGroupKey: String {
        customServiceID.map { "\(CustomServiceSpec.ID_PREFIX)\($0)" } ?? projectPath
    }

    public var durationSeconds: Int {
        guard startedAt.isFinite, exitedAt.isFinite else { return 0 }
        let delta = (exitedAt - startedAt).rounded()
        guard delta > 0 else { return 0 }
        return delta >= Double(Int.max) ? Int.max : Int(delta)
    }

    public init(
        serviceID: String,
        projectName: String,
        projectPath: String,
        script: String,
        packageManager: PackageManagerKind,
        startedBy: ServiceStarter,
        startedAt: TimeInterval,
        exitedAt: TimeInterval,
        exitCode: Int32? = nil,
        signal: Int32? = nil,
        exitReason: ServiceExitReason,
        logPath: String,
        errorTail: [String] = [],
        customServiceID: String? = nil
    ) {
        self.serviceID = serviceID
        self.projectName = projectName
        self.projectPath = projectPath
        self.script = script
        self.packageManager = packageManager
        self.startedBy = startedBy
        self.startedAt = startedAt
        self.exitedAt = exitedAt
        self.exitCode = exitCode
        self.signal = signal
        self.exitReason = exitReason
        self.logPath = logPath
        self.errorTail = errorTail
        self.customServiceID = customServiceID
    }
}

/// 受管服务日志尾读取结果（含增量字节偏移、文件代号令牌与轮转/截断重置标记）。
public struct ServiceLogTail: Codable, Sendable, Equatable {
    public var serviceID: String
    public var logPath: String
    public var lines: [String]
    public var nextOffset: UInt64
    public var didReset: Bool
    public var fileToken: String?

    public init(
        serviceID: String,
        logPath: String,
        lines: [String],
        nextOffset: UInt64 = 0,
        didReset: Bool = false,
        fileToken: String? = nil
    ) {
        self.serviceID = serviceID
        self.logPath = logPath
        self.lines = lines
        self.nextOffset = nextOffset
        self.didReset = didReset
        self.fileToken = fileToken
    }

    private enum CodingKeys: String, CodingKey {
        case serviceID
        case logPath
        case lines
        case nextOffset
        case didReset
        case fileToken
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serviceID = try container.decode(String.self, forKey: .serviceID)
        logPath = try container.decode(String.self, forKey: .logPath)
        lines = try container.decode([String].self, forKey: .lines)
        nextOffset = try container.decodeIfPresent(UInt64.self, forKey: .nextOffset) ?? 0
        didReset = try container.decodeIfPresent(Bool.self, forKey: .didReset) ?? false
        fileToken = try container.decodeIfPresent(String.self, forKey: .fileToken)
    }
}

/// `CanopyServices` 向宿主推送的完整服务、项目与退出记录快照。
public struct ServicesSnapshot: Codable, Sendable, Equatable {
    public var scanDirectories: [String]
    public var projects: [ProjectSummary]
    public var services: [ManagedService]
    public var recentExits: [ExitedServiceRecord]

    public init(
        scanDirectories: [String] = [],
        projects: [ProjectSummary] = [],
        services: [ManagedService] = [],
        recentExits: [ExitedServiceRecord] = []
    ) {
        self.scanDirectories = scanDirectories
        self.projects = projects
        self.services = services
        self.recentExits = recentExits
    }

    private enum CodingKeys: String, CodingKey {
        case scanDirectories
        case projects
        case services
        case recentExits
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scanDirectories = try container.decodeIfPresent([String].self, forKey: .scanDirectories) ?? []
        projects = try container.decodeIfPresent([ProjectSummary].self, forKey: .projects) ?? []
        services = try container.decodeIfPresent([ManagedService].self, forKey: .services) ?? []
        recentExits = try container.decodeIfPresent([ExitedServiceRecord].self, forKey: .recentExits) ?? []
    }
}

/// 剪贴板与暂存架控制面共享上限常量，防止单帧超限与上下文污染。
public enum AssistantPayloadLimits {
    public static let DEFAULT_CLIPBOARD_LIST_LIMIT = 20
    public static let MAX_CLIPBOARD_LIST_LIMIT = 100
    public static let MAX_CLIPBOARD_QUERY_BYTES = 4_096
    public static let MAX_CLIPBOARD_PREVIEW_BYTES = 512
    public static let MAX_CLIPBOARD_DETAIL_BYTES = 65_536
    public static let MAX_CLIPBOARD_LIST_BYTES = 512_000
    public static let MAX_CLIPBOARD_FILE_PATHS = 200
    public static let MAX_SHELF_PREVIEW_BYTES = 512
    public static let MAX_SHELF_TEXT_BYTES = 32_000
    public static let MAX_SHELF_LINK_BYTES = 4_096
    public static let MAX_SHELF_PATH_BYTES = 1_024
    public static let MAX_SHELF_BATCH_ITEMS = 50
    public static let MAX_SHELF_ITEMS_FILE_BYTES = 4_194_304

    /// 按完整字形簇（`Character`）与 UTF-8 字节预算安全截断文本，避免劈开多字节字符或 ZWJ emoji。
    public static func truncateUTF8(_ text: String, maxBytes: Int) -> (text: String, truncated: Bool) {
        guard maxBytes > 0 else { return ("", !text.isEmpty) }
        if text.utf8.count <= maxBytes {
            return (text, false)
        }
        var used = 0
        var end = text.startIndex
        for character in text {
            let step = character.utf8.count
            if used + step > maxBytes { break }
            used += step
            end = text.index(after: end)
        }
        return (String(text[..<end]), true)
    }
}

/// 剪贴板列表摘要（不含原文与图片字节，降低敏感内容意外暴露与上下文开销）。
public struct ClipboardItemSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: String
    public var category: String
    public var preview: String
    public var pinned: Bool
    public var createdAt: TimeInterval
    public var charCount: Int
    public var fileCount: Int
    public var hasImage: Bool

    public init(
        id: String,
        kind: String,
        category: String,
        preview: String,
        pinned: Bool,
        createdAt: TimeInterval,
        charCount: Int = 0,
        fileCount: Int = 0,
        hasImage: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.category = category
        self.preview = preview
        self.pinned = pinned
        self.createdAt = createdAt
        self.charCount = charCount
        self.fileCount = fileCount
        self.hasImage = hasImage
    }
}

/// 按 ID 显式读取的剪贴板单条详情。
public struct ClipboardItemDetail: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: String
    public var category: String
    public var preview: String
    public var body: String
    public var truncated: Bool
    public var pinned: Bool
    public var createdAt: TimeInterval
    public var filePaths: [String]
    public var imagePath: String?

    public init(
        id: String,
        kind: String,
        category: String,
        preview: String,
        body: String,
        truncated: Bool = false,
        pinned: Bool,
        createdAt: TimeInterval,
        filePaths: [String] = [],
        imagePath: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.category = category
        self.preview = preview
        self.body = body
        self.truncated = truncated
        self.pinned = pinned
        self.createdAt = createdAt
        self.filePaths = filePaths
        self.imagePath = imagePath
    }
}

/// 暂存架条目摘要（不携带安全书签二进制数据）。
public struct ShelfItemSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var type: String
    public var temporary: Bool
    public var preview: String
    public var path: String?
    public var url: String?

    public init(
        id: String,
        name: String,
        type: String,
        temporary: Bool = false,
        preview: String,
        path: String? = nil,
        url: String? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.temporary = temporary
        self.preview = preview
        self.path = path
        self.url = url
    }
}

public struct ShelfMutationResult: Codable, Sendable, Equatable {
    public var addedCount: Int
    public var skippedCount: Int
    public var removedCount: Int
    public var rejectedReasons: [String]
    public var items: [ShelfItemSummary]

    public init(
        addedCount: Int = 0,
        skippedCount: Int = 0,
        removedCount: Int = 0,
        rejectedReasons: [String] = [],
        items: [ShelfItemSummary] = []
    ) {
        self.addedCount = addedCount
        self.skippedCount = skippedCount
        self.removedCount = removedCount
        self.rejectedReasons = rejectedReasons
        self.items = items
    }
}

public enum ControlPayload: Codable, Sendable, Equatable {
    case ping(ControlPingInfo)
    case plugins([ControlPluginSummary])
    case commands([ControlCommandSummary])
    case commandResult(ControlCommandResult)
    case status([ControlStatusSummary])
    case logs(ControlLogsSummary)
    case ports([ListeningPort])
    case services([ManagedService])
    case projects([ProjectSummary])
    case serviceEnsure(ServiceEnsureResult)
    case serviceLogs(ServiceLogTail)
    case serviceExits([ExitedServiceRecord])
    case clipboardItems([ClipboardItemSummary])
    case clipboardItem(ClipboardItemDetail)
    case shelfItems([ShelfItemSummary])
    case shelfMutation(ShelfMutationResult)

    private enum CodingKeys: String, CodingKey {
        case ping
        case plugins
        case commands
        case commandResult
        case status
        case logs
        case ports
        case services
        case projects
        case serviceEnsure
        case serviceLogs
        case serviceExits
        case clipboardItems
        case clipboardItem
        case shelfItems
        case shelfMutation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.allKeys.count == 1, let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "ControlPayload must contain exactly one key")
            )
        }
        switch key {
        case .ping:
            self = .ping(try container.decode(ControlPingInfo.self, forKey: .ping))
        case .plugins:
            self = .plugins(try container.decode([ControlPluginSummary].self, forKey: .plugins))
        case .commands:
            self = .commands(try container.decode([ControlCommandSummary].self, forKey: .commands))
        case .commandResult:
            self = .commandResult(try container.decode(ControlCommandResult.self, forKey: .commandResult))
        case .status:
            self = .status(try container.decode([ControlStatusSummary].self, forKey: .status))
        case .logs:
            self = .logs(try container.decode(ControlLogsSummary.self, forKey: .logs))
        case .ports:
            self = .ports(try container.decode([ListeningPort].self, forKey: .ports))
        case .services:
            self = .services(try container.decode([ManagedService].self, forKey: .services))
        case .projects:
            self = .projects(try container.decode([ProjectSummary].self, forKey: .projects))
        case .serviceEnsure:
            self = .serviceEnsure(try container.decode(ServiceEnsureResult.self, forKey: .serviceEnsure))
        case .serviceLogs:
            self = .serviceLogs(try container.decode(ServiceLogTail.self, forKey: .serviceLogs))
        case .serviceExits:
            self = .serviceExits(try container.decode([ExitedServiceRecord].self, forKey: .serviceExits))
        case .clipboardItems:
            self = .clipboardItems(try container.decode([ClipboardItemSummary].self, forKey: .clipboardItems))
        case .clipboardItem:
            self = .clipboardItem(try container.decode(ClipboardItemDetail.self, forKey: .clipboardItem))
        case .shelfItems:
            self = .shelfItems(try container.decode([ShelfItemSummary].self, forKey: .shelfItems))
        case .shelfMutation:
            self = .shelfMutation(try container.decode(ShelfMutationResult.self, forKey: .shelfMutation))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .ping(let value):
            try container.encode(value, forKey: .ping)
        case .plugins(let value):
            try container.encode(value, forKey: .plugins)
        case .commands(let value):
            try container.encode(value, forKey: .commands)
        case .commandResult(let value):
            try container.encode(value, forKey: .commandResult)
        case .status(let value):
            try container.encode(value, forKey: .status)
        case .logs(let value):
            try container.encode(value, forKey: .logs)
        case .ports(let value):
            try container.encode(value, forKey: .ports)
        case .services(let value):
            try container.encode(value, forKey: .services)
        case .projects(let value):
            try container.encode(value, forKey: .projects)
        case .serviceEnsure(let value):
            try container.encode(value, forKey: .serviceEnsure)
        case .serviceLogs(let value):
            try container.encode(value, forKey: .serviceLogs)
        case .serviceExits(let value):
            try container.encode(value, forKey: .serviceExits)
        case .clipboardItems(let value):
            try container.encode(value, forKey: .clipboardItems)
        case .clipboardItem(let value):
            try container.encode(value, forKey: .clipboardItem)
        case .shelfItems(let value):
            try container.encode(value, forKey: .shelfItems)
        case .shelfMutation(let value):
            try container.encode(value, forKey: .shelfMutation)
        }
    }
}

/// 控制面响应信封。
public struct ControlResponse: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var id: String
    public var ok: Bool
    public var payload: ControlPayload?
    public var error: ControlError?

    public init(
        protocolVersion: Int = CONTROL_PROTOCOL_VERSION,
        id: String,
        ok: Bool,
        payload: ControlPayload? = nil,
        error: ControlError? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.id = id
        self.ok = ok
        self.payload = payload
        self.error = error
    }

    public static func success(id: String, payload: ControlPayload) -> ControlResponse {
        ControlResponse(id: id, ok: true, payload: payload, error: nil)
    }

    public static func failure(
        id: String,
        code: ControlErrorCode,
        message: String,
        payload: ControlPayload? = nil
    ) -> ControlResponse {
        ControlResponse(id: id, ok: false, payload: payload, error: ControlError(code: code, message: message))
    }
}

public enum ControlTransportError: Error, LocalizedError, Sendable {
    case socketPathTooLong(path: String)
    case systemCallFailed(operation: String, code: Int32)
    case invalidFrame(String)

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "socket path exceeds sun_path limit: \(path)"
        case .systemCallFailed(let operation, let code):
            return "\(operation) failed: \(String(cString: strerror(code))) (errno \(code))"
        case .invalidFrame(let reason):
            return "invalid control frame: \(reason)"
        }
    }
}

/// POSIX Unix Domain Socket 上的长度前缀 JSON 帧收发。
public enum ControlFraming {
    public static func disableSigPipe(on fd: Int32) {
        var value: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &value, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func setTimeout(fd: Int32, option: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    public static func writeJSON<T: Encodable>(_ value: T, to fd: Int32) throws {
        let packet = try ToolFraming.encodePacket(value, maxBytes: CONTROL_MAX_FRAME_BYTES)
        try writeAll(packet, to: fd)
    }

    public static func readFrame(from fd: Int32) throws -> Data {
        let header = try readExact(from: fd, count: MemoryLayout<UInt32>.size)
        let length = try ToolFraming.decodeLengthPrefix(header, maxBytes: CONTROL_MAX_FRAME_BYTES)
        return try readExact(from: fd, count: length)
    }

    public static func readJSON<T: Decodable>(_ type: T.Type, from fd: Int32) throws -> T {
        let body = try readFrame(from: fd)
        return try JSONDecoder().decode(type, from: body)
    }

    public static func makeSocketAddress(path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            throw ControlTransportError.socketPathTooLong(path: path)
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            path.withCString { source in
                _ = strncpy(
                    UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: CChar.self),
                    source,
                    capacity - 1
                )
            }
        }
        return address
    }

    private static func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let result = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if result < 0 {
                    if errno == EINTR { continue }
                    throw ControlTransportError.systemCallFailed(operation: "write", code: errno)
                }
                if result == 0 {
                    throw ControlTransportError.invalidFrame("short write returned 0 bytes")
                }
                written += result
            }
        }
    }

    private static func readExact(from fd: Int32, count: Int) throws -> Data {
        var buffer = Data(count: count)
        var offset = 0
        try buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            while offset < count {
                let result = Darwin.read(fd, base.advanced(by: offset), count - offset)
                if result < 0 {
                    if errno == EINTR { continue }
                    throw ControlTransportError.systemCallFailed(operation: "read", code: errno)
                }
                if result == 0 {
                    throw ControlTransportError.invalidFrame("unexpected EOF at \(offset)/\(count)")
                }
                offset += result
            }
        }
        return buffer
    }
}

/// CLI 与 MCP 共用的本地控制面客户端。
public enum ControlClient {
    public static func send(
        _ op: ControlOperation,
        socketURL: URL = CanopySupportPaths.controlSocketFile(),
        id: String = UUID().uuidString,
        readTimeoutSeconds: Int = CONTROL_CLIENT_READ_TIMEOUT_SECONDS
    ) -> ControlResponse {
        let path = socketURL.path
        var address: sockaddr_un
        do {
            address = try ControlFraming.makeSocketAddress(path: path)
        } catch {
            return .failure(id: id, code: .transportError, message: error.localizedDescription)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return .failure(
                id: id,
                code: .transportError,
                message: ControlTransportError.systemCallFailed(operation: "socket", code: errno).localizedDescription
            )
        }
        defer { close(fd) }

        ControlFraming.disableSigPipe(on: fd)
        ControlFraming.setTimeout(fd: fd, option: SO_SNDTIMEO, seconds: CONTROL_SERVER_WRITE_TIMEOUT_SECONDS)
        ControlFraming.setTimeout(fd: fd, option: SO_RCVTIMEO, seconds: readTimeoutSeconds)

        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            let err = errno
            if err == ENOENT || err == ECONNREFUSED {
                return .failure(id: id, code: .notRunning, message: "CanopyDeck is not running")
            }
            return .failure(
                id: id,
                code: .transportError,
                message: ControlTransportError.systemCallFailed(operation: "connect", code: err).localizedDescription
            )
        }

        let request = ControlRequest(id: id, op: op)
        do {
            try ControlFraming.writeJSON(request, to: fd)
            let raw = try ControlFraming.readFrame(from: fd)
            return Self.decodeResponseCheckingProtocol(raw, requestID: id)
        } catch {
            return .failure(id: id, code: .transportError, message: error.localizedDescription)
        }
    }

    /// 先轻量校验 `protocolVersion`，再解码完整载荷，避免跨版本返回报成传输错误。
    public static func decodeResponseCheckingProtocol(_ data: Data, requestID: String) -> ControlResponse {
        struct VersionHeader: Decodable {
            let protocolVersion: Int
        }
        do {
            let header = try JSONDecoder().decode(VersionHeader.self, from: data)
            guard header.protocolVersion == CONTROL_PROTOCOL_VERSION else {
                return .failure(
                    id: requestID,
                    code: .protocolMismatch,
                    message: "expected protocol \(CONTROL_PROTOCOL_VERSION), got \(header.protocolVersion); restart CanopyDeck or install a matching version"
                )
            }
            return try JSONDecoder().decode(ControlResponse.self, from: data)
        } catch {
            return .failure(id: requestID, code: .transportError, message: error.localizedDescription)
        }
    }

    /// 序列化为单行紧凑 JSON，适用于 CLI `--json` 与 MCP 文本响应。
    public static func encodeCompactJSON<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false,\"error\":{\"code\":\"transport_error\",\"message\":\"failed to encode JSON\"}}"
        }
        return text
    }
}
