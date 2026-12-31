import AppKit
import Darwin
import Foundation

/// 通用剪贴板写入辅助，避免跨领域复用业务视图枚举。
@MainActor
public enum PasteboardHelper {
    public static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// 统一主目录缩写显示逻辑（`DeckContentView`、`ServicesPage` 与 `ProjectsWindowView` 共用）。
public enum PathDisplay {
    public static func compact(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        let prefix = home + "/"
        if path.hasPrefix(prefix) {
            return "~/" + path.dropFirst(prefix.count)
        }
        return path
    }
}

/// 供 CLI 软链与各 Agent Skill 软链共用的安全符号链接操作（防临时目录、严格 errno 与普通文件校验、原子替换悬空旧链、仅 unlink 本应用软链）。
enum SafeSymlink {
    private static let TEMP_SUFFIX_LENGTH = 8

    enum Status: Equatable, Sendable {
        case notInstalled
        case installed
        case dangling
        case conflict
        case missingSource
        case appTranslocated
    }

    enum InstallOutcome: Equatable, Sendable {
        case created(linkPath: String)
        case alreadyInstalled(linkPath: String)
        case repairedDangling(linkPath: String)
    }

    enum SymlinkError: Error, Equatable, Sendable {
        case appTranslocated
        case missingSource(path: String)
        case directoryCreationFailed(reason: String)
        case conflict(linkPath: String)
        case symlinkFailed(reason: String)
    }

