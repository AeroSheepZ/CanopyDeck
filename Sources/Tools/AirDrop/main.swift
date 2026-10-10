import AppKit
import CanopyToolWire
import Foundation

/// 用公开分享接口把拖进来的文件发出去。
enum AirDropToolMain {
    static let pluginID = "com.canopydeck.plugin.airdrop"
    static let dropID = "com.canopydeck.plugin.airdrop.send"

    @MainActor
    static func main() {
        let app = NSApplication.shared
        // 闲置时不要登记成带界面的 CanopyDeck。否则宿主退出后，这个进程会占着应用包，菜单栏状态项不会再出现。
        app.setActivationPolicy(.prohibited)
        let peer = ToolPeer.stdio()
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: "AirDrop",
            drops: [ToolDropSpec(id: dropID, title: "用 AirDrop 发送")]
        )))
        Thread.detachNewThread {
            readLoop(peer)
        }
        app.run()
    }

    nonisolated private static func readLoop(_ peer: ToolPeer) {
        while let message = peer.next() {
            switch message {
            case .dropFiles(let requestID, let incomingID, let paths) where incomingID == dropID:
                let urls = paths.map { URL(fileURLWithPath: $0) }
                Task { @MainActor in
                    NSApp.setActivationPolicy(.accessory)
                    NSApp.activate()
                    let service = NSSharingService(named: .sendViaAirDrop)
                    let ok = service?.canPerform(withItems: urls) ?? false
                    if ok {
                        service?.perform(withItems: urls)
                    }
                    peer.send(.result(
                        requestID: requestID,
                        message: ok ? "已打开 AirDrop" : "无法打开 AirDrop",
                        items: []
                    ))
                }
            case .shutdown:
                exit(0)
            default:
                break
            }
        }
        // 宿主管道断开后 run loop 还在，进程会变成没有状态项的残留 CanopyDeck。
        exit(0)
    }
}

MainActor.assumeIsolated {
    AirDropToolMain.main()
}
