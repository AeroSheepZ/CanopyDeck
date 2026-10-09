import Foundation
import CanopyPluginSPI

/// OpenInTerminal 入口。标准输入输出承载 SPI 帧。
@main
struct OpenInTerminalApp {
    static func main() {
        let service = OpenInTerminalService()
        let transport = PluginPipeServiceTransport(service: service)
        service.setHost(transport.hostClient)
        transport.run()
    }
}
