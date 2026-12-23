import Darwin
import Foundation

/// 主流 AI Agent 标识：覆盖通用 Agent Skills 规范及本机主流编码助手。
public enum AssistantAgentID: String, CaseIterable, Identifiable, Sendable {
    case universal
    case claude
    case codex
    case cursor
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .universal: return String(localized: "通用 Agent Skills", bundle: .module)
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        case .cursor: return "Cursor"
        case .gemini: return "Gemini CLI"
        }
    }
}

public enum AssistantSkillStatus: Equatable, Sendable {
    case unavailable
    case notInstalled
    case installed
    case dangling
    case conflict
    case appTranslocated
}

public enum AssistantMCPStatus: Equatable, Sendable {
    case notConfigured
    case configured
    case conflict
    case invalidConfig
    case symlinkedConfig
    case missingExecutable
    case appTranslocated
    case copyCommand
    case copyJSON
}

public enum AssistantMCPMode: Equatable, Sendable {
    case jsonConfig
    case cliCommand
    case copyJSON
}

public struct AssistantAgentSnapshot: Identifiable, Equatable, Sendable {
    public let id: AssistantAgentID
    public let displayName: String
    public let detected: Bool
    public let skillLinkURL: URL
    public let skillStatus: AssistantSkillStatus
    public let mcpMode: AssistantMCPMode
    public let mcpConfigURL: URL?
    public let mcpStatus: AssistantMCPStatus
}

public enum AssistantIntegrationError: Error, Equatable, Sendable, LocalizedError {
    case missingBundledSkill
    case missingExecutable(path: String)
    case appTranslocated
    case symlinkedConfig(path: String)
    case conflict(path: String)
    case invalidJSONConfig(path: String)
    case ioFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .missingBundledSkill:
            return String(localized: "当前未从包含内置 SKILL.md 的应用包运行，无法安装 Skill", bundle: .module)
        case .missingExecutable(let path):
            return String(localized: "未找到随应用分发的 CanopyMCP 可执行文件：\(PathDisplay.compact(path))", bundle: .module)
        case .appTranslocated:
            return String(localized: "应用正在 App Translocation 临时目录运行，请先移入「应用程序」后再安装", bundle: .module)
        case .symlinkedConfig(let path):
            return String(localized: "配置文件是软链（如 dotfiles 托管），未自动覆盖：\(PathDisplay.compact(path))", bundle: .module)
        case .conflict(let path):
            return String(localized: "目标已存在非当前 CanopyDeck 的配置或软链（或含自定义参数），已取消操作：\(PathDisplay.compact(path))", bundle: .module)
        case .invalidJSONConfig(let path):
            return String(localized: "配置文件不是合法的 JSON 对象，已取消覆盖：\(PathDisplay.compact(path))", bundle: .module)
        case .ioFailed(let reason):
            return String(localized: "读写失败：\(reason)", bundle: .module)
        }
    }
}

/// 统一管理各 AI Agent 的 Skill 软链与安全 JSON MCP 配置（Claude/Codex 仅生成官方 CLI/TOML 片段，避免误改复杂配置文件）。
public enum AssistantAgentIntegration {
    public static let MCP_SERVER_NAME = "canopydeck"
    private static let SKILL_NAME = "canopy"
    private static let SKILL_REQUIRED_FILE = "SKILL.md"
    private static let SKILL_TARGET_SUFFIX = ".app/Contents/Resources/skills/canopy"
    private static let MAX_CONFIG_BYTES = 1_048_576
    private static let READ_BUFFER_BYTES = 8_192
    private static let TEMP_SUFFIX_LENGTH = 8
    private static let DEFAULT_FILE_MODE: mode_t = 0o600
    private static let MODE_MASK: mode_t = 0o777

