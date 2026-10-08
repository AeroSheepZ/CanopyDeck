import Foundation
import CanopyPluginSPI

/// SysPulse 入口。标准输入输出承载 SPI 帧。
/// 匿名 listener 的 endpoint 无法用公开归档交给宿主，所以这条通道仍是帧协议。
@main
struct SysPulseApp {
    static func main() {
        let service = SysPulseService()
        let transport = PluginPipeServiceTransport(service: service)
        service.setHost(transport.hostClient)
        transport.run()
    }
}
