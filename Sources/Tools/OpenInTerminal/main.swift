import AppKit
import CanopyToolWire
import Darwin
import Foundation

/// 确保 `NSWorkspace.open` 异步回调与超时定时器之间有且仅有一方回发结果。
final class OnceCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return false }
        completed = true
        return true
    }
}

enum OpenInTerminalToolMain {
    static let pluginID = "com.canopydeck.plugin.openinterminal"
    static let terminalField = "terminalBundleID"
    static let editorField = "editorBundleID"
    static let defaultTerminalFallback = "com.apple.Terminal"
    static let defaultEditorFallback = "com.apple.TextEdit"
    private static let MAX_BUNDLE_ID_BYTES = 256
    private static let MAX_APP_PATH_BYTES = 1_024
    private static let OPEN_TIMEOUT_SECONDS: TimeInterval = 15

    private static let terminalDefaultPriority: [String] = [
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.superlogical.rex",
        "org.alacritty",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        defaultTerminalFallback
    ]

    private static let editorDefaultPriority: [String] = [
        "com.todesktop.230313mzl4w4u92",
        "com.microsoft.VSCode",
        "com.google.antigravity",
        "ai.cromma.bees",
        "dev.zed.Zed",
        "com.exafunction.windsurf",
        "com.apple.dt.Xcode",
        defaultEditorFallback
    ]

    static func logWarning(_ message: String) {
        FileHandle.standardError.write(Data("[CanopyOpenInTerminal] \(message)\n".utf8))
    }

    static func isValidBundleID(_ raw: String) -> Bool {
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

    static func isValidSelection(_ raw: String) -> Bool {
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
        return isValidBundleID(raw)
    }

    private static func standardApplicationRoots() -> [String] {
        [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Applications", isDirectory: true)
                .path
        ]
    }

    private static func isBlockedBundlePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("/.trash/")
            || lower.contains("/.trashes/")
            || lower.contains("/apptranslocation/")
    }

    private static func isDepthOneAppInStandardRoots(
        _ url: URL,
        roots: [String] = standardApplicationRoots()
    ) -> Bool {
        guard url.isFileURL else { return false }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        let path = canonical.path
        guard canonical.pathExtension.lowercased() == "app",
              isValidSelection(path) else {
            return false
        }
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

    /// 校验并解析 `bundleID` 或 `.app` 绝对路径，拦截回收站、外置卷回收站、临时目录与无可执行文件的伪包。
    static func resolveSafeApplicationURL(for selection: String, requireStandardRoot: Bool = false) -> URL? {
        guard isValidSelection(selection) else { return nil }
        let candidateURL: URL?
        if selection.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: selection, isDirectory: true)
        } else {
            candidateURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: selection)
        }
        guard let url = candidateURL, url.isFileURL else { return nil }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        let path = canonical.path
        guard canonical.pathExtension.lowercased() == "app",
              isValidSelection(path),
              !isBlockedBundlePath(path),
              !requireStandardRoot || isDepthOneAppInStandardRoots(canonical),
              let bundle = Bundle(url: canonical),
              let bundleID = bundle.bundleIdentifier,
              isValidBundleID(bundleID),
              let executableURL = bundle.executableURL else {
            return nil
        }
        var st = stat()
        guard stat(executableURL.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            return nil
        }
        return canonical
    }

    static func resolveDefaultTerminal() -> String {
        for bundleID in terminalDefaultPriority where resolveSafeApplicationURL(for: bundleID, requireStandardRoot: true) != nil {
            return bundleID
        }
        return defaultTerminalFallback
    }

    static func resolveDefaultEditor() -> String {
        for bundleID in editorDefaultPriority where resolveSafeApplicationURL(for: bundleID, requireStandardRoot: true) != nil {
            return bundleID
        }
        return defaultEditorFallback
    }

    private static func appDisplayName(for bundleURL: URL) -> String {
        let bundle = Bundle(url: bundleURL)
        let candidates: [Any?] = [
            bundle?.localizedInfoDictionary?["CFBundleDisplayName"],
            bundle?.infoDictionary?["CFBundleDisplayName"],
            bundle?.localizedInfoDictionary?["CFBundleName"],
            bundle?.infoDictionary?["CFBundleName"]
        ]
        for candidate in candidates {
            if let raw = candidate as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed.lowercased().hasSuffix(".app") && trimmed.count > 4
                        ? String(trimmed.dropLast(4))
                        : trimmed
                }
            }
        }
        return bundleURL.deletingPathExtension().lastPathComponent
    }

    static func main() {
        let peer = ToolPeer.stdio()
        let state = ChoiceState()
        // 偏好 UI 由宿主「通用 → 工具偏好」按本机已安装应用动态渲染，值仍通过 .preferences 帧推送。
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("在终端打开", bundle: .module),
            commands: [
                ToolCommandSpec(id: "\(pluginID).openInTerminal", title: ProcessLocalization.string("在终端打开", bundle: .module), systemImage: "terminal", shortcut: "ctrl+opt+t", needsFinderTargets: true, finderPathUse: .parent),
                ToolCommandSpec(id: "\(pluginID).openInEditor", title: ProcessLocalization.string("在编辑器打开", bundle: .module), systemImage: "chevron.left.forwardslash.chevron.right", shortcut: "ctrl+opt+e", needsFinderTargets: true, finderPathUse: .item),
                ToolCommandSpec(id: "\(pluginID).copyPath", title: ProcessLocalization.string("复制路径", bundle: .module), systemImage: "doc.on.doc", shortcut: "ctrl+opt+c", needsFinderTargets: true, finderPathUse: .all)
            ],
            preferences: []
        )))
        while let message = peer.next() {
            switch message {
            case .preferences(let values):
                state.apply(values)
            case .perform(let requestID, let commandID, let paths):
                DispatchQueue.global().async {
                    performAsync(requestID: requestID, commandID: commandID, paths: paths, state: state, peer: peer)
                }
            case .shutdown:
                exit(0)
            default:
                break
            }
        }
    }

    private static func performAsync(
        requestID: String,
        commandID: String,
        paths: [String],
        state: ChoiceState,
        peer: ToolPeer
    ) {
        switch commandID {
        case "\(pluginID).openInTerminal":
            open(requestID: requestID, paths: paths, selection: state.terminal, useParentOfFile: true, peer: peer)
        case "\(pluginID).openInEditor":
            open(requestID: requestID, paths: paths, selection: state.editor, useParentOfFile: false, peer: peer)
        case "\(pluginID).copyPath":
            let outcome = copy(paths)
            peer.send(.result(requestID: requestID, message: outcome.message, items: [], isFailure: outcome.isFailure))
        default:
            peer.send(.result(requestID: requestID, message: ProcessLocalization.string("未知命令", bundle: .module), items: [], isFailure: true))
        }
    }

    private static func open(
        requestID: String,
        paths: [String],
        selection: String,
        useParentOfFile: Bool,
        peer: ToolPeer
    ) {
        guard paths.count == 1, let path = paths.first else {
            peer.send(.result(requestID: requestID, message: ProcessLocalization.string("请只选中一项", bundle: .module), items: [], isFailure: true))
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            peer.send(.result(requestID: requestID, message: ProcessLocalization.string("路径不存在", bundle: .module), items: [], isFailure: true))
            return
        }
        let url = useParentOfFile && !isDirectory.boolValue
            ? URL(fileURLWithPath: path).deletingLastPathComponent()
            : URL(fileURLWithPath: path)
        guard let appURL = resolveSafeApplicationURL(for: selection, requireStandardRoot: false) else {
            let label = selection.hasPrefix("/") ? URL(fileURLWithPath: selection).deletingPathExtension().lastPathComponent : selection
            peer.send(.result(requestID: requestID, message: ProcessLocalization.string("未找到 %@（可能未安装）", bundle: .module, label), items: [], isFailure: true))
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let completion = OnceCompletion()
        let appName = appDisplayName(for: appURL)
        DispatchQueue.global().asyncAfter(deadline: .now() + OPEN_TIMEOUT_SECONDS) {
            guard completion.tryClaim() else { return }
            peer.send(.result(
                requestID: requestID,
                message: ProcessLocalization.string("打开 %@ 超时", bundle: .module, appName),
                items: [],
                isFailure: true
            ))
        }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration) { _, error in
            guard completion.tryClaim() else { return }
            if let error {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("无法在 %@ 打开：%@", bundle: .module, appName, error.localizedDescription),
                    items: [],
                    isFailure: true
                ))
            } else {
                peer.send(.result(
                    requestID: requestID,
                    message: ProcessLocalization.string("已在 %@ 打开", bundle: .module, appName),
                    items: [],
                    isFailure: false
                ))
            }
        }
    }

    private static func copy(_ paths: [String]) -> (message: String, isFailure: Bool) {
        guard !paths.isEmpty else {
            return (ProcessLocalization.string("没有可复制的路径", bundle: .module), true)
        }
        let text = paths.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            return (ProcessLocalization.string("无法写入剪贴板", bundle: .module), true)
        }
        return (paths.count == 1 ? (paths.first ?? text) : ProcessLocalization.string("已复制 %lld 个路径", bundle: .module, paths.count), false)
    }
}

