import AppKit
import Foundation

/// 不再安装。运行中的 OpenInTerminal 是 `Sources/Tools/OpenInTerminal` 里的独立进程。
@MainActor
final class OpenInTerminalTool: CanopyPlugin {
    let id = "com.canopydeck.plugin.openinterminal"
    let displayName = "OpenInTerminal"

    private static let terminalField = "terminalBundleID"
    private static let editorField = "editorBundleID"
    private static let defaultTerminal = "dev.warp.Warp-Stable"
    private static let defaultEditor = "com.todesktop.230313mzl4w4u92"

    private struct AppChoice {
        let bundleID: String
        let label: String
    }

    private static let terminals: [AppChoice] = [
        AppChoice(bundleID: "com.apple.Terminal", label: "Terminal"),
        AppChoice(bundleID: defaultTerminal, label: "Warp")
    ]
    private static let editors: [AppChoice] = [
        AppChoice(bundleID: defaultEditor, label: "Cursor"),
        AppChoice(bundleID: "com.microsoft.VSCode", label: "VS Code"),
        AppChoice(bundleID: "dev.zed.Zed", label: "Zed"),
        AppChoice(bundleID: "com.apple.dt.Xcode", label: "Xcode")
    ]

    func activate(_ kernel: Kernel) {
        kernel.replaceCommands(owner: id, with: [
            command(id: "openInTerminal", title: "在终端打开", symbol: "terminal", shortcut: "ctrl+opt+t") { [weak self] context in
                await self?.openSingle(paths: context.paths, choices: Self.terminals, bundleID: self?.currentTerminal() ?? Self.defaultTerminal, useParentOfFile: true)
                    ?? "插件已停用"
            },
            command(id: "openInEditor", title: "在编辑器打开", symbol: "chevron.left.forwardslash.chevron.right", shortcut: "ctrl+opt+e") { [weak self] context in
                await self?.openSingle(paths: context.paths, choices: Self.editors, bundleID: self?.currentEditor() ?? Self.defaultEditor, useParentOfFile: false)
                    ?? "插件已停用"
            },
            command(id: "copyPath", title: "复制路径", symbol: "doc.on.doc", shortcut: "ctrl+opt+c") { context in
                Self.copy(context.paths)
            }
        ])
    }

    func deactivate() {
        Kernel.shared.replaceCommands(owner: id, with: [])
    }

    private func command(
        id: String,
        title: String,
        symbol: String,
        shortcut: String,
        perform: @escaping @MainActor (FinderContext) async -> String
    ) -> CommandContribution {
        CommandContribution(
            id: "\(self.id).\(id)",
            ownerID: self.id,
            title: title,
            systemImage: symbol,
            shortcut: shortcut,
            needsFinderTargets: true,
            perform: perform
        )
    }

    private func currentTerminal() -> String {
        selection(Self.terminalField, fallback: Self.defaultTerminal)
    }

    private func currentEditor() -> String {
        selection(Self.editorField, fallback: Self.defaultEditor)
    }

    private func selection(_ field: String, fallback: String) -> String {
        if let value = SettingsStore.shared.pluginPreferences(for: id)[field],
           case .selection(let bundleID) = value, !bundleID.isEmpty {
            return bundleID
        }
        return fallback
    }

    private func openSingle(
        paths: [String],
        choices: [AppChoice],
        bundleID: String,
        useParentOfFile: Bool
    ) async -> String {
        guard paths.count == 1, let path = paths.first else {
            return "请只选中一项"
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return "路径不存在"
        }
        let url: URL
        if useParentOfFile && !isDirectory.boolValue {
            url = URL(fileURLWithPath: path).deletingLastPathComponent()
        } else {
            url = URL(fileURLWithPath: path)
        }
        let label = choices.first { $0.bundleID == bundleID }?.label ?? bundleID
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return "未找到 \(label)"
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
        } catch {
            return "无法打开 \(label)"
        }
        return "已在 \(label) 打开 \(url.lastPathComponent)"
    }

    private static func copy(_ paths: [String]) -> String {
        guard !paths.isEmpty else { return "没有可复制的路径" }
        let text = paths.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            return "无法写入剪贴板"
        }
        if paths.count == 1, let only = paths.first {
            return only
        }
        return "已复制 \(paths.count) 个路径"
    }
}
