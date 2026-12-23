import AppKit
import CanopyToolWire
import Foundation

final class OpenOutcome: @unchecked Sendable {
    var text = ProcessLocalization.string("无法打开", bundle: .module)
    var isFailure = true
}

enum OpenInTerminalToolMain {
    static let pluginID = "com.canopydeck.plugin.openinterminal"
    static let terminalField = "terminalBundleID"
    static let editorField = "editorBundleID"
    static let defaultTerminal = "dev.warp.Warp-Stable"
    static let defaultEditor = "com.todesktop.230313mzl4w4u92"

    private struct AppOption {
        let bundleID: String
        let label: String
    }

    private static let terminals: [AppOption] = [
        AppOption(bundleID: "com.apple.Terminal", label: "Terminal"),
        AppOption(bundleID: defaultTerminal, label: "Warp")
    ]
    private static let editors: [AppOption] = [
        AppOption(bundleID: defaultEditor, label: "Cursor"),
        AppOption(bundleID: "com.microsoft.VSCode", label: "VS Code"),
        AppOption(bundleID: "dev.zed.Zed", label: "Zed"),
        AppOption(bundleID: "com.apple.dt.Xcode", label: "Xcode")
    ]

    private static var preferenceFields: [ToolPreferenceField] {
        [
            .picker(
                id: terminalField,
                label: ProcessLocalization.string("终端", bundle: .module),
                options: terminals.map { ToolPreferenceOption(value: $0.bundleID, label: $0.label) },
                defaultValue: defaultTerminal
            ),
            .picker(
                id: editorField,
                label: ProcessLocalization.string("编辑器", bundle: .module),
                options: editors.map { ToolPreferenceOption(value: $0.bundleID, label: $0.label) },
                defaultValue: defaultEditor
            )
        ]
    }

    static func main() {
        ProcessLocalization.bootstrapFromEnvironment()
        let peer = ToolPeer.stdio()
        let state = ChoiceState()
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("在终端打开", bundle: .module),
            commands: [
                ToolCommandSpec(id: "\(pluginID).openInTerminal", title: ProcessLocalization.string("在终端打开", bundle: .module), systemImage: "terminal", shortcut: "ctrl+opt+t", needsFinderTargets: true, finderPathUse: .parent),
                ToolCommandSpec(id: "\(pluginID).openInEditor", title: ProcessLocalization.string("在编辑器打开", bundle: .module), systemImage: "chevron.left.forwardslash.chevron.right", shortcut: "ctrl+opt+e", needsFinderTargets: true, finderPathUse: .item),
                ToolCommandSpec(id: "\(pluginID).copyPath", title: ProcessLocalization.string("复制路径", bundle: .module), systemImage: "doc.on.doc", shortcut: "ctrl+opt+c", needsFinderTargets: true, finderPathUse: .all)
            ],
            preferences: preferenceFields
        )))
        while let message = peer.next() {
            switch message {
            case .preferences(let values):
                state.apply(values)
            case .perform(let requestID, let commandID, let paths):
                DispatchQueue.global().async {
                    let outcome = performSync(commandID, paths: paths, state: state)
                    peer.send(.result(requestID: requestID, message: outcome.message, items: [], isFailure: outcome.isFailure))
                }
            case .shutdown:
                exit(0)
            default:
                break
            }
        }
    }

    private static func performSync(_ commandID: String, paths: [String], state: ChoiceState) -> (message: String, isFailure: Bool) {
        switch commandID {
        case "\(pluginID).openInTerminal":
            return open(paths: paths, bundleID: state.terminal, useParentOfFile: true)
        case "\(pluginID).openInEditor":
            return open(paths: paths, bundleID: state.editor, useParentOfFile: false)
        case "\(pluginID).copyPath":
            return copy(paths)
        default:
            return (ProcessLocalization.string("未知命令", bundle: .module), true)
        }
    }

    private static func open(paths: [String], bundleID: String, useParentOfFile: Bool) -> (message: String, isFailure: Bool) {
        guard paths.count == 1, let path = paths.first else {
            return (ProcessLocalization.string("请只选中一项", bundle: .module), true)
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return (ProcessLocalization.string("路径不存在", bundle: .module), true)
        }
        let url = useParentOfFile && !isDirectory.boolValue
            ? URL(fileURLWithPath: path).deletingLastPathComponent()
            : URL(fileURLWithPath: path)
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return (ProcessLocalization.string("未找到 %@", bundle: .module, bundleID), true)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let box = OpenOutcome()
        let semaphore = DispatchSemaphore(value: 0)
        let name = url.lastPathComponent
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration) { _, error in
            box.text = error == nil ? ProcessLocalization.string("已在 %@ 打开", bundle: .module, name) : ProcessLocalization.string("无法打开", bundle: .module)
            box.isFailure = (error != nil)
            semaphore.signal()
        }
        semaphore.wait()
        return (box.text, box.isFailure)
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
    private var terminalID = OpenInTerminalToolMain.defaultTerminal
    private var editorID = OpenInTerminalToolMain.defaultEditor

    var terminal: String {
        lock.lock()
        defer { lock.unlock() }
        return terminalID
    }

    var editor: String {
        lock.lock()
        defer { lock.unlock() }
        return editorID
    }

    func apply(_ values: [String: ToolPref]) {
        lock.lock()
        defer { lock.unlock() }
        if case .selection(let bundleID)? = values[OpenInTerminalToolMain.terminalField], !bundleID.isEmpty {
            terminalID = bundleID
        }
        if case .text(let bundleID)? = values[OpenInTerminalToolMain.terminalField], !bundleID.isEmpty {
            terminalID = bundleID
        }
        if case .selection(let bundleID)? = values[OpenInTerminalToolMain.editorField], !bundleID.isEmpty {
            editorID = bundleID
        }
        if case .text(let bundleID)? = values[OpenInTerminalToolMain.editorField], !bundleID.isEmpty {
            editorID = bundleID
        }
    }
}

OpenInTerminalToolMain.main()
