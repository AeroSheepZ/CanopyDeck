import AppKit
import Foundation
import Observation

/// 系统分享里的一个目标。隔空投送排在最前，最后一项打开系统分享菜单。
struct ShelfShareProvider: Identifiable, Equatable {
    var id: String
    var title: String
    var systemMenu: Bool
    var airDrop: Bool
}

/// 从拥有窗口的宿主弹出分享。工具进程没有窗口，弹出来的面板不会出现。
@MainActor
@Observable
final class ShelfShare {
    static let shared = ShelfShare()
    static let airDropID = "airdrop"
    static let systemMenuID = "system"
    private static let preferenceID = "shareProvider"
    private static let namedServices: [NSSharingService.Name] = [
        .composeEmail,
        .composeMessage,
        .addToSafariReadingList,
        .useAsDesktopPicture,
        .cloudSharing
    ]

    private(set) var providers: [ShelfShareProvider] = []
    private(set) var isPresenting = false
    /// 分享面板打开或关闭。外壳用来降低自己的窗口，这里不认识岛。
    var onPresentationChange: ((Bool) -> Void)?
    var selectedID = ShelfShare.airDropID

    private var services: [String: NSSharingService] = [:]
    private var picker: NSSharingServicePicker?
    private var delegate = ShelfShareDelegate()
    private var accessed: [URL] = []

    private init() {
        if let stored = SettingsStore.shared.pluginPreferences(for: ShelfPlugin.ownerID)[Self.preferenceID],
           case .selection(let value) = stored {
            selectedID = value
        }
    }

    var selectedTitle: String {
        providers.first { $0.id == selectedID }?.title ?? String(localized: "隔空投送", bundle: .module)
    }

    func reloadProviders() {
        let sample = Bundle.main.bundleURL
        var found: [ShelfShareProvider] = []
        var resolved: [String: NSSharingService] = [:]
        if let airDrop = NSSharingService(named: .sendViaAirDrop) {
            found.append(ShelfShareProvider(id: Self.airDropID, title: airDrop.title, systemMenu: false, airDrop: true))
            resolved[Self.airDropID] = airDrop
        }
        for name in Self.namedServices {
            guard let service = NSSharingService(named: name), service.canPerform(withItems: [sample]) else { continue }
            let title = service.title
            if found.contains(where: { $0.title == title }) { continue }
            found.append(ShelfShareProvider(id: title, title: title, systemMenu: false, airDrop: false))
            resolved[title] = service
        }
        found.append(ShelfShareProvider(id: Self.systemMenuID, title: String(localized: "系统分享菜单", bundle: .module), systemMenu: true, airDrop: false))
        services = resolved
        providers = found
        if !found.contains(where: { $0.id == selectedID }) {
            selectedID = Self.airDropID
        }
    }

    func select(_ id: String) {
        selectedID = id
        SettingsStore.shared.setPluginPreference(
            value: .selection(id),
            forPluginID: ShelfPlugin.ownerID,
            fieldID: Self.preferenceID
        )
    }

    /// 快捷键只走隔空投送。返回是否已经弹出面板。
    @discardableResult
    func sendAirDrop(_ urls: [URL]) -> Bool {
        send(objects: urls, providerID: Self.airDropID, from: nil)
    }

    func send(objects: [Any], providerID: String? = nil, from view: NSView?) -> Bool {
        let id = providerID ?? selectedID
        let provider = providers.first { $0.id == id }
        NSApp.activate()
        if provider?.systemMenu == true || id == Self.systemMenuID {
            return showPicker(objects, from: view)
        }
        let service = resolveService(id: id, title: provider?.title, objects: objects)
        guard let service, service.canPerform(withItems: objects) else {
            noteFailure()
            return false
        }
        begin(objects)
        service.delegate = delegate
        service.perform(withItems: objects)
        return true
    }

    func chooseFiles(from view: NSView?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.title = String(localized: "选择要分享的文件", bundle: .module)
        panel.message = String(localized: "选中的文件会用\(selectedTitle)发送", bundle: .module)
        // 暂存架位于自定义气泡面板内，模态选文件与随后唤起分享的全过程持续持有该源，避免层级跳变与失焦窗口期。
        ShelfEvents.onModalSourceChanged?(.shareFilePicker, true)
        defer { ShelfEvents.onModalSourceChanged?(.shareFilePicker, false) }
        NSApp.activate()
        let response = panel.runModal()
        guard response == .OK, !panel.urls.isEmpty else { return }
        _ = send(objects: panel.urls, from: view)
    }