    static func canonicalPath(_ rawPath: String) -> String {
        let expanded = (rawPath as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return "" }
        if let resolved = realpath(expanded, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    static func isAppTranslocated(_ rawPath: String) -> Bool {
        guard !rawPath.isEmpty else { return false }
        return canonicalPath(rawPath).contains("/AppTranslocation/")
    }

    /// 严格校验源路径：可执行文件必须是普通文件且具备执行位（排除 `/tmp` 等带 `+x` 目录）；`requiredSubpath` 必须是普通文件且非软链。
    static func isValidSource(
        _ sourcePath: String,
        requireExecutable: Bool,
        requiredSubpath: String?,
        fileManager: FileManager = .default
    ) -> Bool {
        guard sourcePath.hasPrefix("/") else { return false }
        let canonicalSource = canonicalPath(sourcePath)
        guard !canonicalSource.isEmpty else { return false }
        var st = stat()
        guard stat(canonicalSource, &st) == 0 else { return false }
        if requireExecutable {
            return (st.st_mode & S_IFMT) == S_IFREG && fileManager.isExecutableFile(atPath: canonicalSource)
        }
        if let requiredSubpath {
            guard (st.st_mode & S_IFMT) == S_IFDIR else { return false }
            let inner = URL(fileURLWithPath: canonicalSource, isDirectory: true)
                .appendingPathComponent(requiredSubpath, isDirectory: false)
            var innerStat = stat()
            return lstat(inner.path, &innerStat) == 0 && (innerStat.st_mode & S_IFMT) == S_IFREG
        }
        return true
    }

    static func status(
        sourcePath: String,
        linkURL: URL,
        ownedTargetSuffix: String?,
        fileManager: FileManager = .default
    ) -> Status {
        guard sourcePath.hasPrefix("/") else { return .missingSource }
        let canonicalSource = canonicalPath(sourcePath)
        if canonicalSource.contains("/AppTranslocation/") {
            return .appTranslocated
        }
        var statBuf = stat()
        guard lstat(linkURL.path, &statBuf) == 0 else {
            // 仅 ENOENT 代表路径不存在；EACCES / ELOOP / ENOTDIR / ENAMETOOLONG 均按冲突处理，避免误导安装。
            return errno == ENOENT ? .notInstalled : .conflict
        }
        guard (statBuf.st_mode & S_IFMT) == S_IFLNK,
              let rawTarget = try? fileManager.destinationOfSymbolicLink(atPath: linkURL.path) else {
            return .conflict
        }
        let resolvedURL = rawTarget.hasPrefix("/")
            ? URL(fileURLWithPath: rawTarget)
            : linkURL.deletingLastPathComponent().appendingPathComponent(rawTarget)
        var targetStat = stat()
        if stat(resolvedURL.path, &targetStat) == 0 {
            return canonicalPath(resolvedURL.path) == canonicalSource ? .installed : .conflict
        }
        let targetErrno = errno
        // EACCES / EPERM / ELOOP 等访问错误不得误判为悬空软链，防止误删受 TCC 保护或自环链接。
        guard targetErrno == ENOENT || targetErrno == ENOTDIR else {
            return .conflict
        }
        let standardizedTarget = resolvedURL.standardizedFileURL.path
        if standardizedTarget == canonicalSource {
            return .dangling
        }
        if let ownedTargetSuffix, standardizedTarget.hasSuffix(ownedTargetSuffix) {
            return .dangling
        }
        // 目标既不存在也不属于 CanopyDeck，视为用户无关软链并拒绝自动删除。
        return .conflict
    }

    static func install(
        sourcePath: String,
        linkURL: URL,
        requireExecutable: Bool,
        ownedTargetSuffix: String?,
        requiredSubpath: String? = nil,
        fileManager: FileManager = .default
    ) -> Result<InstallOutcome, SymlinkError> {
        guard sourcePath.hasPrefix("/") else {
            return .failure(.missingSource(path: sourcePath))
        }
        let canonicalSource = canonicalPath(sourcePath)
        if canonicalSource.contains("/AppTranslocation/") {
            return .failure(.appTranslocated)
        }
        guard isValidSource(canonicalSource, requireExecutable: requireExecutable, requiredSubpath: requiredSubpath, fileManager: fileManager) else {
            return .failure(.missingSource(path: sourcePath))
        }
        let parentDir = linkURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.directoryCreationFailed(reason: error.localizedDescription))
        }

        let currentStatus = status(
            sourcePath: canonicalSource,
            linkURL: linkURL,
            ownedTargetSuffix: ownedTargetSuffix,
            fileManager: fileManager
        )
        switch currentStatus {
        case .installed:
            return .success(.alreadyInstalled(linkPath: linkURL.path))
        case .dangling:
            // 二次确认仍为软链，并通过同目录临时软链 + rename 原子替换，绝不递归删除目录也不丢失旧链接。
            var checkBuf = stat()
            guard lstat(linkURL.path, &checkBuf) == 0,
                  (checkBuf.st_mode & S_IFMT) == S_IFLNK else {
                return .failure(.conflict(linkPath: linkURL.path))
            }
            let tempLink = parentDir.appendingPathComponent(".\(linkURL.lastPathComponent).\(getpid()).\(UUID().uuidString.prefix(TEMP_SUFFIX_LENGTH)).tmp")
            guard symlink(canonicalSource, tempLink.path) == 0 else {
                return .failure(.symlinkFailed(reason: String(cString: strerror(errno))))
            }
            guard rename(tempLink.path, linkURL.path) == 0 else {
                let err = errno
                unlink(tempLink.path)
                return .failure(.symlinkFailed(reason: String(cString: strerror(err))))
            }
            return .success(.repairedDangling(linkPath: linkURL.path))
        case .conflict, .missingSource:
            return .failure(.conflict(linkPath: linkURL.path))
        case .appTranslocated:
            return .failure(.appTranslocated)
        case .notInstalled:
            guard symlink(canonicalSource, linkURL.path) == 0 else {
                return .failure(.symlinkFailed(reason: String(cString: strerror(errno))))
            }
            return .success(.created(linkPath: linkURL.path))
        }
    }