    public static func snapshots(
        mcpPath: String,
        bundledSkillDir: URL? = AssistantCLILinker.resolveBundledSkillDirectory(),
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        fileManager: FileManager = .default
    ) -> [AssistantAgentSnapshot] {
        AssistantAgentID.allCases.map { agent in
            let markerURL = markerDirectory(for: agent, home: homeDirectory)
            var isDir: ObjCBool = false
            let detected = fileManager.fileExists(atPath: markerURL.path, isDirectory: &isDir) && isDir.boolValue
            let skillURL = skillLinkURL(for: agent, home: homeDirectory)
            let configURL = mcpConfigURL(for: agent, home: homeDirectory)
            let mode = mcpMode(for: agent)
            let skillStatus: AssistantSkillStatus
            if let bundledSkillDir {
                let rawSkillStatus = SafeSymlink.status(
                    sourcePath: bundledSkillDir.path,
                    linkURL: skillURL,
                    ownedTargetSuffix: SKILL_TARGET_SUFFIX,
                    fileManager: fileManager
                )
                if rawSkillStatus == .conflict || rawSkillStatus == .appTranslocated {
                    skillStatus = mapSkillStatus(rawSkillStatus)
                } else if !SafeSymlink.isValidSource(
                    bundledSkillDir.path,
                    requireExecutable: false,
                    requiredSubpath: SKILL_REQUIRED_FILE,
                    fileManager: fileManager
                ) {
                    skillStatus = .unavailable
                } else {
                    skillStatus = mapSkillStatus(rawSkillStatus)
                }
            } else {
                skillStatus = .unavailable
            }
            let mcpStatus: AssistantMCPStatus
            switch mode {
            case .jsonConfig:
                if SafeSymlink.isAppTranslocated(mcpPath) {
                    mcpStatus = .appTranslocated
                } else if !SafeSymlink.isValidSource(mcpPath, requireExecutable: true, requiredSubpath: nil, fileManager: fileManager) {
                    mcpStatus = .missingExecutable
                } else if let configURL {
                    mcpStatus = jsonMCPStatus(configURL: configURL, expectedCommand: mcpPath)
                } else {
                    mcpStatus = .copyJSON
                }
            case .cliCommand:
                if SafeSymlink.isAppTranslocated(mcpPath) {
                    mcpStatus = .appTranslocated
                } else if !SafeSymlink.isValidSource(mcpPath, requireExecutable: true, requiredSubpath: nil, fileManager: fileManager) {
                    mcpStatus = .missingExecutable
                } else {
                    mcpStatus = .copyCommand
                }
            case .copyJSON:
                if SafeSymlink.isAppTranslocated(mcpPath) {
                    mcpStatus = .appTranslocated
                } else if !SafeSymlink.isValidSource(mcpPath, requireExecutable: true, requiredSubpath: nil, fileManager: fileManager) {
                    mcpStatus = .missingExecutable
                } else {
                    mcpStatus = .copyJSON
                }
            }
            return AssistantAgentSnapshot(
                id: agent,
                displayName: agent.displayName,
                detected: detected,
                skillLinkURL: skillURL,
                skillStatus: skillStatus,
                mcpMode: mode,
                mcpConfigURL: configURL,
                mcpStatus: mcpStatus
            )
        }
    }

    public static func markerDirectory(for agent: AssistantAgentID, home: URL) -> URL {
        switch agent {
        case .universal: return home.appendingPathComponent(".agents", isDirectory: true)
        case .claude: return home.appendingPathComponent(".claude", isDirectory: true)
        case .codex: return home.appendingPathComponent(".codex", isDirectory: true)
        case .cursor: return home.appendingPathComponent(".cursor", isDirectory: true)
        case .gemini: return home.appendingPathComponent(".gemini", isDirectory: true)
        }
    }

    public static func skillLinkURL(for agent: AssistantAgentID, home: URL) -> URL {
        markerDirectory(for: agent, home: home)
            .appendingPathComponent("skills", isDirectory: true)
            .appendingPathComponent(SKILL_NAME, isDirectory: true)
    }

    public static func mcpMode(for agent: AssistantAgentID) -> AssistantMCPMode {
        switch agent {
        case .universal: return .copyJSON
        case .claude, .codex: return .cliCommand
        case .cursor, .gemini: return .jsonConfig
        }
    }

