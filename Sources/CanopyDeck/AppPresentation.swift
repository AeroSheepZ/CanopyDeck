import AppKit
import CanopyDeckKit
import Darwin

/// 启动与设置变更时应用语言、外观。
@MainActor
enum AppPresentation {
    static func applyLanguageFromStore() {
        SettingsStore.shared.settings.appLanguage.applyToProcess()
    }

    static func applyAppearance(to window: NSWindow?) {
        window?.appearance = SettingsStore.shared.settings.appAppearance.windowAppearance
    }

    /// 通知菜单栏外壳按仓储重刷各窗口外观。
    static func notifyAppearanceDidChange() {
        NotificationCenter.default.post(name: .canopyDeckAppearanceDidChange, object: nil)
    }

    /// 恢复默认后同步窗口外观。语言是否要重开由设置窗语言草稿与旁侧「重启」处理，禁止静默退出。
    static func applyAfterRestoreDefaults() {
        notifyAppearanceDidChange()
    }

    /// 语言变更后需要重开进程，工具登记与 Bundle 偏好才会整页换上。
    static func relaunchForLanguageChange() {
        do {
            try AppRelaunch.spawn(app: Bundle.main.bundleURL, arguments: [])
            NSApp.terminate(nil)
        } catch {
            // 拉起守护失败则留在当前进程，偏好已写入，下次冷启动仍会生效。
        }
    }
}

/// 等当前进程退出后重新打开应用（用于切换界面语言）。
enum AppRelaunch {
    static func spawn(app: URL, arguments: [String]) throws {
        let appQuoted = shellQuote(app.path)
        let open: String
        if arguments.isEmpty {
            open = "open \(appQuoted)"
        } else {
            let args = arguments.map(shellQuote).joined(separator: " ")
            open = "open \(appQuoted) --args \(args)"
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; \(open)"
        var pidOut: pid_t = 0
        let argv0 = strdup("/bin/sh")
        let argv1 = strdup("-c")
        let argv2 = strdup(script)
        defer {
            free(argv0)
            free(argv1)
            free(argv2)
        }
        var argv: [UnsafeMutablePointer<CChar>?] = [argv0, argv1, argv2, nil]
        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else { return }
        defer { posix_spawnattr_destroy(&attr) }
        guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID)) == 0 else { return }
        _ = posix_spawn(&pidOut, "/bin/sh", nil, &attr, &argv, environ)
    }

    private static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// 设置窗口打开期间的语言草稿：可先改选择，点「重启」才写入并重开；关窗未重启则恢复打开时的语言。
@MainActor
@Observable
final class SettingsLanguageDraft {
    private(set) var baseline: AppLanguagePreference
    var selection: AppLanguagePreference
    private var didRequestRelaunch = false

    var needsRelaunch: Bool { selection != baseline }

    init(baseline: AppLanguagePreference) {
        self.baseline = baseline
        self.selection = baseline
    }

    func syncSelectionFromStore() {
        selection = SettingsStore.shared.settings.appLanguage
    }

    func commitAndRelaunch() {
        guard needsRelaunch else { return }
        didRequestRelaunch = true
        SettingsStore.shared.set(\.appLanguage, to: selection)
        AppPresentation.applyLanguageFromStore()
        AppPresentation.relaunchForLanguageChange()
    }

    func discardIfNeeded() {
        guard !didRequestRelaunch else { return }
        if SettingsStore.shared.settings.appLanguage != baseline {
            SettingsStore.shared.set(\.appLanguage, to: baseline)
        }
    }
}
