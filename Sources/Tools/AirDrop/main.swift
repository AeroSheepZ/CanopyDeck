import CanopyToolWire
import Foundation

/// 暂存架的登记。拖放和分享由拥有窗口的宿主完成，这个进程只负责页面和快捷键。
enum AirDropToolMain {
    static let pluginID = "com.canopydeck.plugin.airdrop"
    static let panelID = "com.canopydeck.plugin.airdrop.shelf"
    static let sendCommandID = "com.canopydeck.plugin.airdrop.send-command"

    static func main() {
        ProcessLocalization.bootstrapFromEnvironment()
        let peer = ToolPeer.stdio()
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("暂存架", bundle: .module),
            commands: [
                ToolCommandSpec(
                    id: sendCommandID,
                    title: ProcessLocalization.string("隔空投送选中项", bundle: .module),
                    systemImage: "airdrop",
                    shortcut: "ctrl+opt+a",
                    needsFinderTargets: true,
                    finderPathUse: .all,
                    listed: false
                )
            ],
            panels: [
                ToolPanelSpec(
                    id: panelID,
                    title: ProcessLocalization.string("暂存架", bundle: .module),
                    systemImage: "tray.and.arrow.down",
                    shelf: true
                )
            ]
        )))
        while let message = peer.next() {
            switch message {
            case .perform(let requestID, _, let paths):
                let share = !paths.isEmpty
                peer.send(.result(
                    requestID: requestID,
                    message: share ? ProcessLocalization.string("已打开分享", bundle: .module) : ProcessLocalization.string("访达里没有选中的项目", bundle: .module),
                    items: [],
                    share: share
                ))
            case .shutdown:
                exit(0)
            default:
                break
            }
        }
    }
}

AirDropToolMain.main()
