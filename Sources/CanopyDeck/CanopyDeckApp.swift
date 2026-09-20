import SwiftUI
import AppKit
import CanopyDeckKit

@main
struct CanopyDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        Settings {
            SettingsView()
        }
    }
}

/// 应用生命周期代理与常驻托盘管理
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 设置为主应用，不显示在 Dock 栏上（纯背景/托盘工具）
        NSApp.setActivationPolicy(.accessory)
        
        // 权限前置校验：辅助功能未授权时全局碰顶感知瘫痪，启动即请求授权（Fail-Fast 可见化）
        let permissionManager = PermissionManager.shared
        permissionManager.refreshStatus()
        if !permissionManager.isAccessibilityGranted {
            permissionManager.requestAccessibility()
        }
        
        // 应用持久化的登录启动偏好
        LoginItemManager.applyCurrentSetting()
        
        // 注册内置插件（多插件仲裁的唯一注册入口）
        PluginRegistry.shared.register(BuiltinDemoPlugin.shared)
        
        // 启动灵动岛多屏视口管理
        IslandWindowCoordinator.shared.start()
        
        // 配置常驻托盘小图标
        setupStatusItem()
    }
    
    func applicationDidBecomeActive(_ notification: Notification) {
        // 用户在系统设置完成授权回到应用时，刷新权限状态并补齐全局监听
        PermissionManager.shared.refreshStatus()
        InteractionMonitor.shared.start()
    }
    
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "CanopyDeck")
        }
        
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "CanopyDeck v0.1.0", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        
        let toggleItem = NSMenuItem(title: "切换展开/收起", action: #selector(toggleIsland), keyEquivalent: "d")
        toggleItem.target = self
        menu.addItem(toggleItem)
        
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        
        menu.addItem(NSMenuItem.separator())
        
        let quitItem = NSMenuItem(title: "退出 CanopyDeck", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        
        item.menu = menu
        self.statusItem = item
    }
    
    @objc private func toggleIsland() {
        if let primaryID = ScreenManager.shared.allGeometries.first?.displayID,
           let machine = IslandWindowCoordinator.shared.stateMachine(for: primaryID) {
            machine.toggle()
        }
    }
    
    @objc private func openSettings() {
        // 配件应用（LSUIElement）无 Dock 菜单，经响应链唤起 SwiftUI Settings 场景窗口
        NSApp.activate()
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }
    
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
