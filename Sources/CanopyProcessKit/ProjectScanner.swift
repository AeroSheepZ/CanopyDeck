import CanopyToolWire
import Darwin
import Foundation

/// 项目查询解析结果，供 `CanopyServices` 与单元测试共享统一消歧逻辑。
public enum ProjectResolutionResult: Equatable, Sendable {
    case found(ProjectSummary)
    case ambiguous([ProjectSummary])
    case notFound
}

/// 扫描用户配置的根目录及其声明的 Workspace，发现项目与脚本。
public enum ProjectScanner {
    /// 默认扫描最大深度（根目录为 0，最多向下 2 层）。
    static let MAX_SCAN_DEPTH = 2
    /// Workspace glob 展开最大递归深度与最大匹配目录数，防符号链接环与 `**/**` 组合爆炸。
    static let MAX_WORKSPACE_DEPTH = 6
    static let MAX_WORKSPACE_MATCHES = 256
    static let MAX_WORKSPACE_TRAVERSAL_VISITS = 2048
    /// `package.json` 与 `pnpm-workspace.yaml` 读取大小上限（字节）。
    static let MAX_PACKAGE_JSON_BYTES = 1_048_576
    static let MAX_WORKSPACE_YAML_BYTES = 262_144
    /// 扫描时跳过的构建产物、依赖与隐藏缓存目录。
    static let SKIP_DIRECTORY_NAMES: Set<String> = [
        "node_modules", ".git", "dist", "build", ".next", ".nuxt",
        ".turbo", ".build", ".svelte-kit", ".output", "out", "coverage", ".cache"
    ]
    /// 常用启动脚本排序优先级，其余脚本按字母序跟在后面。
    static let SCRIPT_PRIORITY: [String] = [
        "dev", "start", "serve", "preview", "storybook", "watch"
    ]

