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

/// 指标关掉之后，状态项还在。命令面板跟状态项的两条协作不能跟着外壳一起撤掉。
public enum StatusItemPaletteLink {
    /// 点在图标上不算点到面板外面。图标还在就要问，不看指标开没开。
    public static func clickOnItemIsInside(itemPresent: Bool) -> Bool {
        itemPresent
    }

    /// 面板自己关上时要结束展开会话。会话没结束，下一次左键只会把上一次收掉，不会再打开面板。
    public static func mustEndSessionOnClose(itemPresent: Bool) -> Bool {
        itemPresent
    }
}