    public static func mcpConfigURL(for agent: AssistantAgentID, home: URL) -> URL? {
        switch agent {
        case .cursor:
            return home.appendingPathComponent(".cursor/mcp.json", isDirectory: false)
        case .gemini:
            return home.appendingPathComponent(".gemini/settings.json", isDirectory: false)
        case .universal, .claude, .codex:
            return nil
        }
    }

    public static func mcpAddCommand(for agent: AssistantAgentID, mcpPath: String) -> String? {
        guard let quoted = shellQuote(mcpPath) else { return nil }
        switch agent {
        case .claude:
            return "claude mcp add --scope user \(MCP_SERVER_NAME) -- \(quoted)"
        case .codex:
            return "codex mcp add \(MCP_SERVER_NAME) -- \(quoted)"
        case .universal, .cursor, .gemini:
            return nil
        }
    }

    /// 按 TOML 1.0 基本字符串规范转义反斜杠、双引号与全部控制字符（防换行伪造键值）。
    public static func codexTOMLSnippet(mcpPath: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(mcpPath.count)
        for scalar in mcpPath.unicodeScalars {
            switch scalar.value {
            case 0x08: escaped.append("\\b")
            case 0x09: escaped.append("\\t")
            case 0x0A: escaped.append("\\n")
            case 0x0C: escaped.append("\\f")
            case 0x0D: escaped.append("\\r")
            case 0x22: escaped.append("\\\"")
            case 0x5C: escaped.append("\\\\")
            case 0x00..<0x20, 0x7F:
                escaped.append(String(format: "\\u%04X", scalar.value))
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return "[mcp_servers.\(MCP_SERVER_NAME)]\ncommand = \"\(escaped)\""
    }

    public static func installSkill(
        for agent: AssistantAgentID,
        bundledSkillDir: URL? = AssistantCLILinker.resolveBundledSkillDirectory(),
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        fileManager: FileManager = .default
    ) -> Result<String, AssistantIntegrationError> {
        guard let bundledSkillDir else {
            return .failure(.missingBundledSkill)
        }
        let targetURL = skillLinkURL(for: agent, home: homeDirectory)
        switch SafeSymlink.install(
            sourcePath: bundledSkillDir.path,
            linkURL: targetURL,
            requireExecutable: false,
            ownedTargetSuffix: SKILL_TARGET_SUFFIX,
            requiredSubpath: SKILL_REQUIRED_FILE,
            fileManager: fileManager
        ) {
        case .success(.created(let path)), .success(.alreadyInstalled(let path)):
            return .success(String(localized: "已安装 Skill 至 \(PathDisplay.compact(path))", bundle: .module))
        case .success(.repairedDangling(let path)):
            return .success(String(localized: "已修复失效 Skill 软链：\(PathDisplay.compact(path))", bundle: .module))
        case .failure(.appTranslocated):
            return .failure(.appTranslocated)
        case .failure(.missingSource):
            return .failure(.missingBundledSkill)
        case .failure(.conflict(let path)):
            return .failure(.conflict(path: path))
        case .failure(.directoryCreationFailed(let reason)), .failure(.symlinkFailed(let reason)):
            return .failure(.ioFailed(reason: reason))
        }
    }

    public static func uninstallSkill(
        for agent: AssistantAgentID,
        bundledSkillDir: URL? = AssistantCLILinker.resolveBundledSkillDirectory(),
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        fileManager: FileManager = .default
    ) -> Result<String, AssistantIntegrationError> {
        guard let bundledSkillDir else {
            return .failure(.missingBundledSkill)
        }
        let targetURL = skillLinkURL(for: agent, home: homeDirectory)
        switch SafeSymlink.uninstall(
            sourcePath: bundledSkillDir.path,
            linkURL: targetURL,
            ownedTargetSuffix: SKILL_TARGET_SUFFIX,
            fileManager: fileManager
        ) {
        case .success:
            return .success(String(localized: "已卸载 \(agent.displayName) 的 Skill", bundle: .module))
        case .failure(.conflict(let path)):
            return .failure(.conflict(path: path))
        case .failure(.appTranslocated):
            return .failure(.appTranslocated)
        case .failure(.missingSource):
            return .failure(.missingBundledSkill)
        case .failure(.directoryCreationFailed(let reason)), .failure(.symlinkFailed(let reason)):
            return .failure(.ioFailed(reason: reason))
        }
    }

    public static func installJSONMCP(
        for agent: AssistantAgentID,
        mcpPath: String,
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        fileManager: FileManager = .default
    ) -> Result<String, AssistantIntegrationError> {
        guard let configURL = mcpConfigURL(for: agent, home: homeDirectory) else {
            return .failure(.ioFailed(reason: String(localized: "该 Agent 不支持直接写入 JSON MCP 配置", bundle: .module)))
        }
        if SafeSymlink.isAppTranslocated(mcpPath) {
            return .failure(.appTranslocated)
        }
        guard SafeSymlink.isValidSource(mcpPath, requireExecutable: true, requiredSubpath: nil, fileManager: fileManager) else {
            return .failure(.missingExecutable(path: mcpPath))
        }
        let canonicalMCP = SafeSymlink.canonicalPath(mcpPath)

        var root: [String: Any]
        var fileMode = DEFAULT_FILE_MODE
        var expectedFingerprint: FileFingerprint?
        switch loadJSONObject(at: configURL) {
        case .missing:
            root = [:]
        case .symlinked:
            return .failure(.symlinkedConfig(path: configURL.path))
        case .object(let existing, let mode, let fingerprint):
            root = existing
            fileMode = mode
            expectedFingerprint = fingerprint
        case .invalid:
            return .failure(.invalidJSONConfig(path: configURL.path))
        }

        var servers: [String: Any] = [:]
        if let rawServers = root["mcpServers"] {
            guard let dict = rawServers as? [String: Any] else {
                return .failure(.invalidJSONConfig(path: configURL.path))
            }
            servers = dict
        }
        if let rawExisting = servers[MCP_SERVER_NAME] {
            if isOwnedDefaultMCPEntry(rawExisting, expectedCanonicalCommand: canonicalMCP) {
                return .success(String(localized: "已配置 \(agent.displayName) MCP", bundle: .module))
            }
            return .failure(.conflict(path: configURL.path))
        }
        servers[MCP_SERVER_NAME] = ["command": canonicalMCP]
        root["mcpServers"] = servers

        switch writeJSONObjectAtomically(
            root,
            to: configURL,
            fileMode: fileMode,
            expectedFingerprint: expectedFingerprint,
            fileManager: fileManager
        ) {
        case .success:
            return .success(String(localized: "已写入 \(PathDisplay.compact(configURL.path))", bundle: .module))
        case .failure(let error):
            return .failure(error)
        }
    }

    public static func uninstallJSONMCP(
        for agent: AssistantAgentID,
        mcpPath: String,
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        fileManager: FileManager = .default
    ) -> Result<String, AssistantIntegrationError> {
        guard let configURL = mcpConfigURL(for: agent, home: homeDirectory) else {
            return .failure(.ioFailed(reason: String(localized: "该 Agent 不支持直接移除 JSON MCP 配置", bundle: .module)))
        }
        guard mcpPath.hasPrefix("/") else {
            return .failure(.missingExecutable(path: mcpPath))
        }
        if SafeSymlink.isAppTranslocated(mcpPath) {
            return .failure(.appTranslocated)
        }
        let canonicalMCP = SafeSymlink.canonicalPath(mcpPath)
        var root: [String: Any]
        var fileMode = DEFAULT_FILE_MODE
        var expectedFingerprint: FileFingerprint?
        switch loadJSONObject(at: configURL) {
        case .missing:
            return .success(String(localized: "未配置 \(agent.displayName) MCP", bundle: .module))
        case .symlinked:
            return .failure(.symlinkedConfig(path: configURL.path))
        case .object(let existing, let mode, let fingerprint):
            root = existing
            fileMode = mode
            expectedFingerprint = fingerprint
        case .invalid:
            return .failure(.invalidJSONConfig(path: configURL.path))
        }
        guard let rawServers = root["mcpServers"] else {
            return .success(String(localized: "未配置 \(agent.displayName) MCP", bundle: .module))
        }
        guard var servers = rawServers as? [String: Any] else {
            return .failure(.invalidJSONConfig(path: configURL.path))
        }
        guard let rawExisting = servers[MCP_SERVER_NAME] else {
            return .success(String(localized: "未配置 \(agent.displayName) MCP", bundle: .module))
        }
        // 若用户自定义了 args/env/disabled 等字段，视为非默认托管条目，拒绝静默删除。
        guard isOwnedDefaultMCPEntry(rawExisting, expectedCanonicalCommand: canonicalMCP) else {
            return .failure(.conflict(path: configURL.path))
        }
        servers.removeValue(forKey: MCP_SERVER_NAME)
        // 保留既有 mcpServers 容器（即使为空对象），减少对用户配置结构的非必要改写。
        root["mcpServers"] = servers
        switch writeJSONObjectAtomically(
            root,
            to: configURL,
            fileMode: fileMode,
            expectedFingerprint: expectedFingerprint,
            fileManager: fileManager
        ) {
        case .success:
            return .success(String(localized: "已从 \(PathDisplay.compact(configURL.path)) 移除 CanopyDeck MCP", bundle: .module))
        case .failure(let error):
            return .failure(error)
        }
    }

    private struct FileFingerprint: Equatable {
        let dev: dev_t
        let ino: ino_t
        let mode: mode_t
        let mtimeSec: Int
        let mtimeNsec: Int
        let ctimeSec: Int
        let ctimeNsec: Int
        let size: off_t

        init(_ statBuf: stat) {
            dev = statBuf.st_dev
            ino = statBuf.st_ino
            mode = statBuf.st_mode & MODE_MASK
            mtimeSec = statBuf.st_mtimespec.tv_sec
            mtimeNsec = statBuf.st_mtimespec.tv_nsec
            ctimeSec = statBuf.st_ctimespec.tv_sec
            ctimeNsec = statBuf.st_ctimespec.tv_nsec
            size = statBuf.st_size
        }
    }

    private enum JSONLoadResult {
        case missing
        case symlinked
        case object([String: Any], fileMode: mode_t, fingerprint: FileFingerprint)
        case invalid
    }

    private static func isOwnedDefaultMCPEntry(_ rawEntry: Any, expectedCanonicalCommand: String) -> Bool {
        guard let entry = rawEntry as? [String: Any],
              entry.keys.count == 1,
              let command = entry["command"] as? String,
              command.hasPrefix("/") else {
            return false
        }
        return SafeSymlink.canonicalPath(command) == expectedCanonicalCommand
    }

    private static func jsonMCPStatus(configURL: URL, expectedCommand: String) -> AssistantMCPStatus {
        let canonicalExpected = SafeSymlink.canonicalPath(expectedCommand)
        switch loadJSONObject(at: configURL) {
        case .missing:
            return .notConfigured
        case .symlinked:
            return .symlinkedConfig
        case .invalid:
            return .invalidConfig
        case .object(let root, _, _):
            guard let rawServers = root["mcpServers"] else { return .notConfigured }
            guard let servers = rawServers as? [String: Any] else { return .invalidConfig }
            guard let rawEntry = servers[MCP_SERVER_NAME] else { return .notConfigured }
            return isOwnedDefaultMCPEntry(rawEntry, expectedCanonicalCommand: canonicalExpected)
                ? .configured
                : .conflict
        }
    }

    private static func loadJSONObject(at url: URL) -> JSONLoadResult {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            if errno == ENOENT { return .missing }
            if errno == ELOOP { return .symlinked }
            return .invalid
        }
        defer { Darwin.close(fd) }
        var statBuf = stat()
        guard fstat(fd, &statBuf) == 0,
              (statBuf.st_mode & S_IFMT) == S_IFREG,
              statBuf.st_size >= 0,
              statBuf.st_size <= off_t(MAX_CONFIG_BYTES) else {
            return .invalid
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: READ_BUFFER_BYTES)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n < 0 {
                if errno == EINTR { continue }
                return .invalid
            }
            if n == 0 { break }
            if data.count + n > MAX_CONFIG_BYTES { return .invalid }
            data.append(contentsOf: buffer[0..<n])
        }
        let mode = (statBuf.st_mode & MODE_MASK) == 0 ? DEFAULT_FILE_MODE : (statBuf.st_mode & MODE_MASK)
        let fingerprint = FileFingerprint(statBuf)
        if data.isEmpty {
            return .object([:], fileMode: mode, fingerprint: fingerprint)
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .invalid
        }
        return .object(parsed, fileMode: mode, fingerprint: fingerprint)
    }

