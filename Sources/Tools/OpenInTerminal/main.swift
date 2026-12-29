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
    static let defaultTerminal = "com.apple.Terminal"
    static let defaultEditor = "com.todesktop.230313mzl4w4u92"

    private struct AppOption {
        let bundleID: String
        let label: String
    }

    private struct PreferenceConfig {
        let fields: [ToolPreferenceField]
        let defaultTerminal: String
        let defaultEditor: String
    }

    private static let terminals: [AppOption] = [
        AppOption(bundleID: defaultTerminal, label: "Terminal"),
        AppOption(bundleID: "dev.warp.Warp-Stable", label: "Warp"),
        AppOption(bundleID: "com.mitchellh.ghostty", label: "Ghostty"),
        AppOption(bundleID: "com.googlecode.iterm2", label: "iTerm2")
    ]
    private static let editors: [AppOption] = [
        AppOption(bundleID: defaultEditor, label: "Cursor"),
        AppOption(bundleID: "com.microsoft.VSCode", label: "VS Code"),
        AppOption(bundleID: "dev.zed.Zed", label: "Zed"),
        AppOption(bundleID: "com.apple.dt.Xcode", label: "Xcode")
    ]
    static let validTerminalIDs = Set(terminals.map(\.bundleID))
    static let validEditorIDs = Set(editors.map(\.bundleID))

    static func logWarning(_ message: String) {
        FileHandle.standardError.write(Data("[CanopyOpenInTerminal] \(message)\n".utf8))
    }

    /// 启动时检测候选应用安装态，并据此确定默认选项与未安装标注。
    private static func resolvePreferenceConfig() -> PreferenceConfig {
        let installedTerminals = Set(terminals.map(\.bundleID).filter(isInstalled))
        let installedEditors = Set(editors.map(\.bundleID).filter(isInstalled))
        let resolvedTerminal = terminals.first { installedTerminals.contains($0.bundleID) }?.bundleID ?? defaultTerminal
        let resolvedEditor = editors.first { installedEditors.contains($0.bundleID) }?.bundleID ?? defaultEditor
        let fields: [ToolPreferenceField] = [
            .picker(
                id: terminalField,
                label: ProcessLocalization.string("终端", bundle: .module),
                options: preferenceOptions(from: terminals, installed: installedTerminals),
                defaultValue: resolvedTerminal
            ),
            .picker(
                id: editorField,
                label: ProcessLocalization.string("编辑器", bundle: .module),
                options: preferenceOptions(from: editors, installed: installedEditors),
                defaultValue: resolvedEditor
            )
        ]
        return PreferenceConfig(
            fields: fields,
            defaultTerminal: resolvedTerminal,
            defaultEditor: resolvedEditor
        )
    }

    private static func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    private static func preferenceOptions(from options: [AppOption], installed: Set<String>) -> [ToolPreferenceOption] {
        options.map { option in
            let label = installed.contains(option.bundleID)
                ? option.label
                : ProcessLocalization.string("%@（未安装）", bundle: .module, option.label)
            return ToolPreferenceOption(value: option.bundleID, label: label)
        }
    }

    private static func appDisplayName(for bundleID: String) -> String {
        if let option = (terminals + editors).first(where: { $0.bundleID == bundleID }) {
            return "\(option.label) (\(bundleID))"
        }
        return bundleID
    }

    static func main() {
        let peer = ToolPeer.stdio()
        let config = resolvePreferenceConfig()
        let state = ChoiceState(
            terminalID: config.defaultTerminal,
            editorID: config.defaultEditor
        )
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("在终端打开", bundle: .module),
            commands: [
                ToolCommandSpec(id: "\(pluginID).openInTerminal", title: ProcessLocalization.string("在终端打开", bundle: .module), systemImage: "terminal", shortcut: "ctrl+opt+t", needsFinderTargets: true, finderPathUse: .parent),
                ToolCommandSpec(id: "\(pluginID).openInEditor", title: ProcessLocalization.string("在编辑器打开", bundle: .module), systemImage: "chevron.left.forwardslash.chevron.right", shortcut: "ctrl+opt+e", needsFinderTargets: true, finderPathUse: .item),
                ToolCommandSpec(id: "\(pluginID).copyPath", title: ProcessLocalization.string("复制路径", bundle: .module), systemImage: "doc.on.doc", shortcut: "ctrl+opt+c", needsFinderTargets: true, finderPathUse: .all)
            ],
            preferences: config.fields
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
            return (ProcessLocalization.string("未找到 %@（可能未安装）", bundle: .module, appDisplayName(for: bundleID)), true)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let box = OpenOutcome()
        let semaphore = DispatchSemaphore(value: 0)
        let appName = (terminals + editors).first(where: { $0.bundleID == bundleID })?.label
            ?? appURL.deletingPathExtension().lastPathComponent
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration) { _, error in
            if let error {
                box.text = ProcessLocalization.string("无法在 %@ 打开：%@", bundle: .module, appName, error.localizedDescription)
                box.isFailure = true
            } else {
                box.text = ProcessLocalization.string("已在 %@ 打开", bundle: .module, appName)
                box.isFailure = false
            }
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
    private let defaultTerminalID: String
    private let defaultEditorID: String
    private var terminalID: String
    private var editorID: String

    init(terminalID: String, editorID: String) {
        self.defaultTerminalID = terminalID
        self.defaultEditorID = editorID
        self.terminalID = terminalID
        self.editorID = editorID
    }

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
        terminalID = resolveChoice(
            values[OpenInTerminalToolMain.terminalField],
            field: OpenInTerminalToolMain.terminalField,
            allowedIDs: OpenInTerminalToolMain.validTerminalIDs,
            defaultID: defaultTerminalID
        )
        editorID = resolveChoice(
            values[OpenInTerminalToolMain.editorField],
            field: OpenInTerminalToolMain.editorField,
            allowedIDs: OpenInTerminalToolMain.validEditorIDs,
            defaultID: defaultEditorID
        )
    }

    /// 仅接受候选列表内的 .selection 值，与设置页 options.contains 保持一致；未知旧值记录警告并回落默认项。
    private func resolveChoice(
        _ pref: ToolPref?,
        field: String,
        allowedIDs: Set<String>,
        defaultID: String
    ) -> String {
        guard let pref else {
            return defaultID
        }
        switch pref {
        case .selection(let bundleID):
            guard !bundleID.isEmpty else {
                return defaultID
            }
            if allowedIDs.contains(bundleID) {
                return bundleID
            }
            OpenInTerminalToolMain.logWarning("忽略未知偏好 \(field)=\(bundleID)，已回落为 \(defaultID)")
            return defaultID
        case .text(let value):
            if !value.isEmpty {
                OpenInTerminalToolMain.logWarning("忽略不支持的偏好类型 \(field)=text(\(value))，已回落为 \(defaultID)")
            }
            return defaultID
        case .bool, .number:
            OpenInTerminalToolMain.logWarning("忽略不支持的偏好类型 \(field)，已回落为 \(defaultID)")
            return defaultID
        }
    }
}

OpenInTerminalToolMain.main()