    /// 使用 POSIX `realpath` 归一化路径（保留 `/private` 等内核前缀），与 `proc_pidpath` 保持一致。
    public static func canonicalPath(_ rawPath: String) -> String {
        let expanded = (rawPath as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return "" }
        if let resolved = realpath(expanded, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    public static func isWithinRoot(_ candidate: String, root: String) -> Bool {
        guard !candidate.isEmpty, !root.isEmpty else { return false }
        if root == "/" { return candidate.hasPrefix("/") }
        return candidate == root || candidate.hasPrefix(root + "/")
    }

    public static func scan(
        directories: [String],
        lastUsedByProject: [String: TimeInterval]
    ) -> [ProjectSummary] {
        guard !directories.isEmpty else { return [] }
        let fileManager = FileManager.default
        var discovered: [String: ProjectSummary] = [:]
        var visitedDepths: [String: Int] = [:]

        for rawDir in directories {
            let trimmed = rawDir.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let rootPath = canonicalPath(trimmed)
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: rootPath, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            walk(
                directory: rootPath,
                rootBoundary: rootPath,
                depth: 0,
                inheritedPackageManager: nil,
                fileManager: fileManager,
                visitedDepths: &visitedDepths,
                discovered: &discovered,
                lastUsedByProject: lastUsedByProject
            )
        }

        return discovered.values.sorted { lhs, rhs in
            if lhs.lastUsedAt != rhs.lastUsedAt {
                return lhs.lastUsedAt > rhs.lastUsedAt
            }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.path < rhs.path
        }
    }

    private static func walk(
        directory: String,
        rootBoundary: String,
        depth: Int,
        inheritedPackageManager: PackageManagerKind?,
        fileManager: FileManager,
        visitedDepths: inout [String: Int],
        discovered: inout [String: ProjectSummary],
        lastUsedByProject: [String: TimeInterval]
    ) {
        // 记录访问时的最小深度，避免 rootA 深层符号链接先占坑导致 rootB 浅层目录漏扫。
        if let previousDepth = visitedDepths[directory], previousDepth <= depth {
            return
        }
        visitedDepths[directory] = depth

        let packageJSONPath = (directory as NSString).appendingPathComponent("package.json")
        var currentPM = inheritedPackageManager

        if let manifest = readPackageManifest(at: packageJSONPath) {
            let detected = detectPackageManager(in: directory, field: manifest.packageManager)
                ?? inheritedPackageManager
                ?? .npm
            currentPM = detected

            if !manifest.scripts.isEmpty {
                let name = displayName(for: directory, manifestName: manifest.name)
                let sortedScripts = sortScripts(manifest.scripts)
                discovered[directory] = ProjectSummary(
                    name: name,
                    packageName: manifest.name,
                    path: directory,
                    packageManager: detected,
                    scripts: sortedScripts,
                    lastUsedAt: lastUsedByProject[directory] ?? 0
                )
            }

            let yamlPatterns = readPnpmWorkspacePatterns(in: directory)
            let rawPatterns = manifest.workspaces + yamlPatterns
            if !rawPatterns.isEmpty {
                let expandedDirs = expandWorkspacePatterns(
                    rawPatterns,
                    relativeTo: directory,
                    rootBoundary: rootBoundary,
                    fileManager: fileManager
                )
                for memberDir in expandedDirs {
                    walkWorkspaceMember(
                        directory: memberDir,
                        inheritedPackageManager: detected,
                        discovered: &discovered,
                        lastUsedByProject: lastUsedByProject
                    )
                }
            }
        }

        guard depth < MAX_SCAN_DEPTH else { return }
        guard let entries = try? fileManager.contentsOfDirectory(atPath: directory) else { return }
        for entry in entries.sorted() {
            if entry.hasPrefix(".") || SKIP_DIRECTORY_NAMES.contains(entry) {
                continue
            }
            let childPath = (directory as NSString).appendingPathComponent(entry)
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: childPath, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let canonicalChild = canonicalPath(childPath)
            guard isWithinRoot(canonicalChild, root: rootBoundary) else {
                continue
            }
            walk(
                directory: canonicalChild,
                rootBoundary: rootBoundary,
                depth: depth + 1,
                inheritedPackageManager: currentPM,
                fileManager: fileManager,
                visitedDepths: &visitedDepths,
                discovered: &discovered,
                lastUsedByProject: lastUsedByProject
            )
        }
    }

    private static func walkWorkspaceMember(
        directory: String,
        inheritedPackageManager: PackageManagerKind,
        discovered: inout [String: ProjectSummary],
        lastUsedByProject: [String: TimeInterval]
    ) {
        let canonical = canonicalPath(directory)
        guard discovered[canonical] == nil else { return }
        let packageJSONPath = (canonical as NSString).appendingPathComponent("package.json")
        guard let manifest = readPackageManifest(at: packageJSONPath), !manifest.scripts.isEmpty else {
            return
        }
        let detected = detectPackageManager(in: canonical, field: manifest.packageManager) ?? inheritedPackageManager
        let name = displayName(for: canonical, manifestName: manifest.name)
        discovered[canonical] = ProjectSummary(
            name: name,
            packageName: manifest.name,
            path: canonical,
            packageManager: detected,
            scripts: sortScripts(manifest.scripts),
            lastUsedAt: lastUsedByProject[canonical] ?? 0
        )
    }

    /// 解析项目查询：支持 `custom:<id>` 精确匹配；路径查询（`/`、`~` 或 `~/`）仅匹配规范化路径并在撞键时返回歧义；名称查询跨目录名/自定义名与 `packageName` 做大小写不敏感消歧。
    public static func resolveProject(_ rawQuery: String, in projects: [ProjectSummary]) -> ProjectResolutionResult {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return .notFound }

        if query.lowercased().hasPrefix(CustomServiceSpec.ID_PREFIX) {
            let exactMatches = projects.filter { $0.id == query }
            if exactMatches.count == 1, let exact = exactMatches.first {
                return .found(exact)
            }
            if exactMatches.count > 1 {
                return .ambiguous(exactMatches)
            }
            let foldedMatches = projects.filter {
                $0.customServiceID != nil && $0.id.caseInsensitiveCompare(query) == .orderedSame
            }
            if foldedMatches.count == 1, let single = foldedMatches.first {
                return .found(single)
            }
            if foldedMatches.count > 1 {
                return .ambiguous(foldedMatches)
            }
            return .notFound
        }

        let isPathQuery = query.hasPrefix("/") || query == "~" || query.hasPrefix("~/")
        if isPathQuery {
            let canonicalQuery = canonicalPath(query)
            if let manifestProject = projects.first(where: { $0.path == canonicalQuery && $0.customServiceID == nil }) {
                return .found(manifestProject)
            }
            let customMatches = projects.filter { $0.path == canonicalQuery && $0.customServiceID != nil }
            if customMatches.count == 1, let single = customMatches.first {
                return .found(single)
            }
            if customMatches.count > 1 {
                return .ambiguous(customMatches)
            }
            return .notFound
        }

        let matches = projects.filter { project in
            project.name.caseInsensitiveCompare(query) == .orderedSame
                || project.packageName?.caseInsensitiveCompare(query) == .orderedSame
        }
        if matches.count == 1, let single = matches.first {
            return .found(single)
        }
        if matches.count > 1 {
            return .ambiguous(matches)
        }
        return .notFound
    }

    /// 优先展示目录名，目录名为空时再回退到 `package.json` 的 `name` 或完整路径。
    static func displayName(for directory: String, manifestName: String?) -> String {
        let folderName = URL(fileURLWithPath: directory).lastPathComponent
        if !folderName.isEmpty && folderName != "/" {
            return folderName
        }
        return manifestName ?? directory
    }

    /// 读取指定目录 `package.json` 的有效脚本名（复用 `O_NOFOLLOW` 与 `MAX_PACKAGE_JSON_BYTES` 限制）。
    public static func readScripts(at directory: String) -> [String]? {
        let packageJSONPath = (directory as NSString).appendingPathComponent("package.json")
        guard let manifest = readPackageManifest(at: packageJSONPath) else {
            return nil
        }
        return sortScripts(manifest.scripts)
    }

    private struct PackageManifest {
        let name: String?
        let scripts: [String]
        let packageManager: String?
        let workspaces: [String]
    }

    /// 仅读取常规文件（拒绝符号链接与 FIFO/设备文件）且限制字节上限，防止挂死或内存耗尽。
    public static func readRegularFileData(at path: String, maxBytes: Int) -> Data? {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size >= 0,
              info.st_size <= off_t(maxBytes) else {
            return nil
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { break }
            if data.count + count > maxBytes { return nil }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }

    private static func readPackageManifest(at path: String) -> PackageManifest? {
        guard let data = readRegularFileData(at: path, maxBytes: MAX_PACKAGE_JSON_BYTES),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let rawName = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (rawName?.isEmpty == false) ? rawName : nil
        let scriptsDict = object["scripts"] as? [String: Any] ?? [:]
        let scripts = scriptsDict.keys.filter { key in
            guard let command = scriptsDict[key] as? String else { return false }
            return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let packageManager = object["packageManager"] as? String
        var workspaces: [String] = []
        if let list = object["workspaces"] as? [String] {
            workspaces = list
        } else if let dict = object["workspaces"] as? [String: Any],
                  let packages = dict["packages"] as? [String] {
            workspaces = packages
        }
        return PackageManifest(
            name: name,
            scripts: scripts,
            packageManager: packageManager,
            workspaces: workspaces
        )
    }

    /// 识别优先级：`packageManager` 字段 → `bun.lock`/`bun.lockb` → `pnpm-lock.yaml` → `yarn.lock` → `package-lock.json`。
    static func detectPackageManager(in directory: String, field: String?) -> PackageManagerKind? {
        if let field {
            let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let managerName = trimmed.split(separator: "@", maxSplits: 1).first.map(String.init) ?? trimmed
            if let kind = PackageManagerKind(rawValue: managerName) {
                return kind
            }
        }
        let fileManager = FileManager.default
        let checks: [(String, PackageManagerKind)] = [
            ("bun.lock", .bun),
            ("bun.lockb", .bun),
            ("pnpm-lock.yaml", .pnpm),
            ("yarn.lock", .yarn),
            ("package-lock.json", .npm)
        ]
        for (filename, kind) in checks {
            let target = (directory as NSString).appendingPathComponent(filename)
            if fileManager.fileExists(atPath: target) {
                return kind
            }
        }
        return nil
    }

    /// 解析 `pnpm-workspace.yaml` 中的 `packages:`（支持块列表、行内数组、引号内 `#` 与 `!` 排除项）。
    static func readPnpmWorkspacePatterns(in directory: String) -> [String] {
        let yamlPath = (directory as NSString).appendingPathComponent("pnpm-workspace.yaml")
        guard let data = readRegularFileData(at: yamlPath, maxBytes: MAX_WORKSPACE_YAML_BYTES),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }
        var inPackages = false
        var patterns: [String] = []
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let uncommented = stripYAMLComment(String(rawLine))
            let trimmed = uncommented.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            let isIndented = rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t")
            // 遇到 YAML 文档分隔符时退出 packages 块。
            if !isIndented && (trimmed == "---" || trimmed == "...") {
                inPackages = false
                continue
            }
            // 允许 YAML 合法的 0 缩进块列表项（packages:\n- apps/*），严格要求 `-` 后为空白或行尾。
            if inPackages && (trimmed == "-" || trimmed.hasPrefix("- ") || trimmed.hasPrefix("-\t")) {
                let rawValue = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                let cleaned = unquoteYAMLValue(rawValue)
                if !cleaned.isEmpty {
                    patterns.append(cleaned)
                }
                continue
            }

            if !isIndented {
                if let colonIndex = trimmed.firstIndex(of: ":") {
                    let rawKey = unquoteYAMLValue(String(trimmed[..<colonIndex]).trimmingCharacters(in: .whitespaces))
                    let rest = String(trimmed[trimmed.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)
                    if rawKey == "packages" {
                        if rest.isEmpty {
                            inPackages = true
                        } else if rest.hasPrefix("[") && rest.hasSuffix("]") {
                            inPackages = false
                            let inner = String(rest.dropFirst().dropLast())
                            for item in splitInlineYAMLArray(inner) {
                                let cleaned = unquoteYAMLValue(item.trimmingCharacters(in: .whitespaces))
                                if !cleaned.isEmpty {
                                    patterns.append(cleaned)
                                }
                            }
                        } else {
                            inPackages = false
                        }
                    } else {
                        inPackages = false
                    }
                } else {
                    inPackages = false
                }
                continue
            }
        }
        return patterns
    }

    private static func stripYAMLComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var previous: Character?
        var result = ""
        for char in line {
            if escaped {
                result.append(char)
                escaped = false
                previous = char
                continue
            }
            if inDouble && char == "\\" {
                escaped = true
                result.append(char)
                previous = char
                continue
            }
            if char == "'" && !inDouble {
                inSingle.toggle()
            } else if char == "\"" && !inSingle {
                inDouble.toggle()
            } else if char == "#" && !inSingle && !inDouble && (previous == nil || previous == " " || previous == "\t") {
                // 遵循 YAML 1.2：仅行首或空白后的 `#` 视为注释，保留未加引号的 `app#1`。
                break
            }
            result.append(char)
            previous = char
        }
        return result
    }

    private static func splitInlineYAMLArray(_ inner: String) -> [String] {
        var items: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false
        for char in inner {
            if escaped {
                current.append(char)
                escaped = false
                continue
            }
            if inDouble && char == "\\" {
                escaped = true
                current.append(char)
                continue
            }
            if char == "'" && !inDouble {
                inSingle.toggle()
                current.append(char)
            } else if char == "\"" && !inSingle {
                inDouble.toggle()
                current.append(char)
            } else if char == "," && !inSingle && !inDouble {
                items.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(current)
        }
        return items
    }

    private static func unquoteYAMLValue(_ raw: String) -> String {
        if raw.count >= 2 && raw.hasPrefix("'") && raw.hasSuffix("'") {
            return String(raw.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if raw.count >= 2 && raw.hasPrefix("\"") && raw.hasSuffix("\"") {
            let inner = raw.dropFirst().dropLast()
            var result = ""
            var escaped = false
            for char in inner {
                if escaped {
                    switch char {
                    case "\"", "\\", "/": result.append(char)
                    case "n": result.append("\n")
                    case "t": result.append("\t")
                    default: result.append("\\"); result.append(char)
                    }
                    escaped = false
                } else if char == "\\" {
                    escaped = true
                } else {
                    result.append(char)
                }
            }
            if escaped { result.append("\\") }
            return result
        }
        return raw
    }

    private static func normalizePattern(_ rawPattern: String) -> [String] {
        var cleaned = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("./") {
            cleaned = String(cleaned.dropFirst(2))
        }
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        return cleaned.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
    }

    private static func expandWorkspacePatterns(
        _ patterns: [String],
        relativeTo workspaceRoot: String,
        rootBoundary: String,
        fileManager: FileManager
    ) -> [String] {
        let canonicalWorkspace = canonicalPath(workspaceRoot)
        var matched: Set<String> = []
        var totalVisits = 0

        // 按声明顺序逐条应用包含与 `!` 排除规则，且每条 include 独立维护最小深度表，避免相互误剪。
        for rawPattern in patterns {
            let trimmed = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("!") {
                let excludeSegments = normalizePattern(String(trimmed.dropFirst()))
                guard !excludeSegments.isEmpty else { continue }
                matched = matched.filter { candidate in
                    guard candidate.hasPrefix(canonicalWorkspace + "/") else { return true }
                    let relative = String(candidate.dropFirst(canonicalWorkspace.count + 1))
                    let relSegments = relative.split(separator: "/").map(String.init)
                    return !matchSegments(excludeSegments, pattern: relSegments)
                }
            } else {
                let includeSegments = normalizePattern(trimmed)
                guard !includeSegments.isEmpty else { continue }
                var visitedDepths: [String: Int] = [:]
                var patternMatches: Set<String> = []
                expandSegments(
                    includeSegments,
                    index: 0,
                    currentDir: canonicalWorkspace,
                    workspaceRoot: canonicalWorkspace,
                    rootBoundary: rootBoundary,
                    depth: 0,
                    fileManager: fileManager,
                    visitedDepths: &visitedDepths,
                    totalVisits: &totalVisits,
                    matched: &patternMatches
                )
                matched.formUnion(patternMatches)
            }
        }

        let sorted = matched.sorted()
        return sorted.count > MAX_WORKSPACE_MATCHES ? Array(sorted.prefix(MAX_WORKSPACE_MATCHES)) : sorted
    }

    private static func expandSegments(
        _ segments: [String],
        index: Int,
        currentDir: String,
        workspaceRoot: String,
        rootBoundary: String,
        depth: Int,
        fileManager: FileManager,
        visitedDepths: inout [String: Int],
        totalVisits: inout Int,
        matched: inout Set<String>
    ) {
        guard depth <= MAX_WORKSPACE_DEPTH, totalVisits < MAX_WORKSPACE_TRAVERSAL_VISITS else { return }
        let stateKey = "\(index)|\(currentDir)"
        if let previousDepth = visitedDepths[stateKey], previousDepth <= depth {
            return
        }
        visitedDepths[stateKey] = depth
        totalVisits += 1

        if index == segments.count {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: currentDir, isDirectory: &isDir), isDir.boolValue {
                matched.insert(currentDir)
            }
            return
        }

        let segment = segments[index]
        if segment == ".." {
            return
        }
        if segment == "**" {
            expandSegments(
                segments,
                index: index + 1,
                currentDir: currentDir,
                workspaceRoot: workspaceRoot,
                rootBoundary: rootBoundary,
                depth: depth,
                fileManager: fileManager,
                visitedDepths: &visitedDepths,
                totalVisits: &totalVisits,
                matched: &matched
            )
            guard depth < MAX_WORKSPACE_DEPTH,
                  let children = try? fileManager.contentsOfDirectory(atPath: currentDir) else { return }
            for child in children.sorted() where !child.hasPrefix(".") && !SKIP_DIRECTORY_NAMES.contains(child) {
                guard totalVisits < MAX_WORKSPACE_TRAVERSAL_VISITS else { return }
                let nextPath = (currentDir as NSString).appendingPathComponent(child)
                guard let safeCanonical = validatedChildDirectory(nextPath, workspaceRoot: workspaceRoot, rootBoundary: rootBoundary, fileManager: fileManager) else {
                    continue
                }
                expandSegments(
                    segments,
                    index: index,
                    currentDir: safeCanonical,
                    workspaceRoot: workspaceRoot,
                    rootBoundary: rootBoundary,
                    depth: depth + 1,
                    fileManager: fileManager,
                    visitedDepths: &visitedDepths,
                    totalVisits: &totalVisits,
                    matched: &matched
                )
            }
            return
        }
        if segment.contains("*") {
            guard depth < MAX_WORKSPACE_DEPTH,
                  let children = try? fileManager.contentsOfDirectory(atPath: currentDir) else { return }
            for child in children.sorted() where !child.hasPrefix(".") && !SKIP_DIRECTORY_NAMES.contains(child) {
                guard totalVisits < MAX_WORKSPACE_TRAVERSAL_VISITS else { return }
                guard wildcardMatch(pattern: segment, text: child) else { continue }
                let nextPath = (currentDir as NSString).appendingPathComponent(child)
                guard let safeCanonical = validatedChildDirectory(nextPath, workspaceRoot: workspaceRoot, rootBoundary: rootBoundary, fileManager: fileManager) else {
                    continue
                }
                expandSegments(
                    segments,
                    index: index + 1,
                    currentDir: safeCanonical,
                    workspaceRoot: workspaceRoot,
                    rootBoundary: rootBoundary,
                    depth: depth + 1,
                    fileManager: fileManager,
                    visitedDepths: &visitedDepths,
                    totalVisits: &totalVisits,
                    matched: &matched
                )
            }
            return
        }

        let nextPath = (currentDir as NSString).appendingPathComponent(segment)
        guard let safeCanonical = validatedChildDirectory(nextPath, workspaceRoot: workspaceRoot, rootBoundary: rootBoundary, fileManager: fileManager) else {
            return
        }
        expandSegments(
            segments,
            index: index + 1,
            currentDir: safeCanonical,
            workspaceRoot: workspaceRoot,
            rootBoundary: rootBoundary,
            depth: depth + 1,
            fileManager: fileManager,
            visitedDepths: &visitedDepths,
            totalVisits: &totalVisits,
            matched: &matched
        )
    }

    private static func validatedChildDirectory(
        _ path: String,
        workspaceRoot: String,
        rootBoundary: String,
        fileManager: FileManager
    ) -> String? {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        let canonical = canonicalPath(path)
        guard isWithinRoot(canonical, root: workspaceRoot), isWithinRoot(canonical, root: rootBoundary) else {
            return nil
        }
        return canonical
    }

    private static func matchSegments(_ pattern: [String], pattern path: [String]) -> Bool {
        var failed = Set<Int>()
        let stride = path.count + 1
        func match(_ segIndex: Int, _ pathIndex: Int) -> Bool {
            if segIndex == pattern.count { return pathIndex == path.count }
            let key = segIndex * stride + pathIndex
            if failed.contains(key) { return false }
            let seg = pattern[segIndex]
            if seg == "**" {
                if match(segIndex + 1, pathIndex) {
                    return true
                }
                if pathIndex < path.count && match(segIndex, pathIndex + 1) {
                    return true
                }
                failed.insert(key)
                return false
            }
            if pathIndex < path.count && wildcardMatch(pattern: seg, text: path[pathIndex]) && match(segIndex + 1, pathIndex + 1) {
                return true
            }
            failed.insert(key)
            return false
        }
        return match(0, 0)
    }

    private static func wildcardMatch(pattern: String, text: String) -> Bool {
        let p = Array(pattern)
        let t = Array(text)
        var pi = 0
        var ti = 0
        var starIndex = -1
        var matchIndex = 0
        while ti < t.count {
            if pi < p.count && p[pi] == t[ti] {
                pi += 1
                ti += 1
            } else if pi < p.count && p[pi] == "*" {
                starIndex = pi
                matchIndex = ti
                pi += 1
            } else if starIndex != -1 {
                pi = starIndex + 1
                matchIndex += 1
                ti = matchIndex
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" {
            pi += 1
        }
        return pi == p.count
    }

    private static func scriptRank(_ script: String) -> Int {
        let lowered = script.lowercased()
        if let exact = SCRIPT_PRIORITY.firstIndex(of: lowered) {
            return exact
        }
        if let prefixed = SCRIPT_PRIORITY.firstIndex(where: { lowered.hasPrefix($0 + ":") }) {
            return SCRIPT_PRIORITY.count + prefixed
        }
        return Int.max
    }

    static func sortScripts(_ scripts: [String]) -> [String] {
        scripts.sorted { lhs, rhs in
            let leftRank = scriptRank(lhs)
            let rightRank = scriptRank(rhs)
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }
    }
}
