import AppKit
import CanopyToolWire
import Darwin
import Foundation
import UniformTypeIdentifiers

/// 本机已探测到的可用终端或代码编辑器/IDE 应用元数据。
public struct DiscoveredApp: Identifiable, Equatable, Sendable {
    public let bundleID: String
    public let name: String
    public let url: URL

    public var id: String { bundleID }

    public init(bundleID: String, name: String, url: URL) {
        self.bundleID = bundleID
        self.name = name
        self.url = url
    }
}

/// 动态探测本机已安装的终端与代码编辑器/IDE（严禁输出未安装、软链逃逸、回收站或临时目录应用）。
public enum InstalledAppDiscovery {
    public static let OPEN_IN_TERMINAL_PLUGIN_ID = BuiltInPluginIDs.openInTerminal
    public static let TERMINAL_FIELD_ID = "terminalBundleID"
    public static let EDITOR_FIELD_ID = "editorBundleID"
    public static let DEFAULT_TERMINAL_BUNDLE_ID = "com.apple.Terminal"
    public static let DEFAULT_EDITOR_FALLBACK_BUNDLE_ID = "com.apple.TextEdit"
    private static let DEVELOPER_TOOLS_CATEGORY = "public.app-category.developer-tools"
    private static let JETBRAINS_PREFIX = "com.jetbrains."
    private static let JETBRAINS_TOOLBOX_BUNDLE_ID = "com.jetbrains.toolbox"
    private static let MAX_BUNDLE_ID_BYTES = 256
    private static let MAX_APP_PATH_BYTES = 1_024

    private static let knownTerminalBundleIDs: [String] = [
        "dev.warp.Warp-Stable",
        "dev.warp.Warp-Preview",
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.superlogical.rex",
        "org.alacritty",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "co.zeit.hyper",
        "org.tabby",
        "com.raphaelamorim.rio",
        "dev.commandline.waveterm",
        "com.termius-dmg.mac",
        "com.cmuxterm.app",
        DEFAULT_TERMINAL_BUNDLE_ID
    ]

    private static let knownEditorBundleIDs: [String] = [
        "com.todesktop.230313mzl4w4u92",
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.vscodium",
        "com.google.antigravity",
        "ai.cromma.bees",
        "dev.zed.Zed",
        "dev.zed.Zed-Preview",
        "com.exafunction.windsurf",
        "com.trae.app",
        "cn.trae.app",
        "com.sublimetext.4",
        "com.sublimetext.3",
        "com.apple.dt.Xcode",
        "com.panic.Nova",
        "com.barebones.bbedit",
        "com.coteditor.CotEditor",
        "com.macromates.TextMate",
        "com.google.android.studio",
        "com.jetbrains.fleet",
        "ide.micro.app.bytedance",
        DEFAULT_EDITOR_FALLBACK_BUNDLE_ID
    ]

    private static let terminalDefaultPriority: [String] = [
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.superlogical.rex",
        "org.alacritty",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        DEFAULT_TERMINAL_BUNDLE_ID
    ]

    private static let editorDefaultPriority: [String] = [
        "com.todesktop.230313mzl4w4u92",
        "com.microsoft.VSCode",
        "com.google.antigravity",
        "ai.cromma.bees",
        "dev.zed.Zed",
        "com.exafunction.windsurf",
        "com.apple.dt.Xcode",
        DEFAULT_EDITOR_FALLBACK_BUNDLE_ID
    ]

    public static func standardApplicationRoots() -> [String] {
        [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Applications", isDirectory: true)
                .path
        ]
    }

