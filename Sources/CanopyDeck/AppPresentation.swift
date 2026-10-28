import AppKit
import CanopyDeckKit

/// 启动与设置变更时应用语言、外观。
@MainActor
enum AppPresentation {
    static func applyLanguageFromStore() {
        SettingsStore.shared.settings.appLanguage.applyToProcess()
    }

    static func applyAppearance(to window: NSWindow?) {
        window?.appearance = SettingsStore.shared.settings.appAppearance.windowAppearance
    }

    /// 通知外壳按仓储重刷设置窗 / 甲板 / HUD 外观。刘海不消费。
    static func notifyAppearanceDidChange() {
        NotificationCenter.default.post(name: .canopyDeckAppearanceDidChange, object: nil)
    }

    /// 恢复默认后：同步进程语言与窗口外观；语言相对恢复前有变则重开应用。
    static func applyAfterRestoreDefaults(previousLanguage: AppLanguagePreference) {
        applyLanguageFromStore()
        notifyAppearanceDidChange()
        let current = SettingsStore.shared.settings.appLanguage
        if AppLanguagePreference.shouldRelaunch(from: previousLanguage, to: current) {
            relaunchForLanguageChange()
        }
    }

    /// 语言变更后需要重开进程，工具登记与 Bundle 偏好才会整页换上。
    /// 必须先挂「等本进程退出再 open」的守护，再 terminate。
    /// 若用 `openApplication` 激活当前实例再退出，看起来就是闪退且不会真正换语言。
    static func relaunchForLanguageChange() {
        do {
            try AppRelaunch.spawn(app: Bundle.main.bundleURL, arguments: [])
            NSApp.terminate(nil)
        } catch {
            // 拉起守护失败则留在当前进程，偏好已写入，下次冷启动仍会生效。
        }
    }
}