    private static func writeJSONObjectAtomically(
        _ object: [String: Any],
        to url: URL,
        fileMode: mode_t,
        expectedFingerprint: FileFingerprint?,
        fileManager: FileManager
    ) -> Result<Void, AssistantIntegrationError> {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else {
            return .failure(.ioFailed(reason: String(localized: "JSON 编码失败", bundle: .module)))
        }
        let parent = url.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            return .failure(.ioFailed(reason: error.localizedDescription))
        }
        let tempPath = url.path + ".\(getpid()).\(UUID().uuidString.prefix(TEMP_SUFFIX_LENGTH)).tmp"
        let fd = Darwin.open(tempPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, fileMode)
        guard fd >= 0 else {
            return .failure(.ioFailed(reason: String(cString: strerror(errno))))
        }
        let wroteAll = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                offset += n
            }
            return true
        }
        let chmodOK = (fchmod(fd, fileMode) == 0)
        let syncOK = (fsync(fd) == 0)
        let closeOK = (Darwin.close(fd) == 0)
        guard wroteAll && chmodOK && syncOK && closeOK else {
            unlink(tempPath)
            return .failure(.ioFailed(reason: String(localized: "写入临时配置文件失败", bundle: .module)))
        }
        // 替换前核对目标状态未发生并发变化（含软链/重建/外部编辑），避免丢失更新。
        var liveBuf = stat()
        let liveExists = (lstat(url.path, &liveBuf) == 0)
        if let expectedFingerprint {
            guard liveExists,
                  (liveBuf.st_mode & S_IFMT) == S_IFREG,
                  FileFingerprint(liveBuf) == expectedFingerprint else {
                unlink(tempPath)
                return .failure(.ioFailed(reason: String(localized: "配置文件在写入前已被修改，请刷新后重试", bundle: .module)))
            }
        } else if liveExists {
            unlink(tempPath)
            return .failure(.ioFailed(reason: String(localized: "配置文件已存在，请刷新后重试", bundle: .module)))
        }
        guard rename(tempPath, url.path) == 0 else {
            let err = errno
            unlink(tempPath)
            return .failure(.ioFailed(reason: String(cString: strerror(err))))
        }
        return .success(())
    }

    private static func mapSkillStatus(_ status: SafeSymlink.Status) -> AssistantSkillStatus {
        switch status {
        case .notInstalled: return .notInstalled
        case .installed: return .installed
        case .dangling: return .dangling
        case .conflict: return .conflict
        case .missingSource: return .unavailable
        case .appTranslocated: return .appTranslocated
        }
    }

    /// 普通字符与 `'` 始终使用 POSIX 单引号（`'\''`）；仅控制字符单独切为 3 位八进制 `$'\OOO'`，防止 `dash` 注入与 `ksh` `\x` 贪婪解析。含 NUL 时返回 `nil`。
    private static func shellQuote(_ text: String) -> String? {
        if text.unicodeScalars.contains(where: { $0.value == 0 }) {
            return nil
        }
        var parts: [String] = []
        var plain = ""
        func flushPlain() {
            guard !plain.isEmpty else { return }
            parts.append("'" + plain.replacingOccurrences(of: "'", with: "'\\''") + "'")
            plain = ""
        }
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                flushPlain()
                parts.append(String(format: "$'\\%03o'", scalar.value))
            } else {
                plain.unicodeScalars.append(scalar)
            }
        }
        flushPlain()
        return parts.isEmpty ? "''" : parts.joined()
    }
}
