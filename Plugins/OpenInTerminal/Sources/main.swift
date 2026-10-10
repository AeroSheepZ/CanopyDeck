import Foundation

/// 工具进程在 Sources/Tools/OpenInTerminal，由根 Package 构建为 CanopyOpenInTerminal。
@main
struct RetiredOpenInTerminal {
    static func main() {
        fputs("请运行 CanopyOpenInTerminal。\n", stderr)
        exit(1)
    }
}
