import AppKit

/// 刘海外壳。几何、面板、悬停都留在这里。内核只通知它启动或停用。
@MainActor
public final class NotchShell: CanopyPlugin {
    public static let shared = NotchShell()

    public let id = ShellID.notch
    public let displayName = "刘海"
    private var running = false

    public func activate(_ kernel: Kernel) {
        guard !running else { return }
        IslandSurfaceResolver.shared.registerBuiltin(PluginToastSurface(), for: .pluginToast)
        kernel.addResultHandler(id: id) { [weak self] title, message, isFailure in
            self?.present(title: title, message: message, isFailure: isFailure)
        }
        running = true
        IslandWindowCoordinator.shared.start()
    }

    public func deactivate() {
        guard running else { return }
        running = false
        Kernel.shared.removeResultHandler(id: id)
        IslandSurfaceResolver.shared.unregister(id: .pluginToast)
        IslandWindowCoordinator.shared.stop()
    }

    private func present(title: String, message: String, isFailure: Bool) {
        guard running else { return }
        PluginToastSurface.current = PluginToastModel(
            iconSystemName: isFailure ? "exclamationmark.triangle" : "checkmark.circle",
            title: title,
            message: message,
            isFailure: isFailure
        )
        IslandWindowCoordinator.shared.showToast()
    }
}
