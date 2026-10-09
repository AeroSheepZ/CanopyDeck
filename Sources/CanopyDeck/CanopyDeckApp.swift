import SwiftUI
import AppKit
import Darwin
import CanopyDeckKit

/// 应用生命周期代理与常驻托盘管理（纯原生 AppKit 入口，彻底消除独立原生窗口）
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    
    static func main() {
        // 插件管道关掉之后再写，系统会给本进程发 SIGPIPE。不忽略的话，收起岛体时整应用直接退出。
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }
    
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
        
        // 扫描并加载 XPC 插件（内置、用户与开发目录）
        PluginRegistry.shared.scanAndLoadPlugins()
        
        // 登记灵动岛内嵌设置面板：与插件实况同构的插槽填充者，宿主呈现层不识别其身份
        // （单一视口闭环不变量：所有界面一律经插槽契约在灵动岛展开态内呈现）
        IslandSurfaceResolver.shared.registerBuiltin(SettingsIslandSurface(), for: .settings)
        IslandSurfaceResolver.shared.registerBuiltin(PluginToastSurface(), for: .pluginToast)
        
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
    
    func applicationWillTerminate(_ notification: Notification) {
        // 应用退出时集中终止已托管的插件子进程，杜绝孤儿进程残留
        PluginRegistry.shared.xpcPlugins.forEach { $0.terminate() }
    }
    
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            // 状态项图标 = 品牌 Logo 的单色模板版（自适应深浅色外观），事实唯一住在 `StatusItemIcon`：
            // 浅色外观自动呈黑色、深色外观自动呈白色，无需自行监听外观切换。
            button.image = StatusItemIcon.statusImage
            button.image?.accessibilityDescription = "CanopyDeck"
        }
        
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: AppVersion.menuTitle, action: nil, keyEquivalent: ""))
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
        IslandWindowCoordinator.shared.toggleIsland()
    }
    
    @objc private func openSettings() {
        IslandWindowCoordinator.shared.showSurface(.settings)
    }
    
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