    /// 仅在目标确实是指向当前 `sourcePath` 的软链时调用 `unlink(2)` 移除，绝不递归删除目录或误删他方软链。
    static func uninstall(
        sourcePath: String,
        linkURL: URL,
        ownedTargetSuffix: String?,
        fileManager: FileManager = .default
    ) -> Result<Void, SymlinkError> {
        guard sourcePath.hasPrefix("/") else {
            return .failure(.missingSource(path: sourcePath))
        }
        let canonicalSource = canonicalPath(sourcePath)
        if canonicalSource.contains("/AppTranslocation/") {
            return .failure(.appTranslocated)
        }
        let currentStatus = status(
            sourcePath: canonicalSource,
            linkURL: linkURL,
            ownedTargetSuffix: ownedTargetSuffix,
            fileManager: fileManager
        )
        switch currentStatus {
        case .notInstalled:
            return .success(())
        case .appTranslocated:
            return .failure(.appTranslocated)
        case .installed:
            var checkBuf = stat()
            guard lstat(linkURL.path, &checkBuf) == 0,
                  (checkBuf.st_mode & S_IFMT) == S_IFLNK,
                  let rawTarget = try? fileManager.destinationOfSymbolicLink(atPath: linkURL.path) else {
                return .failure(.conflict(linkPath: linkURL.path))
            }
            let resolvedURL = rawTarget.hasPrefix("/")
                ? URL(fileURLWithPath: rawTarget)
                : linkURL.deletingLastPathComponent().appendingPathComponent(rawTarget)
            guard canonicalPath(resolvedURL.path) == canonicalSource else {
                return .failure(.conflict(linkPath: linkURL.path))
            }
            guard unlink(linkURL.path) == 0 else {
                return .failure(.symlinkFailed(reason: String(cString: strerror(errno))))
            }
            return .success(())
        case .dangling, .conflict, .missingSource:
            return .failure(.conflict(linkPath: linkURL.path))
        }
    }
}

/// 负责生成标准 MCP 客户端配置 JSON 以及安全创建/修复/卸载 `~/.local/bin/canopy` 软链。
public enum AssistantCLILinker {
    public static let PATH_EXPORT_COMMAND = "export PATH=\"$HOME/.local/bin${PATH:+:$PATH}\""
    static let CLI_TARGET_SUFFIX = ".app/Contents/MacOS/canopy"

    private static let LOGIN_SHELL_FALLBACK = "/bin/zsh"
    private static let SHELL_PATH_PROBE_TIMEOUT: TimeInterval = 2.0
    private static let MAX_PATH_PROBE_BYTES = 16_384
    private static let READ_BUFFER_BYTES = 4_096
    private static let POLL_INTERVAL_USEC: useconds_t = 20_000

    public enum LinkStatus: Equatable, Sendable {
        case notLinked
        case linked
        case dangling
        case conflict
        case missingExecutable
        case appTranslocated
    }

    public enum LinkOutcome: Equatable, Sendable {
        case created(linkPath: String)
        case alreadyLinked(linkPath: String)
        case repairedDangling(linkPath: String)
    }

    public enum LinkError: Error, Equatable, Sendable, LocalizedError {
        case appTranslocated(cliPath: String)
        case missingExecutable(cliPath: String)
        case directoryCreationFailed(reason: String)
        case conflict(linkPath: String)
        case symlinkFailed(reason: String)

        public var errorDescription: String? {
            switch self {
            case .appTranslocated:
                return String(localized: "应用正在 App Translocation 临时目录运行，请先移入「应用程序」后再链接", bundle: .module)
            case .missingExecutable(let cliPath):
                return String(localized: "未找到随应用分发的 canopy 可执行文件：\(cliPath)", bundle: .module)
            case .directoryCreationFailed(let reason):
                return String(localized: "无法创建 ~/.local/bin：\(reason)", bundle: .module)
            case .conflict:
                return String(localized: "已存在非当前应用的 ~/.local/bin/canopy，已取消操作", bundle: .module)
            case .symlinkFailed(let reason):
                return String(localized: "操作软链失败：\(reason)", bundle: .module)
            }
        }
    }