    /// 拦截大小写不敏感路径中的系统回收站、外置卷回收站与 AppTranslocation 临时目录。
    private static func isBlockedBundlePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("/.trash/")
            || lower.contains("/.trashes/")
            || lower.contains("/apptranslocation/")
    }

    /// 仅接受文件 URL 且解析符号链接后仍位于标准应用根目录一级位置的合法 `.app`。
    public static func isDepthOneAppInStandardRoots(
        _ url: URL,
        roots: [String] = standardApplicationRoots()
    ) -> Bool {
        guard url.isFileURL else { return false }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        guard canonical.pathExtension.lowercased() == "app",
              isValidSelectionToken(canonical.path) else {
            return false
        }
        let path = canonical.path
        return roots.contains { root in
            let normalizedRoot = URL(fileURLWithPath: root, isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
                .path
            let prefix = normalizedRoot.hasSuffix("/") ? normalizedRoot : normalizedRoot + "/"
            guard path.hasPrefix(prefix) else { return false }
            let remainder = path.dropFirst(prefix.count)
            return !remainder.isEmpty && !remainder.contains("/")
        }
    }

    /// 仅放行 ASCII `[A-Za-z0-9._-]`、首尾非点且不含连续点的合法 Bundle Identifier（拦截 C0/C1/Bidi/引号/斜杠）。
    public static func isValidBundleIdentifier(_ raw: String) -> Bool {
        guard !raw.isEmpty,
              raw.utf8.count <= MAX_BUNDLE_ID_BYTES,
              !raw.hasPrefix("."),
              !raw.hasSuffix("."),
              !raw.contains("..") else {
            return false
        }
        return raw.utf8.allSatisfy { byte in
            (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || (byte >= 0x30 && byte <= 0x39)
                || byte == 0x2E
                || byte == 0x2D
                || byte == 0x5F
        }
    }

    /// 拦截 C0/DEL/C1 控制字符与 Unicode 行/段分隔符、Bidi 覆盖与隔离字符。
    private static func isForbiddenPathScalar(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return value < 0x20
            || (value >= 0x7F && value <= 0x9F)
            || value == 0x061C
            || value == 0x200E
            || value == 0x200F
            || (value >= 0x2028 && value <= 0x202E)
            || (value >= 0x2066 && value <= 0x2069)
    }

    /// 支持标准 `bundleID` 或受控 `.app` 绝对路径（用于重复 ID 或尚未被 LaunchServices 索引的自选应用）。
    public static func isValidSelectionToken(_ raw: String) -> Bool {
        if raw.hasPrefix("/") {
            guard raw.utf8.count <= MAX_APP_PATH_BYTES,
                  !raw.unicodeScalars.contains(where: isForbiddenPathScalar) else {
                return false
            }
            let segments = raw.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            guard !segments.isEmpty,
                  segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                return false
            }
            let url = URL(fileURLWithPath: raw)
            guard url.pathExtension.lowercased() == "app" else {
                return false
            }
            let baseName = url.deletingPathExtension().lastPathComponent
            return !baseName.isEmpty && baseName != "." && baseName != ".."
        }
        return isValidBundleIdentifier(raw)
    }

    /// 若 LaunchServices 对该 `bundleID` 的默认解析路径与目标一致则存 `bundleID`（便携）；否则存规范化 `.app` 路径防撞键。
    public static func selectionToken(for app: DiscoveredApp) -> String {
        let canonicalApp = app.url.resolvingSymlinksInPath().standardizedFileURL.path
        if let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID),
           resolved.resolvingSymlinksInPath().standardizedFileURL.path == canonicalApp {
            return app.bundleID
        }
        return canonicalApp
    }

    public static func resolveSelection(_ raw: String) -> DiscoveredApp? {
        guard isValidSelectionToken(raw) else { return nil }
        if raw.hasPrefix("/") {
            return app(at: URL(fileURLWithPath: raw, isDirectory: true), requireStandardRoot: false)
        }
        return app(forBundleID: raw, requireStandardRoot: false)
    }

    /// 验证目标 `.app` 为真实文件包、非回收站/AppTranslocation、可选要求标准根目录一级、且具可执行普通文件。
    public static func isSafeApplicationBundle(
        at url: URL,
        requireStandardRoot: Bool,
        roots: [String] = standardApplicationRoots()
    ) -> Bool {
        guard url.isFileURL else { return false }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        let path = canonical.path
        guard canonical.pathExtension.lowercased() == "app",
              isValidSelectionToken(path),
              !isBlockedBundlePath(path) else {
            return false
        }
        if requireStandardRoot && !isDepthOneAppInStandardRoots(canonical, roots: roots) {
            return false
        }
        guard let bundle = Bundle(url: canonical),
              let bundleID = bundle.bundleIdentifier,
              isValidBundleIdentifier(bundleID),
              let executableURL = bundle.executableURL else {
            return false
        }
        return isExecutableRegularFile(at: executableURL.path)
    }

    private static func isExecutableRegularFile(at path: String) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    /// 从 Info.plist 读取真实应用名（避开 `FileManager.displayName` 的本地化别名与 `.app` 后缀）。
    public static func displayName(forAppAt url: URL) -> String {
        displayName(for: Bundle(url: url), url: url)
    }

    private static func displayName(for bundle: Bundle?, url: URL) -> String {
        let candidates: [Any?] = [
            bundle?.localizedInfoDictionary?["CFBundleDisplayName"],
            bundle?.infoDictionary?["CFBundleDisplayName"],
            bundle?.localizedInfoDictionary?["CFBundleName"],
            bundle?.infoDictionary?["CFBundleName"]
        ]
        for candidate in candidates {
            if let raw = candidate as? String {
                let normalized = stripAppSuffix(raw.trimmingCharacters(in: .whitespacesAndNewlines))
                if !normalized.isEmpty {
                    return normalized
                }
            }
        }
        return stripAppSuffix(url.deletingPathExtension().lastPathComponent)
    }

    public static func app(forBundleID bundleID: String, requireStandardRoot: Bool = false) -> DiscoveredApp? {
        guard isValidBundleIdentifier(bundleID),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        return app(at: url, requireStandardRoot: requireStandardRoot)
    }

    public static func app(at url: URL, requireStandardRoot: Bool = false) -> DiscoveredApp? {
        guard url.isFileURL else { return nil }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        let roots = standardApplicationRoots()
        guard isSafeApplicationBundle(at: canonical, requireStandardRoot: requireStandardRoot, roots: roots),
              let bundle = Bundle(url: canonical),
              let bundleID = bundle.bundleIdentifier else {
            return nil
        }
        return DiscoveredApp(bundleID: bundleID, name: displayName(for: bundle, url: canonical), url: canonical)
    }

    public static func discoverTerminals() -> [DiscoveredApp] {
        let roots = standardApplicationRoots()
        var byID: [String: DiscoveredApp] = [:]

        func insertIfValid(_ app: DiscoveredApp) {
            guard isValidBundleIdentifier(app.bundleID), byID[app.bundleID] == nil else { return }
            byID[app.bundleID] = app
        }

        // 不查询 com.apple.terminal.shell-script（继承 public.plain-text 会误拉进浏览器与笔记应用）。
        for url in NSWorkspace.shared.urlsForApplications(toOpen: .unixExecutable) where isDepthOneAppInStandardRoots(url, roots: roots) {
            if let found = app(at: url, requireStandardRoot: true) {
                insertIfValid(found)
            }
        }
        for scheme in ["ssh", "x-man-page"] {
            guard let sampleURL = URL(string: "\(scheme)://x") else { continue }
            for url in NSWorkspace.shared.urlsForApplications(toOpen: sampleURL) where isDepthOneAppInStandardRoots(url, roots: roots) {
                if let found = app(at: url, requireStandardRoot: true) {
                    insertIfValid(found)
                }
            }
        }
        for bundleID in knownTerminalBundleIDs {
            if let found = app(forBundleID: bundleID, requireStandardRoot: true) {
                insertIfValid(found)
            }
        }

        return byID.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    public static func discoverEditors(excludingTerminals: Set<String>? = nil) -> [DiscoveredApp] {
        let roots = standardApplicationRoots()
        let terminalIDs = excludingTerminals ?? Set(discoverTerminals().map(\.bundleID))
        var byID: [String: DiscoveredApp] = [:]

        func insertIfValid(_ candidate: DiscoveredApp) {
            guard isValidBundleIdentifier(candidate.bundleID),
                  !terminalIDs.contains(candidate.bundleID),
                  byID[candidate.bundleID] == nil else {
                return
            }
            byID[candidate.bundleID] = candidate
        }

        // 仅接受同时属于 developer-tools 分类并能打开源码类型的应用，避免误收浏览器、笔记或非编辑工具。
        let codeTypes: [UTType] = [.sourceCode, .swiftSource, .json, .shellScript]
        for type in codeTypes {
            for url in NSWorkspace.shared.urlsForApplications(toOpen: type) where isDepthOneAppInStandardRoots(url, roots: roots) {
                let canonical = url.resolvingSymlinksInPath().standardizedFileURL
                let plistURL = canonical.appendingPathComponent("Contents/Info.plist", isDirectory: false)
                guard let plist = NSDictionary(contentsOf: plistURL),
                      (plist["LSApplicationCategoryType"] as? String) == DEVELOPER_TOOLS_CATEGORY,
                      let found = app(at: canonical, requireStandardRoot: true) else {
                    continue
                }
                insertIfValid(found)
            }
        }

        // 先轻量读取 Info.plist 的 CFBundleIdentifier 筛选 JetBrains IDE，避免对百余个无关 .app 构造 Bundle。
        let fileManager = FileManager.default
        for root in roots {
            guard let names = try? fileManager.contentsOfDirectory(atPath: root) else { continue }
            for name in names where name.lowercased().hasSuffix(".app") {
                let url = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(name, isDirectory: true)
                let plistURL = url.appendingPathComponent("Contents/Info.plist", isDirectory: false)
                guard let plist = NSDictionary(contentsOf: plistURL),
                      let bundleID = plist["CFBundleIdentifier"] as? String,
                      bundleID.hasPrefix(JETBRAINS_PREFIX),
                      bundleID != JETBRAINS_TOOLBOX_BUNDLE_ID,
                      let found = app(at: url, requireStandardRoot: true) else {
                    continue
                }
                insertIfValid(found)
            }
        }

        for bundleID in knownEditorBundleIDs {
            if let found = app(forBundleID: bundleID, requireStandardRoot: true) {
                insertIfValid(found)
            }
        }

        return byID.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    public static func defaultTerminalBundleID(from apps: [DiscoveredApp]) -> String {
        for candidate in terminalDefaultPriority where apps.contains(where: { $0.bundleID == candidate }) {
            return candidate
        }
        return apps.first?.bundleID ?? DEFAULT_TERMINAL_BUNDLE_ID
    }

    public static func defaultEditorBundleID(from apps: [DiscoveredApp]) -> String {
        for candidate in editorDefaultPriority where apps.contains(where: { $0.bundleID == candidate }) {
            return candidate
        }
        return DEFAULT_EDITOR_FALLBACK_BUNDLE_ID
    }

    private static func stripAppSuffix(_ raw: String) -> String {
        if raw.lowercased().hasSuffix(".app"), raw.count > 4 {
            return String(raw.dropLast(4))
        }
        return raw
    }
}