final class ChoiceState: @unchecked Sendable {
    private let lock = NSLock()
    private var configuredTerminalSelection: String?
    private var configuredEditorSelection: String?

    var terminal: String {
        lock.lock()
        let configured = configuredTerminalSelection
        lock.unlock()
        // 未配置时按需按标准应用根目录动态重算，避免启动期快照与运行期新装应用失配。
        return configured ?? OpenInTerminalToolMain.resolveDefaultTerminal()
    }

    var editor: String {
        lock.lock()
        let configured = configuredEditorSelection
        lock.unlock()
        return configured ?? OpenInTerminalToolMain.resolveDefaultEditor()
    }

    func apply(_ values: [String: ToolPref]) {
        lock.lock()
        defer { lock.unlock() }
        configuredTerminalSelection = resolveChoice(
            values[OpenInTerminalToolMain.terminalField],
            field: OpenInTerminalToolMain.terminalField
        )
        configuredEditorSelection = resolveChoice(
            values[OpenInTerminalToolMain.editorField],
            field: OpenInTerminalToolMain.editorField
        )
    }

    /// 接受任意合法 bundle ID 或 `.app` 绝对路径以支持重复 ID 与未索引自选应用。
    private func resolveChoice(
        _ pref: ToolPref?,
        field: String
    ) -> String? {
        guard let pref else {
            return nil
        }
        switch pref {
        case .selection(let value):
            if OpenInTerminalToolMain.isValidSelection(value) {
                return value
            }
            if !value.isEmpty {
                OpenInTerminalToolMain.logWarning("忽略非法偏好 \(field)=\(value)，已回落为默认探测")
            }
            return nil
        case .text(let value):
            if !value.isEmpty {
                OpenInTerminalToolMain.logWarning("忽略不支持的偏好类型 \(field)=text(\(value))，已回落为默认探测")
            }
            return nil
        case .bool, .number:
            OpenInTerminalToolMain.logWarning("忽略不支持的偏好类型 \(field)，已回落为默认探测")
            return nil
        }
    }
}

OpenInTerminalToolMain.main()