    public static func defaultLinkURL() -> URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".local/bin/canopy", isDirectory: false)
    }

    /// 供宿主 UI 与后端共用，判断路径是否为可执行的普通文件且未落入临时目录。
    public static func isUsableExecutable(at path: String, fileManager: FileManager = .default) -> Bool {
        guard !path.isEmpty, !SafeSymlink.isAppTranslocated(path) else { return false }
        return SafeSymlink.isValidSource(path, requireExecutable: true, requiredSubpath: nil, fileManager: fileManager)
    }

    /// 检查 `~/.local/bin` 是否位于给定环境（及可选的登录 Shell `PATH`）中；严格过滤相对路径（如 `.`）并展开 `~` / `$HOME`。
    public static func isLocalBinOnPATH(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        additionalPATH: String? = nil
    ) -> Bool {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        let target = SafeSymlink.canonicalPath(
            URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent(".local/bin", isDirectory: true)
                .path
        )
        let combined = [environment["PATH"] ?? "", additionalPATH ?? ""].joined(separator: ":")
        return combined.split(whereSeparator: { $0 == ":" || $0.isNewline }).contains { rawEntry in
            let trimmed = rawEntry.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
                return false
            }
            let expanded = expandHomePrefix(trimmed, home: home)
            // 严禁按应用 cwd 解析相对路径（如 `.`）。
            guard expanded.hasPrefix("/") else { return false }
            return SafeSymlink.canonicalPath(expanded) == target
        }
    }

    /// 在独立进程组内异步读取登录 Shell 的 `PATH`，避免 GUI 进程因仅继承 `launchd` 环境而误报未加入 `PATH`。
    public static func probeLoginShellPATH() -> String? {
        guard let shell = allowedLoginShell() else { return nil }
        let isFish = URL(fileURLWithPath: shell).lastPathComponent == "fish"
        let script = isFish ? "string join : $PATH" : "printf '%s' \"$PATH\""
        var pipeFDs: [Int32] = [0, 0]
        guard pipe(&pipeFDs) == 0 else { return nil }
        guard let readFD = ensureFDAboveStdio(pipeFDs[0]) else {
            Darwin.close(pipeFDs[1])
            return nil
        }
        guard let writeFD = ensureFDAboveStdio(pipeFDs[1]) else {
            Darwin.close(readFD)
            return nil
        }

        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }
        defer { posix_spawnattr_destroy(&attr) }
        guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
              posix_spawnattr_setpgroup(&attr, 0) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        var ok = true
        ok = ok && ("/dev/null".withCString { posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, $0, O_RDONLY, 0) } == 0)
        ok = ok && ("/dev/null".withCString { posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, $0, O_WRONLY, 0) } == 0)
        ok = ok && (posix_spawn_file_actions_adddup2(&actions, writeFD, STDOUT_FILENO) == 0)
        ok = ok && (posix_spawn_file_actions_addclose(&actions, readFD) == 0)
        ok = ok && (posix_spawn_file_actions_addclose(&actions, writeFD) == 0)
        guard ok else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }

        let arguments = [shell, "-l", "-c", script]
        let cArgs = arguments.map { strdup($0) }
        defer { cArgs.forEach { if let ptr = $0 { free(ptr) } } }
        var argv = cArgs
        argv.append(nil)

        var pid: pid_t = 0
        let spawnStatus = shell.withCString { posix_spawn(&pid, $0, &actions, &attr, &argv, environ) }
        Darwin.close(writeFD)
        guard spawnStatus == 0 else {
            Darwin.close(readFD)
            return nil
        }

        let flags = fcntl(readFD, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(readFD, F_SETFL, flags | O_NONBLOCK)
        }

        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: READ_BUFFER_BYTES)
        var overflowed = false
        let deadline = Date().addingTimeInterval(SHELL_PATH_PROBE_TIMEOUT)
        var exitStatus: Int32 = -1
        var exited = false

        func drainPipe() {
            while true {
                let n = Darwin.read(readFD, &buffer, buffer.count)
                if n > 0 {
                    if !overflowed {
                        let remaining = MAX_PATH_PROBE_BYTES - collected.count
                        if n <= remaining {
                            collected.append(contentsOf: buffer[0..<n])
                        } else {
                            // 持续丢弃超出上限的字节防管道阻塞死锁，但标记为截断拒绝返回残缺 PATH。
                            overflowed = true
                        }
                    }
                    continue
                }
                if n < 0 && errno == EINTR {
                    continue
                }
                break
            }
        }

        while true {
            drainPipe()
            if !exited {
                var status: Int32 = 0
                let waited = waitpid(pid, &status, WNOHANG)
                if waited == pid {
                    exited = true
                    exitStatus = (status & 0x7f) == 0 ? ((status >> 8) & 0xff) : -1
                } else if waited == -1 && errno == EINTR {
                    continue
                } else if waited == -1 && errno == ECHILD {
                    Darwin.close(readFD)
                    return nil
                }
            }
            if exited {
                drainPipe()
                break
            }
            if Date() >= deadline {
                kill(-pid, SIGKILL)
                var status: Int32 = 0
                while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
                Darwin.close(readFD)
                return nil
            }
            usleep(POLL_INTERVAL_USEC)
        }
        Darwin.close(readFD)
        guard exitStatus == 0, !overflowed, !collected.isEmpty else { return nil }
        return String(data: collected, encoding: .utf8)
    }

    /// 若管道 fd 落在 `0...2`（如标准流被提前关闭），移至 `>= 3` 并设置 `FD_CLOEXEC`，防止与子进程 stdio 重定向冲突。
    private static func ensureFDAboveStdio(_ fd: Int32) -> Int32? {
        if fd > STDERR_FILENO {
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            return fd
        }
        let moved = fcntl(fd, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)
        Darwin.close(fd)
        return moved >= 0 ? moved : nil
    }

    public static func isAppTranslocated(_ path: String) -> Bool {
        SafeSymlink.isAppTranslocated(path)
    }

    public static func resolveBundledSkillDirectory(bundle: Bundle = .main) -> URL? {
        guard let resourceURL = bundle.resourceURL else { return nil }
        let skillDir = resourceURL.appendingPathComponent("skills/canopy", isDirectory: true)
        return SafeSymlink.isValidSource(skillDir.path, requireExecutable: false, requiredSubpath: "SKILL.md")
            ? skillDir
            : nil
    }

    /// 复用 `lstat + S_IFREG` 校验返回内置 `SKILL.md` 文件地址，拒绝目录与符号链接伪装。
    public static func resolveBundledSkillFileURL(bundle: Bundle = .main) -> URL? {
        guard let skillDir = resolveBundledSkillDirectory(bundle: bundle) else { return nil }
        return skillDir.appendingPathComponent("SKILL.md", isDirectory: false)
    }

    public static func mcpConfigJSON(mcpPath: String) -> String? {
        let config: [String: Any] = [
            "mcpServers": [
                "canopydeck": [
                    "command": mcpPath
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: config,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    public static func status(
        cliPath: String,
        linkURL: URL = defaultLinkURL(),
        fileManager: FileManager = .default
    ) -> LinkStatus {
        if SafeSymlink.isAppTranslocated(cliPath) {
            return .appTranslocated
        }
        let linkState = SafeSymlink.status(
            sourcePath: cliPath,
            linkURL: linkURL,
            ownedTargetSuffix: CLI_TARGET_SUFFIX,
            fileManager: fileManager
        )
        if linkState == .conflict {
            return .conflict
        }
        guard SafeSymlink.isValidSource(cliPath, requireExecutable: true, requiredSubpath: nil, fileManager: fileManager) else {
            return .missingExecutable
        }
        switch linkState {
        case .installed:
            return .linked
        case .dangling:
            return .dangling
        case .notInstalled:
            return .notLinked
        case .conflict:
            return .conflict
        case .missingSource:
            return .missingExecutable
        case .appTranslocated:
            return .appTranslocated
        }
    }

    public static func linkCLI(
        cliPath: String,
        linkURL: URL = defaultLinkURL(),
        fileManager: FileManager = .default
    ) -> Result<LinkOutcome, LinkError> {
        switch SafeSymlink.install(
            sourcePath: cliPath,
            linkURL: linkURL,
            requireExecutable: true,
            ownedTargetSuffix: CLI_TARGET_SUFFIX,
            fileManager: fileManager
        ) {
        case .success(.created(let path)):
            return .success(.created(linkPath: path))
        case .success(.alreadyInstalled(let path)):
            return .success(.alreadyLinked(linkPath: path))
        case .success(.repairedDangling(let path)):
            return .success(.repairedDangling(linkPath: path))
        case .failure(.appTranslocated):
            return .failure(.appTranslocated(cliPath: cliPath))
        case .failure(.missingSource(let path)):
            return .failure(.missingExecutable(cliPath: path))
        case .failure(.directoryCreationFailed(let reason)):
            return .failure(.directoryCreationFailed(reason: reason))
        case .failure(.conflict(let path)):
            return .failure(.conflict(linkPath: path))
        case .failure(.symlinkFailed(let reason)):
            return .failure(.symlinkFailed(reason: reason))
        }
    }

    public static func uninstallCLI(
        cliPath: String,
        linkURL: URL = defaultLinkURL(),
        fileManager: FileManager = .default
    ) -> Result<Void, LinkError> {
        switch SafeSymlink.uninstall(
            sourcePath: cliPath,
            linkURL: linkURL,
            ownedTargetSuffix: CLI_TARGET_SUFFIX,
            fileManager: fileManager
        ) {
        case .success:
            return .success(())
        case .failure(.conflict(let path)):
            return .failure(.conflict(linkPath: path))
        case .failure(.symlinkFailed(let reason)):
            return .failure(.symlinkFailed(reason: reason))
        case .failure(.appTranslocated):
            return .failure(.appTranslocated(cliPath: cliPath))
        case .failure(.missingSource(let path)):
            return .failure(.missingExecutable(cliPath: path))
        case .failure(.directoryCreationFailed(let reason)):
            return .failure(.directoryCreationFailed(reason: reason))
        }
    }

    private static func expandHomePrefix(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + "/" + path.dropFirst(2) }
        if path == "$HOME" || path == "${HOME}" { return home }
        if path.hasPrefix("$HOME/") { return home + "/" + path.dropFirst(6) }
        if path.hasPrefix("${HOME}/") { return home + "/" + path.dropFirst(8) }
        return path
    }

    private static func allowedLoginShell() -> String? {
        let candidate = ProcessInfo.processInfo.environment["SHELL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolved: String
        if candidate.hasPrefix("/"),
           SafeSymlink.isValidSource(candidate, requireExecutable: true, requiredSubpath: nil),
           let shellsData = try? String(contentsOfFile: "/etc/shells", encoding: .utf8),
           Set(
               shellsData.split(whereSeparator: \.isNewline)
                   .map { $0.trimmingCharacters(in: .whitespaces) }
                   .filter { !$0.isEmpty && !$0.hasPrefix("#") }
           ).contains(candidate) {
            resolved = candidate
        } else {
            resolved = LOGIN_SHELL_FALLBACK
        }
        // csh / tcsh 不支持 `-l -c` 参数组合，直接跳过登录探测避免恒失败。
        let name = URL(fileURLWithPath: resolved).lastPathComponent
        if name == "csh" || name == "tcsh" {
            return nil
        }
        return resolved
    }
}
