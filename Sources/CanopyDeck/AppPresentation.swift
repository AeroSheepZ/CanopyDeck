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
    /// 仅在新实例确实拉起后再退出；拉起失败则保留当前进程，避免偏好已写却无进程可开。
    static func relaunchForLanguageChange() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { application, error in
            DispatchQueue.main.async {
                guard error == nil, application != nil else { return }
                NSApp.terminate(nil)
            }
        }
    }
}
