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

    /// 恢复默认后同步窗口外观。语言是否要重开由设置窗语言草稿与旁侧「重启」处理，禁止静默退出。
    static func applyAfterRestoreDefaults() {
        notifyAppearanceDidChange()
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

/// 设置窗口打开期间的语言草稿（Mole 式）：可先改选择，点「重启」才写入并重开；关窗未重启则恢复打开时的语言。
@MainActor
@Observable
final class SettingsLanguageDraft {
    /// 打开设置窗时的已生效语言。
    private(set) var baseline: AppLanguagePreference
    /// 窗内当前选择；未点重启前不写进进程 AppleLanguages。
    var selection: AppLanguagePreference
    private var didRequestRelaunch = false

    var needsRelaunch: Bool { selection != baseline }

    init(baseline: AppLanguagePreference) {
        self.baseline = baseline
        self.selection = baseline
    }

    /// 与仓储对齐（例如恢复默认已改写 `appLanguage` 之后）。
    func syncSelectionFromStore() {
        selection = SettingsStore.shared.settings.appLanguage
    }

    /// 把草稿写入仓储并重开。关窗回调里见 `didRequestRelaunch` 则不再回滚。
    func commitAndRelaunch() {
        guard needsRelaunch else { return }
        didRequestRelaunch = true
        SettingsStore.shared.set(\.appLanguage, to: selection)
        AppPresentation.applyLanguageFromStore()
        AppPresentation.relaunchForLanguageChange()
    }

    /// 关设置窗且未重启：若恢复默认等已把语言写进仓储，滚回打开时的语言；纯草稿选择直接丢弃。
    func discardIfNeeded() {
        guard !didRequestRelaunch else { return }
        if SettingsStore.shared.settings.appLanguage != baseline {
            SettingsStore.shared.set(\.appLanguage, to: baseline)
        }
    }
}
