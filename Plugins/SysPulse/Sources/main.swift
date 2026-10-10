import Foundation

/// 工具进程在 Sources/Tools/SysPulse，由根 Package 构建为 CanopySysPulse。
@main
struct RetiredSysPulse {
    static func main() {
        fputs("请运行 CanopySysPulse。\n", stderr)
        exit(1)
    }
}
