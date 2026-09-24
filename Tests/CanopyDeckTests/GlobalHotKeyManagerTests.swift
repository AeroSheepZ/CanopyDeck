import Foundation
import AppKit
import Testing
@testable import CanopyDeckKit

@Suite("GlobalHotKeyManager 全局快捷键测试")
struct GlobalHotKeyManagerTests {
    
    @Test("快捷键注册、规范化与冲突检测 (Fail-Fast)")
    @MainActor
    func testRegistrationAndConflict() throws {
        let manager = GlobalHotKeyManager()
        
        var firedA = false
        try manager.register(shortcut: "cmd+shift+k", pluginID: "pluginA", commandID: "cmdA") {
            firedA = true
        }
        
        #expect(manager.registeredShortcuts == ["cmd+shift+k"])
        
        // 乱序注册相同按键组合（shift+cmd+k 规范化后与 cmd+shift+k 等价）必然抛出 conflict 错误
        #expect(throws: GlobalHotKeyError.self) {
            try manager.register(shortcut: "shift+cmd+k", pluginID: "pluginB", commandID: "cmdB") {}
        }
        
        // 注册不带修饰键的非法格式快捷键抛出 invalidFormat
        #expect(throws: GlobalHotKeyError.self) {
            try manager.register(shortcut: "k", pluginID: "pluginC", commandID: "cmdC") {}
        }
    }
    
    @Test("快捷键按插件注销与单独注销")
    @MainActor
    func testUnregister() throws {
        let manager = GlobalHotKeyManager()
        
        try manager.register(shortcut: "cmd+shift+1", pluginID: "pluginA", commandID: "cmd1") {}
        try manager.register(shortcut: "cmd+shift+2", pluginID: "pluginA", commandID: "cmd2") {}
        try manager.register(shortcut: "opt+cmd+3", pluginID: "pluginB", commandID: "cmd3") {}
        
        #expect(manager.registeredShortcuts.count == 3)
        
        // 注销 pluginA 的所有快捷键
        manager.unregisterCommands(forPluginID: "pluginA")
        #expect(manager.registeredShortcuts.count == 1)
        #expect(manager.registeredShortcuts.first == "cmd+opt+3")
        
        // 注销特定快捷键
        manager.unregister(shortcut: "cmd+opt+3")
        #expect(manager.registeredShortcuts.isEmpty)
    }
    
    @Test("按键事件匹配与分发")
    @MainActor
    func testKeyEventMatching() throws {
        let manager = GlobalHotKeyManager()
        var triggered = false
        
        try manager.register(shortcut: "cmd+shift+k", pluginID: "pluginA", commandID: "search") {
            triggered = true
        }
        
        // 构造匹配事件
        let matchingEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "k",
            charactersIgnoringModifiers: "k",
            isARepeat: false,
            keyCode: 40
        )
        
        if let event = matchingEvent {
            let handled = manager.handleKeyEvent(event)
            #expect(handled == true)
            #expect(triggered == true)
        }
        
        // 构造不匹配事件（不同修饰键）
        let unmatchingEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "k",
            charactersIgnoringModifiers: "k",
            isARepeat: false,
            keyCode: 40
        )
        
        if let event = unmatchingEvent {
            let handled = manager.handleKeyEvent(event)
            #expect(handled == false)
        }
    }
}