    private func resolveService(id: String, title: String?, objects: [Any]) -> NSSharingService? {
        _ = objects
        if id == Self.airDropID {
            return services[Self.airDropID] ?? NSSharingService(named: .sendViaAirDrop)
        }
        return services[title ?? id]
    }

    private func showPicker(_ objects: [Any], from view: NSView?) -> Bool {
        // 目标窗口已隐藏时不能锚定 NSSharingServicePicker，否则系统可能不回调 didChoose 导致状态卡死。
        guard let view, view.window?.isVisible == true, !objects.isEmpty else {
            noteFailure()
            return false
        }
        begin(objects)
        let picker = NSSharingServicePicker(items: objects)
        picker.delegate = delegate
        self.picker = picker
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        return true
    }

    private func begin(_ objects: [Any]) {
        isPresenting = true
        onPresentationChange?(true)
        for case let url as URL in objects where url.isFileURL {
            if url.startAccessingSecurityScopedResource() {
                accessed.append(url)
            }
        }
    }

    fileprivate func finishSharing(failed: Bool) {
        end()
        if failed {
            noteFailure()
        }
    }

    private func end() {
        isPresenting = false
        onPresentationChange?(false)
        picker = nil
        for url in accessed {
            url.stopAccessingSecurityScopedResource()
        }
        accessed.removeAll()
    }

    private func noteFailure() {
        MessageCenter.shared.presentPrompt(
            title: String(localized: "分享", bundle: .module),
            body: String(localized: "无法打开分享", bundle: .module),
            systemImage: "airdrop",
            isFailure: true,
            items: []
        )
    }

}

/// 系统在主线程回调。这里只把结果交回宿主。
private final class ShelfShareDelegate: NSObject, NSSharingServiceDelegate, NSSharingServicePickerDelegate {
    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { ShelfShare.shared.finishSharing(failed: false) }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        MainActor.assumeIsolated { ShelfShare.shared.finishSharing(failed: true) }
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if let service {
            service.delegate = self
            return
        }
        MainActor.assumeIsolated { ShelfShare.shared.finishSharing(failed: false) }
    }
}

/// 暂存架与宿主共享的模态/子面板来源标识，用集合替代整型计数避免跨源串扰。
public enum ShelfModalSource: String, Hashable, Sendable {
    case directoryPicker
    case shareFilePicker
    case quickLook
}

/// 暂存架拖放与分享事件桥接，供菜单栏外壳管理浮动暂存架生命周期。
@MainActor
public enum ShelfEvents {
    public static var onDropLanded: (@MainActor () -> Void)?
    public static var onSharePresentationChanged: (@MainActor (Bool) -> Void)?
    public static var onModalSourceChanged: (@MainActor (ShelfModalSource, Bool) -> Void)?
}

enum ShelfPlugin {
    public static let ownerID = "com.canopydeck.plugin.airdrop"
    static let dropID = "com.canopydeck.plugin.airdrop.keep"
}

/// 暴露给宿主外壳的暂存架插件标识。
public enum ShelfIdentifier {
    public static let ownerID = ShelfPlugin.ownerID
}

/// 把暂存架分享能力接到内核。分享面板由拥有窗口的宿主弹出。
@MainActor
public enum ShelfHost {
    /// 供菜单栏外壳读取暂存架条目数以动态贴合面板高度。
    public static var itemCount: Int {
        ShelfStore.shared.items.count
    }

    /// 供宿主按系统真实窗口可见性回收过期的快速查看模态源，防止 orderOut 未发 willClose 导致卡死。
    public static var isQuickLookVisible: Bool {
        ShelfPreview.shared.isVisible
    }

    public static func install(_ kernel: Kernel) {
        kernel.hooks.share = { urls in
            ShelfShare.shared.sendAirDrop(urls)
        }
        ShelfShare.shared.onPresentationChange = { presenting in
            ShelfEvents.onSharePresentationChanged?(presenting)
        }
    }
}
