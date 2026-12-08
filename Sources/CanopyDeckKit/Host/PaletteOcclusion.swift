import AppKit

/// 命令面板盖住刘海时，岛上的命中要让开。岛窗口在拖放时仍高于面板，胶囊外已经靠返回 nil 穿透。
public enum PaletteOcclusion {
    public static func hitYields(paletteVisible: Bool, frame: NSRect?, screenPoint: NSPoint) -> Bool {
        guard paletteVisible, let frame else { return false }
        return frame.contains(screenPoint)
    }
}

/// 面板自己关上时先结束菜单栏展开会话，再收窗口。会话结束会同步再进来一次，那一次不再收。
@MainActor
public final class PaletteCloseGate {
    private var isClosing = false

    public init() {}

    public func perform(cancelSession: () -> Void, hide: () -> Void) {
        guard !isClosing else { return }
        isClosing = true
        defer { isClosing = false }
        cancelSession()
        hide()
    }
}
