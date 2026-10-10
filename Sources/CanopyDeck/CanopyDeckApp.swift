import SwiftUI
import AppKit
import Darwin
import CanopyDeckKit

/// 应用生命周期代理与常驻托盘管理（纯原生 AppKit 入口，彻底消除独立原生窗口）
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarShell?
    static func main() {
        // 插件管道关掉之后再写，系统会给本进程发 SIGPIPE。不忽略的话，收起岛体时整应用直接退出。
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppMainMenu.install(target: self)
        // 默认隐藏 Dock。偏好关掉隐藏，或设置窗口打开时，会改成普通应用。
        AppActivation.apply()
        
        // 权限前置校验：辅助功能未授权时全局碰顶感知瘫痪，启动即请求授权（Fail-Fast 可见化）
        let permissionManager = PermissionManager.shared
        permissionManager.refreshStatus()
        if !permissionManager.isAccessibilityGranted {
            permissionManager.requestAccessibility()
        }
        
        // 应用持久化的登录启动偏好
        LoginItemManager.applyCurrentSetting()
        
        IslandSurfaceResolver.shared.registerBuiltin(SettingsIslandSurface(), for: .settings)

        let kernel = Kernel.shared
        kernel.installBuiltInTools()
        kernel.install(NotchShell.shared)
        let menuBar = MenuBarShell()
        self.menuBar = menuBar
        kernel.install(menuBar)
        menuBar.ensureItem()
        kernel.install(CommandPaletteShell())
        KernelMCPBridge.start()
    }
    
    func applicationDidBecomeActive(_ notification: Notification) {
        // 用户在系统设置完成授权回到应用时，刷新权限状态并补齐全局监听
        PermissionManager.shared.refreshStatus()
        if Kernel.shared.isEnabled(ShellID.notch) {
            InteractionMonitor.shared.start()
        }
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            menuBar?.presentSettings()
        }
        return true
    }

    @objc func showSettings(_ sender: Any?) {
        menuBar?.presentSettings()
    }

    func applicationWillTerminate(_ notification: Notification) {
        Kernel.shared.stopAll()
    }
}
