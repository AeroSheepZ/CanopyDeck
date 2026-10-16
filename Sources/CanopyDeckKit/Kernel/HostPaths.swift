import CanopyToolWire
import Foundation

/// 宿主进程里的支持目录。路径定义在 `CanopySupportPaths`，这里只转发，视窗不引用帧。
enum HostPaths {
    static func root() -> URL {
        CanopySupportPaths.root()
    }
}
