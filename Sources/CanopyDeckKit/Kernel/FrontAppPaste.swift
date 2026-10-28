import AppKit
import CoreGraphics

/// 把当前剪贴板粘进先前的应用。只在辅助功能已经授权时发按键，不弹授权框。
@MainActor
public enum FrontAppPaste {
    /// 粘贴已经发出时，外壳展示这句，替换工具自己的写回结果。
    public static let pastedMessage = String(localized: "已粘贴", bundle: .module)
    /// 美式键盘 V。粘贴是 Command 加这一键。
    private static let ANSI_V: CGKeyCode = 9
    /// 激活先前的应用之后再发键。实况窗口当时可能正是键窗，不等的话按键会进搜索框。
    private static let PASTE_ACTIVATE_SETTLE: TimeInterval = 0.15

    private static var remembered: NSRunningApplication?
    private static var observer: NSObjectProtocol?

    /// 从启动就开始记前台应用。实况窗口成为键窗时不能把目标盖掉。
    public static func start() {
        guard observer == nil else { return }
        if let front = NSWorkspace.shared.frontmostApplication {
            remember(front)
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let app {
                    remember(app)
                }
            }
        }
    }

    /// 切回先前的应用并发送粘贴。未授权、没有目标或发不出按键时返回假，调用方保留工具原来的结果。
    static func deliver() async -> Bool {
        guard PermissionManager.checkAccessibility() else { return false }
        guard let app = remembered, !app.isTerminated else { return false }
        if app.bundleIdentifier == Bundle.main.bundleIdentifier { return false }
        NSApp.keyWindow?.resignKey()
        app.activate()
        try? await Task.sleep(for: .seconds(PASTE_ACTIVATE_SETTLE))
        return postCommandV()
    }

    private static func remember(_ app: NSRunningApplication) {
        guard app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        remembered = app
    }

    private static func postCommandV() -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: ANSI_V, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: ANSI_V, keyDown: false) else {
            return false
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}
