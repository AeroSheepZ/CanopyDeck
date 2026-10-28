import AppKit
import Carbon.HIToolbox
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
    
    /// 键帽符号。顺序为控制、选项、上档、命令，主键单字符大写。
    public var keycapSymbols: [String] {
        var symbols: [String] = []
        if modifiers.contains(.control) { symbols.append("⌃") }
        if modifiers.contains(.option) { symbols.append("⌥") }
        if modifiers.contains(.shift) { symbols.append("⇧") }
        if modifiers.contains(.command) { symbols.append("⌘") }
        symbols.append(keyChar == "space" ? String(localized: "空格", bundle: .module) : (keyChar.count == 1 ? keyChar.uppercased() : keyChar))
        return symbols
    }

    /// 空格键的 `NSEvent.keyCode`。与 Carbon `kVK_Space` 相同
    public static let SPACE_KEY_CODE: UInt16 = 49

    /// 从一次按键事件做快捷键。只有修饰键、或主键不在可注册集合里时返回 nil
    public init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard !flags.isEmpty else { return nil }
        let key: String
        if event.keyCode == Self.SPACE_KEY_CODE {
            key = "space"
        } else {
            guard let raw = event.charactersIgnoringModifiers?.lowercased(), raw.count == 1,
                  let character = raw.first, character.isLetter || character.isNumber else {
                return nil
            }
            key = String(character)
        }
        self.init(keyChar: key, modifiers: flags)
    }
}

/// 全局热键错误枚举（遵循 Fail-Fast 原则，冲突时原地暴露）
public enum GlobalHotKeyError: Error, Equatable, Sendable {
    case conflict(shortcut: String, existingPluginID: String)
    case invalidFormat(shortcut: String)
    case systemRegistrationFailed(shortcut: String)

    /// 设置页冲突卡和命令行共用这一份文案
    public func presentedCopy(ownerName: (String) -> String) -> (title: String, detail: String) {
        switch self {
        case .conflict(let shortcut, let existingPluginID):
            return (
                String(localized: "快捷键 \(shortcut) 冲突", bundle: .module),
                {
                    let owner = ownerName(existingPluginID)
                    return String(localized: "已被 \(owner) 占用。点快捷键可以改成别的组合", bundle: .module)
                }()
            )
        case .invalidFormat(let shortcut):
            return (
                String(localized: "快捷键 \(shortcut) 格式无效", bundle: .module),
                String(localized: "必须包含修饰键，以及字母、数字或空格", bundle: .module)
            )
        case .systemRegistrationFailed(let shortcut):
            return (
                String(localized: "快捷键 \(shortcut) 注册失败", bundle: .module),
                String(localized: "系统拒绝了这次热键占用，命令仍可从启动器或当前插件的耳翼触发", bundle: .module)
            )
        }
    }
}

/// 全局快捷键管理器（B4 决策：命令入口全局热键注册、注销与冲突检测）
@MainActor
public final class GlobalHotKeyManager {
    public static let shared = GlobalHotKeyManager(installsSystemHotKeys: true)
    
    private struct BindingEntry {
        let pluginID: String
        let commandID: String
        let hotKey: GlobalHotKey
        let action: () -> Void
        var carbonID: UInt32?
    }
    
    /// 注册表：以强类型 GlobalHotKey 为键
    private var bindings: [GlobalHotKey: BindingEntry] = [:]
    private var carbonRefs: [UInt32: EventHotKeyRef] = [:]
    private var nextCarbonID: UInt32 = 1
    private var handlerInstalled = false
    private let installsSystemHotKeys: Bool
    private static let CARBON_SIGNATURE: OSType = 0x43444B48
    
    /// 测试构造不向系统注册，避免单元测试占用真实热键。生产单例会注册并吞键。
    init(installsSystemHotKeys: Bool = false) {
        self.installsSystemHotKeys = installsSystemHotKeys
    }
    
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
        if installsSystemHotKeys {
            try installSystemHotKey(hotKey)
        }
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
        if let carbonID = bindings[hotKey]?.carbonID, let ref = carbonRefs.removeValue(forKey: carbonID) {
            UnregisterEventHotKey(ref)
        }
        bindings.removeValue(forKey: hotKey)
    }
    
    /// 注销单个热键（字符串便利版本）
    public func unregister(shortcut: String) {
        guard let hotKey = GlobalHotKey(shortcut: shortcut) else { return }
        unregister(hotKey: hotKey)
    }
    
    /// 这条热键当前属于谁。没有登记时返回 nil
    public func owner(of hotKey: GlobalHotKey) -> (pluginID: String, commandID: String)? {
        guard let entry = bindings[hotKey] else { return nil }
        return (entry.pluginID, entry.commandID)
    }

    /// 按插件 ID 批量注销其所有热键（用于插件退出/崩溃/停用时的清理）
    public func unregisterCommands(forPluginID pluginID: String) {
        let removed = bindings.filter { $0.value.pluginID == pluginID }.map(\.key)
        for hotKey in removed {
            unregister(hotKey: hotKey)
        }
    }
    
    private func installSystemHotKey(_ hotKey: GlobalHotKey) throws {
        installCarbonHandlerIfNeeded()
        guard let keyCode = Self.virtualKeyCode(for: hotKey.keyChar) else {
            bindings.removeValue(forKey: hotKey)
            throw GlobalHotKeyError.invalidFormat(shortcut: hotKey.rawRepresentation)
        }
        var carbonFlags: UInt32 = 0
        if hotKey.modifiers.contains(.command) { carbonFlags |= UInt32(cmdKey) }
        if hotKey.modifiers.contains(.shift) { carbonFlags |= UInt32(shiftKey) }
        if hotKey.modifiers.contains(.option) { carbonFlags |= UInt32(optionKey) }
        if hotKey.modifiers.contains(.control) { carbonFlags |= UInt32(controlKey) }
        
        let carbonID = nextCarbonID
        nextCarbonID += 1
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            carbonFlags,
            EventHotKeyID(signature: Self.CARBON_SIGNATURE, id: carbonID),
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard status == noErr, let hotKeyRef else {
            bindings.removeValue(forKey: hotKey)
            throw GlobalHotKeyError.systemRegistrationFailed(shortcut: hotKey.rawRepresentation)
        }
        carbonRefs[carbonID] = hotKeyRef
        bindings[hotKey]?.carbonID = carbonID
    }
    
    private func installCarbonHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                let firedID = hotKeyID.id
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        manager.fireCarbonHotKey(id: firedID)
                    }
                }
                return noErr
            },
            1,
            &spec,
            selfPointer,
            nil
        )
        guard status == noErr else {
            NSLog("CanopyDeck: 热键事件处理安装失败 %d", status)
            return
        }
        handlerInstalled = true
    }
    
    private func fireCarbonHotKey(id: UInt32) {
        bindings.values.first { $0.carbonID == id }?.action()
    }
    
    /// ANSI 虚拟键码。热键注册按当前常见 US 键盘布局映射，无法映射的字符直接拒载。
    private static func virtualKeyCode(for key: String) -> UInt32? {
        let map: [String: UInt32] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
            "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
            "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
            "space": UInt32(GlobalHotKey.SPACE_KEY_CODE)
        ]
        return map[key]
    }
    
    /// 处理键盘按键事件（供测试验证匹配。生产热键不走观察型 `.keyDown`）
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
