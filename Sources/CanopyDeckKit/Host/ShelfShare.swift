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
        NSApp.activate()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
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
        guard let view, !objects.isEmpty else {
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

enum ShelfPlugin {
    static let ownerID = "com.canopydeck.plugin.airdrop"
    static let dropID = "com.canopydeck.plugin.airdrop.keep"
}

/// 把暂存架接到内核。分享和拖放都留在有窗口的进程里。
@MainActor
public enum ShelfHost {
    public static func install(_ kernel: Kernel) {
        kernel.hooks.share = { urls in
            ShelfShare.shared.sendAirDrop(urls)
        }
        kernel.onPanelsReplaced = { owner, panels in
            guard panels.contains(where: \.shelf) else { return }
            kernel.replaceDrops(owner: owner, with: [
                DropContribution(
                    id: ShelfPlugin.dropID,
                    ownerID: owner,
                    title: String(localized: "放入暂存架", bundle: .module),
                    approach: true
                ) { urls in
                    ShelfStore.shared.add(files: urls)
                    return ""
                }
            ])
        }
        ShelfShare.shared.onPresentationChange = { presenting in
            if presenting {
                IslandWindowCoordinator.shared.beginSharePresentation()
            } else {
                IslandWindowCoordinator.shared.endSharePresentation()
            }
            NotchShelfDrag.shared.noteSharePresentation(presenting)
        }
    }
}
