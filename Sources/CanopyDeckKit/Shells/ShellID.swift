import Foundation

/// 视窗标识。视窗自己持有这些字符串，内核只看 `CanopyPlugin.isViewport`。
public enum ShellID {
    public static let notch = "com.canopydeck.shell.notch"
    public static let menuBar = "com.canopydeck.shell.menubar"
    public static let palette = "com.canopydeck.shell.palette"
}
