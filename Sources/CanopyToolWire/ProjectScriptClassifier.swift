import Foundation

/// 项目脚本语义分类（展示顺序即声明顺序），避免无意义的「其他命令」折叠分组。
public enum ProjectScriptCategory: String, CaseIterable, Sendable {
    case dev
    case build
    case check
    case general
}

/// 统一的项目脚本分类、排序与默认命令解析规则，供 `ProjectScanner`、L2 面板与 L3 工作台共用唯一真源。
public enum ProjectScriptClassifier {
    /// 常用启动脚本排序优先级，其余脚本按字母序跟在后面。
    public static let LAUNCH_SCRIPT_PRIORITY: [String] = [
        "dev", "start", "serve", "preview", "storybook", "watch"
    ]

    private static let DEV_TOKENS: Set<String> = Set(LAUNCH_SCRIPT_PRIORITY + ["run"])
    private static let BUILD_TOKENS: Set<String> = [
        "build", "bundle", "compile", "dist", "pack", "package", "release", "export", "deploy", "docker"
    ]
    private static let CHECK_TOKENS: Set<String> = [
        "test", "spec", "e2e", "unit", "lint", "eslint", "prettier", "format", "fmt",
        "typecheck", "type-check", "check", "tsc", "verify", "analyze"
    ]

    public static func scriptRank(_ script: String) -> Int {
        let lowered = script.lowercased()
        if let exact = LAUNCH_SCRIPT_PRIORITY.firstIndex(of: lowered) {
            return exact
        }
        if let prefixed = LAUNCH_SCRIPT_PRIORITY.firstIndex(where: { lowered.hasPrefix($0 + ":") || lowered.hasPrefix($0 + "-") }) {
            return LAUNCH_SCRIPT_PRIORITY.count + prefixed
        }
        return Int.max
    }

    public static func isLaunchScript(_ script: String) -> Bool {
        scriptRank(script) != Int.max
    }

    private static let DAEMON_TASK_TOKENS: Set<String> = [
        "watch", "serve", "dev", "start", "storybook", "preview", "up", "run", "compose"
    ]

    /// 打包、构建、测试与检查类脚本视为一次性任务（排除 watch/serve/dev/preview/up/run/compose 及 test:ui 等常驻服务脚本），退出码为 0 时保留完成记录供查看耗时与日志。
    public static func isOneShotTask(_ script: String, packageManager: PackageManagerKind = .npm) -> Bool {
        if packageManager == .custom { return false }
        let lowered = script.lowercased()
        let tokens = lowered.split { $0 == ":" || $0 == "-" || $0 == "_" }.map(String.init)
        if tokens.contains(where: { DAEMON_TASK_TOKENS.contains($0) }) {
            return false
        }
        let kind = category(for: script)
        if kind == .check && tokens.contains("ui") {
            return false
        }
        if kind == .build && tokens.contains("docker") && !tokens.contains(where: { $0 == "build" || $0 == "pack" || $0 == "package" }) {
            return false
        }
        return kind == .build || kind == .check
    }

    public static func hasLaunchScript(_ project: ProjectSummary) -> Bool {
        project.packageManager == .custom || project.scripts.contains(where: isLaunchScript)
    }

    /// 按 `:`, `-`, `_` 分词识别脚本类别（如 `dev:mp-weixin` -> `.dev`，`build:prod` -> `.build`，`developer` -> `.general`）。
    public static func category(for script: String) -> ProjectScriptCategory {
        let lowered = script.lowercased()
        if CHECK_TOKENS.contains(lowered) { return .check }
        if BUILD_TOKENS.contains(lowered) { return .build }
        if DEV_TOKENS.contains(lowered) { return .dev }

        let tokens = lowered.split { $0 == ":" || $0 == "-" || $0 == "_" }.map(String.init)
        guard !tokens.isEmpty else { return .general }

        if let first = tokens.first {
            if DEV_TOKENS.contains(first) { return .dev }
            if BUILD_TOKENS.contains(first) { return .build }
            if CHECK_TOKENS.contains(first) { return .check }
        }
        if tokens.contains(where: { BUILD_TOKENS.contains($0) }) { return .build }
        if tokens.contains(where: { CHECK_TOKENS.contains($0) }) { return .check }
        if tokens.contains(where: { DEV_TOKENS.contains($0) }) { return .dev }
        return .general
    }

    public static func sortScripts(_ scripts: [String]) -> [String] {
        scripts.sorted { lhs, rhs in
            let leftRank = scriptRank(lhs)
            let rightRank = scriptRank(rhs)
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            let order = lhs.localizedCaseInsensitiveCompare(rhs)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return lhs < rhs
        }
    }

    /// 按语义类别分组（仅返回非空分组，组内保持原有排序）；自定义服务统一归入开发命令。
    public static func grouped(for project: ProjectSummary) -> [(category: ProjectScriptCategory, scripts: [String])] {
        if project.packageManager == .custom {
            return project.scripts.isEmpty ? [] : [(.dev, project.scripts)]
        }
        var buckets: [ProjectScriptCategory: [String]] = [:]
        for script in project.scripts {
            buckets[category(for: script), default: []].append(script)
        }
        return ProjectScriptCategory.allCases.compactMap { category in
            guard let items = buckets[category], !items.isEmpty else { return nil }
            return (category, items)
        }
    }

    /// 解析项目默认命令：优先使用用户上次运行或显式指定的脚本，若已从 `package.json` 删除则回退首项。
    public static func defaultScript(for project: ProjectSummary, preferredByProject: [String: String]) -> String? {
        if let saved = preferredByProject[project.id], project.scripts.contains(saved) {
            return saved
        }
        return project.scripts.first
    }
}
