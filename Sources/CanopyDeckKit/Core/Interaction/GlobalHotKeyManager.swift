import AppKit
import Foundation

/// 强类型全局快捷键定义（消除 Primitive Obsession，规范化存储修饰键与按键字符）
public struct GlobalHotKey: Hashable, Sendable, CustomStringConvertible {
    public let keyChar: String
    public let modifiers: NSEvent.ModifierFlags
    public let rawRepresentation: String
    
    public var description: String { rawRepresentation }
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(rawRepresentation)
    }
    
    public static func == (lhs: GlobalHotKey, rhs: GlobalHotKey) -> Bool {
        lhs.rawRepresentation == rhs.rawRepresentation
    }
    
    /// 从字符串解析并规范化全局热键（如 "cmd+shift+k"）
    public init?(shortcut: String) {
        let components = shortcut.lowercased()
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        
        var modStrings: [String] = []
        var flags: NSEvent.ModifierFlags = []
        var key = ""
        
        for part in components {
            switch part {
            case "cmd", "command":
                modStrings.append("cmd")
                flags.insert(.command)
            case "shift":
                modStrings.append("shift")
                flags.insert(.shift)
            case "opt", "option", "alt":
                modStrings.append("opt")
                flags.insert(.option)
            case "ctrl", "control":
                modStrings.append("ctrl")
                flags.insert(.control)
            default:
                key = part
            }
        }
        
        guard !key.isEmpty, !flags.isEmpty else { return nil }
        
        modStrings.sort()
        self.keyChar = key
        self.modifiers = flags
        self.rawRepresentation = (modStrings + [key]).joined(separator: "+")
    }
    
    public init(keyChar: String, modifiers: NSEvent.ModifierFlags) {
        self.keyChar = keyChar.lowercased()
        self.modifiers = modifiers.intersection([.command, .shift, .option, .control])
        
        var modStrings: [String] = []
        if self.modifiers.contains(.command) { modStrings.append("cmd") }
        if self.modifiers.contains(.control) { modStrings.append("ctrl") }
        if self.modifiers.contains(.option) { modStrings.append("opt") }
        if self.modifiers.contains(.shift) { modStrings.append("shift") }
        modStrings.sort()
        self.rawRepresentation = (modStrings + [self.keyChar]).joined(separator: "+")
    }
}

/// 全局热键错误枚举（遵循 Fail-Fast 原则，冲突时原地暴露）
public enum GlobalHotKeyError: Error, Equatable, Sendable {
    case conflict(shortcut: String, existingPluginID: String)
    case invalidFormat(shortcut: String)
}

/// 全局快捷键管理器（B4 决策：命令入口全局热键注册、注销与冲突检测）
@MainActor
public final class GlobalHotKeyManager {
    public static let shared = GlobalHotKeyManager()
    
    private struct BindingEntry {
        let pluginID: String
        let commandID: String
        let hotKey: GlobalHotKey
        let action: () -> Void
    }
    
    /// 注册表：以强类型 GlobalHotKey 为键
    private var bindings: [GlobalHotKey: BindingEntry] = [:]
    
    init() {}
    
    /// 注册全局热键（强类型版本，Fail-Fast：检测到快捷键冲突时立即抛出错误，严禁后注册静默覆盖）
    public func register(
        hotKey: GlobalHotKey,
        pluginID: String,
        commandID: String,
        action: @escaping () -> Void
    ) throws {
        if let existing = bindings[hotKey] {
            throw GlobalHotKeyError.conflict(shortcut: hotKey.rawRepresentation, existingPluginID: existing.pluginID)
        }
        
        bindings[hotKey] = BindingEntry(
            pluginID: pluginID,
            commandID: commandID,
            hotKey: hotKey,
            action: action
        )
    }
    
    /// 注册全局热键（字符串便利版本）
    public func register(
        shortcut: String,
        pluginID: String,
        commandID: String,
        action: @escaping () -> Void
    ) throws {
        guard let hotKey = GlobalHotKey(shortcut: shortcut) else {
            throw GlobalHotKeyError.invalidFormat(shortcut: shortcut)
        }
        try register(hotKey: hotKey, pluginID: pluginID, commandID: commandID, action: action)
    }
    
    /// 注销单个热键（强类型版本）
    public func unregister(hotKey: GlobalHotKey) {
        bindings.removeValue(forKey: hotKey)
    }
    
    /// 注销单个热键（字符串便利版本）
    public func unregister(shortcut: String) {
        guard let hotKey = GlobalHotKey(shortcut: shortcut) else { return }
        unregister(hotKey: hotKey)
    }
    
    /// 按插件 ID 批量注销其所有热键（用于插件退出/崩溃/停用时的清理）
    public func unregisterCommands(forPluginID pluginID: String) {
        bindings = bindings.filter { $0.value.pluginID != pluginID }
    }
    
    /// 处理键盘按键事件（供 InteractionMonitor 在全局与本地 .keyDown 监听中调用）
    /// - Returns: true 表示事件命中热键并已处理；false 表示未命中，可继续交给后续逻辑（如 Esc 收起）
    public func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard let chars = event.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty else {
            return false
        }
        
        let eventModifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = GlobalHotKey(keyChar: chars, modifiers: eventModifiers)
        
        if let entry = bindings[key] {
            entry.action()
            return true
        }
        return false
    }
    
    /// 获取当前所有已注册热键清单（供测试与诊断）
    public var registeredShortcuts: [String] {
        bindings.keys.map(\.rawRepresentation).sorted()
    }
    
    /// 获取当前所有已注册强类型热键
    public var registeredHotKeys: [GlobalHotKey] {
        Array(bindings.keys)
    }
}
