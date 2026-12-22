import SwiftUI
import AppKit
import Darwin
import CanopyDeckKit

/// 应用生命周期代理与常驻菜单栏管理
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarShell?

    static func main() {
        // 工具管道关闭后再写会触发 SIGPIPE，忽略以避免整应用退出。
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPresentation.applyLanguageFromStore()
        FrontAppPaste.start()
        AppMainMenu.install(target: self)
        AppActivation.apply()

        PermissionManager.shared.refreshStatus()
        LoginItemManager.applyCurrentSetting()

        let kernel = Kernel.shared
        ShelfHost.install(kernel)
        kernel.installBuiltInTools()

        let menuBar = MenuBarShell()
        self.menuBar = menuBar
        kernel.install(menuBar)
        menuBar.ensureItem()

        KernelControlServer.start(appVersion: AppVersion.fullDescription)
        AppUpdater.shared.configure()

        if PermissionOnboardingSession.shared.shows {
            menuBar.presentSettings()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        PermissionManager.shared.refreshStatus()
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
        KernelControlServer.stop()
        Kernel.shared.stopAll()
    }
}
