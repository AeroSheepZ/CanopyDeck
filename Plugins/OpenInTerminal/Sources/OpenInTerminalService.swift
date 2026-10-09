import AppKit
import CanopyPluginSPI
import Foundation

/// 在当前 Finder 目标上打开终端或编辑器，或把路径写入剪贴板。
///
/// 路径由宿主放进 `finderTargets`。本进程不向访达发 Apple Event。
final class OpenInTerminalService: CanopyPluginService, @unchecked Sendable {
    private static let PLUGIN_ID = "com.canopydeck.plugin.openinterminal"
    private static let TERMINAL_FIELD = "terminalBundleID"
    private static let EDITOR_FIELD = "editorBundleID"
    private static let DEFAULT_TERMINAL = "dev.warp.Warp-Stable"
    private static let DEFAULT_EDITOR = "com.todesktop.230313mzl4w4u92"
    private static let OPEN_TERMINAL = "openInTerminal"
    private static let OPEN_EDITOR = "openInEditor"
    private static let COPY_PATH = "copyPath"
    private static let SELECT_ONE = "请只选中一项"

    private struct AppChoice {
        let bundleID: String
        let label: String
    }

    private static let terminals: [AppChoice] = [
        AppChoice(bundleID: "com.apple.Terminal", label: "Terminal"),
        AppChoice(bundleID: DEFAULT_TERMINAL, label: "Warp")
    ]
    private static let editors: [AppChoice] = [
        AppChoice(bundleID: DEFAULT_EDITOR, label: "Cursor"),
        AppChoice(bundleID: "com.microsoft.VSCode", label: "VS Code"),
        AppChoice(bundleID: "dev.zed.Zed", label: "Zed"),
        AppChoice(bundleID: "com.apple.dt.Xcode", label: "Xcode")
    ]

    private let lock = NSLock()
    private var terminalBundleID = DEFAULT_TERMINAL
    private var editorBundleID = DEFAULT_EDITOR

    func setHost(_ host: (any PluginHost)?) {}

    func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
        guard apiVersion == CanopyPluginXPCConstants.currentAPIVersion else {
            throw CanopyPluginXPCError.versionMismatch
        }
        return PluginDescriptor(
            manifest: PluginManifest(
                id: Self.PLUGIN_ID,
                name: "OpenInTerminal",
                description: "打开当前访达目标，或复制它的路径",
                iconSystemName: "terminal",
                priority: .passiveStatus
            ),
            preferenceSchema: PreferenceSchema(fields: [
                .picker(
                    id: Self.TERMINAL_FIELD,
                    label: "终端",
                    options: Self.terminals.map { PreferenceOption(value: $0.bundleID, label: $0.label) },
                    defaultValue: Self.DEFAULT_TERMINAL
                ),
                .picker(
                    id: Self.EDITOR_FIELD,
                    label: "编辑器",
                    options: Self.editors.map { PreferenceOption(value: $0.bundleID, label: $0.label) },
                    defaultValue: Self.DEFAULT_EDITOR
                )
            ]),
            commands: [
                PluginCommand(
                    id: Self.OPEN_TERMINAL,
                    name: "在终端打开",
                    iconSystemName: "terminal",
                    description: "用所选终端打开当前访达目标",
                    shortcut: "ctrl+opt+t",
                    presentation: .toast,
                    contexts: [.finderTargets]
                ),
                PluginCommand(
                    id: Self.OPEN_EDITOR,
                    name: "在编辑器打开",
                    iconSystemName: "chevron.left.forwardslash.chevron.right",
                    description: "用所选编辑器打开当前访达目标",
                    shortcut: "ctrl+opt+e",
                    presentation: .toast,
                    contexts: [.finderTargets]
                ),
                PluginCommand(
                    id: Self.COPY_PATH,
                    name: "复制路径",
                    iconSystemName: "doc.on.doc",
                    description: "复制当前访达目标的路径",
                    shortcut: "ctrl+opt+c",
                    presentation: .toast,
                    contexts: [.finderTargets]
                )
            ],
            preferredExpandedSize: PluginSize(width: 360, height: 80),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
    }

    func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        let paths = (parameters[PluginCommandContext.finderTargets.rawValue] ?? "")
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        switch commandID {
        case Self.OPEN_TERMINAL:
            return await openSingle(paths: paths, choices: Self.terminals, bundleID: currentTerminal(), useParentOfFile: true)
        case Self.OPEN_EDITOR:
            return await openSingle(paths: paths, choices: Self.editors, bundleID: currentEditor(), useParentOfFile: false)
        case Self.COPY_PATH:
            return copy(paths)
        default:
            throw CanopyPluginXPCError.invalidResponse
        }
    }

    func perform(action: PluginAction) async throws -> PluginCommandResult {
        throw CanopyPluginXPCError.invalidResponse
    }

    func onExpand(displayID: UInt32) {}

    func onCollapse(displayID: UInt32) {}

    func shutdownRequest() {
        exit(0)
    }

    func applyPreferences(values: PluginPreferenceValues) {
        lock.lock()
        if let value = values[Self.TERMINAL_FIELD], case .selection(let bundleID) = value, !bundleID.isEmpty {
            terminalBundleID = bundleID
        }
        if let value = values[Self.EDITOR_FIELD], case .selection(let bundleID) = value, !bundleID.isEmpty {
            editorBundleID = bundleID
        }
        lock.unlock()
    }

    private func currentTerminal() -> String {
        lock.lock()
        defer { lock.unlock() }
        return terminalBundleID
    }

    private func currentEditor() -> String {
        lock.lock()
        defer { lock.unlock() }
        return editorBundleID
    }

    private func openSingle(
        paths: [String],
        choices: [AppChoice],
        bundleID: String,
        useParentOfFile: Bool
    ) async -> PluginCommandResult {
        guard paths.count == 1, let path = paths.first else {
            return PluginCommandResult(message: Self.SELECT_ONE)
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return PluginCommandResult(message: "路径不存在")
        }
        let url: URL
        if useParentOfFile && !isDirectory.boolValue {
            url = URL(fileURLWithPath: path).deletingLastPathComponent()
        } else {
            url = URL(fileURLWithPath: path)
        }
        let label = choices.first { $0.bundleID == bundleID }?.label ?? bundleID
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return PluginCommandResult(message: "未找到 \(label)")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
        } catch {
            return PluginCommandResult(message: "无法打开 \(label)")
        }
        return PluginCommandResult(message: "已在 \(label) 打开 \(url.lastPathComponent)")
    }

    private func copy(_ paths: [String]) -> PluginCommandResult {
        guard !paths.isEmpty else {
            return PluginCommandResult(message: "没有可复制的路径")
        }
        let text = paths.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            return PluginCommandResult(message: "无法写入剪贴板")
        }
        if paths.count == 1, let only = paths.first {
            return PluginCommandResult(message: only)
        }
        return PluginCommandResult(message: "已复制 \(paths.count) 个路径")
    }
}
