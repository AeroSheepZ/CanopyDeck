import AppKit
import CanopyToolWire
import Foundation

/// 剪贴板历史。图片写成临时文件，外壳按路径预览。
enum ClipboardToolMain {
    static let pluginID = "com.canopydeck.plugin.clipboard"
    static let statusID = "com.canopydeck.plugin.clipboard.status"
    static let commandID = "com.canopydeck.plugin.clipboard.history"
    static let panelID = "com.canopydeck.plugin.clipboard.panel"
    static let historyLimit = 20

    static func main() {
        let peer = ToolPeer.stdio()
        let store = ClipboardStore()
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: "剪贴板",
            commands: [
                ToolCommandSpec(
                    id: commandID,
                    title: "剪贴板历史",
                    systemImage: "doc.on.clipboard",
                    showsPage: true
                )
            ],
            panels: [
                ToolPanelSpec(id: panelID, title: "剪贴板", systemImage: "doc.on.clipboard")
            ]
        )))
        let watcher = Thread {
            var changeCount = NSPasteboard.general.changeCount
            while true {
                let pasteboard = NSPasteboard.general
                if pasteboard.changeCount != changeCount {
                    changeCount = pasteboard.changeCount
                    store.capture(pasteboard, peer: peer)
                }
                Thread.sleep(forTimeInterval: 0.6)
            }
        }
        watcher.start()
        while let message = peer.next() {
            switch message {
            case .perform(let requestID, let commandID, _) where commandID == Self.commandID:
                peer.send(.result(requestID: requestID, message: store.summary(), items: store.items()))
            case .shutdown:
                exit(0)
            default:
                break
            }
        }
    }
}

final class ClipboardStore: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [ToolListItem] = []

    func capture(_ pasteboard: NSPasteboard, peer: ToolPeer) {
        let text = pasteboard.string(forType: .string) ?? ""
        var imagePath: String?
        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiff),
           let png = bitmap.representation(using: .png, properties: [:]) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("canopy-clip-\(UUID().uuidString).png")
            try? png.write(to: url)
            imagePath = url.path
        }
        let title: String
        if !text.isEmpty {
            title = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        } else if imagePath != nil {
            title = "图片"
        } else {
            return
        }
        let item = ToolListItem(id: UUID().uuidString, title: title, subtitle: text, imagePath: imagePath)
        lock.lock()
        entries.insert(item, at: 0)
        if entries.count > ClipboardToolMain.historyLimit {
            entries.removeLast(entries.count - ClipboardToolMain.historyLimit)
        }
        let count = entries.count
        lock.unlock()
        peer.send(.status(ToolStatusLine(
            id: ClipboardToolMain.statusID,
            text: "剪贴板",
            systemImage: "doc.on.clipboard",
            indicator: "\(count)"
        )))
        peer.send(.panelItems(panelID: ClipboardToolMain.panelID, items: items()))
    }

    func items() -> [ToolListItem] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func summary() -> String {
        let count = items().count
        return count == 0 ? "剪贴板还没有记录" : "\(count) 条记录"
    }
}

ClipboardToolMain.main()
