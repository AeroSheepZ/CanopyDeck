import Foundation

/// 热键服务。内核交出绑定表，这里向系统注册，触发后再交回内核分发。
@MainActor
final class HotKeyServicePlugin: CanopyPlugin {
    static let serviceID = "com.canopydeck.service.hotkey"

    let id = HotKeyServicePlugin.serviceID
    let displayName = String(localized: "热键", bundle: .module)
    let isService = true

    private let manager: GlobalHotKeyManager
    private weak var kernel: Kernel?
    private var appliedOwners: Set<String> = []

    init(manager: GlobalHotKeyManager = .shared) {
        self.manager = manager
    }

    func activate(_ kernel: Kernel) {
        self.kernel = kernel
        kernel.hooks.hotKey = { [weak self] bindings in
            self?.apply(bindings)
        }
        apply(kernel.hotKeyBindings)
    }

    func deactivate() {
        releaseApplied()
        kernel?.hooks.hotKey = nil
        kernel = nil
    }

    private func apply(_ bindings: [HotKeyBinding]) {
        let owners = appliedOwners.union(bindings.map(\.ownerID))
        for owner in owners {
            manager.unregisterCommands(forPluginID: owner)
        }
        appliedOwners = []
        for binding in bindings {
            guard let hotKey = GlobalHotKey(shortcut: binding.shortcut) else { continue }
            do {
                try manager.register(
                    hotKey: hotKey,
                    pluginID: binding.ownerID,
                    commandID: binding.commandID
                ) { [weak self] in
                    let fired = binding
                    Task { @MainActor in
                        await self?.kernel?.dispatchHotKey(fired)
                    }
                }
                appliedOwners.insert(binding.ownerID)
            } catch {
                kernel?.log(Self.failureLine(for: binding))
            }
        }
    }

    private func releaseApplied() {
        for owner in appliedOwners {
            manager.unregisterCommands(forPluginID: owner)
        }
        appliedOwners = []
    }

    private static func failureLine(for binding: HotKeyBinding) -> String {
        switch binding.action {
        case .summon:
            return "召唤快捷键未注册 \(binding.shortcut)"
        case .openPlugin:
            return "打开快捷键未注册 \(binding.shortcut)"
        case .showPage, .perform:
            return "快捷键未注册 \(binding.shortcut)"
        }
    }
}
