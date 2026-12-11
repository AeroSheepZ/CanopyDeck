import AppKit

/// 刘海外壳。几何、面板、悬停都留在这里。内核只通知它启动或停用。
@MainActor
public final class NotchShell: CanopyPlugin {
    public static let shared = NotchShell()

    public let id = ShellID.notch
    public let displayName = String(localized: "刘海", bundle: .module)
    public let isViewport = true

    private var running = false

    public func activate(_ kernel: Kernel) {
        guard !running else { return }
        IslandSurfaceResolver.shared.registerBuiltin(PluginToastSurface(), for: .pluginToast)
        IslandSurfaceResolver.shared.registerBuiltin(ShelfNotchSurface(), for: .shelf)
        ShellMessageRoute.install(kernel: kernel)
        kernel.addResultHandler(id: id) { [weak self] title, message, isFailure in
            self?.present(title: title, message: message, isFailure: isFailure)
        }
        running = true
        IslandWindowCoordinator.shared.claimsCompactDrag = nil
        IslandWindowCoordinator.shared.receiveCompactDrop = nil
        IslandWindowCoordinator.shared.start()
        // 悬停不再把岛展开成工具页。紧凑态只留短指标和一行提醒。
        IslandWindowCoordinator.shared.setHoverExpandSuspended(true)
        ShelfApproach.shared.fileDragChanged = { dragging in
            if dragging {
                IslandWindowCoordinator.shared.beginFileDrag()
            } else {
                IslandWindowCoordinator.shared.endFileDrag()
            }
        }
        ShelfApproach.shared.occludingPresentationChanged = { presenting in
            if presenting {
                IslandWindowCoordinator.shared.beginSharePresentation()
            } else {
                IslandWindowCoordinator.shared.endSharePresentation()
            }
        }
        ShelfApproach.shared.presentInNotch = { point in
            guard Kernel.shared.isEnabled(self.id) else { return .declined }
            return IslandWindowCoordinator.shared.presentShelfDrop(at: point)
        }
        ShelfApproach.shared.closeNotchShelf = {
            IslandWindowCoordinator.shared.collapseShelfDrop()
        }
        ShelfApproach.shared.notchDropLanded = {
            IslandWindowCoordinator.shared.releaseShelfDropHold()
        }
        ShellMessageRoute.notchHasScreen = { IslandWindowCoordinator.shared.hasNotchScreen }
        ShelfApproach.shared.start()
        MessageCenter.shared.notePresentationChanged()
    }

    public func deactivate() {
        guard running else { return }
        running = false
        IslandWindowCoordinator.shared.claimsCompactDrag = nil
        IslandWindowCoordinator.shared.receiveCompactDrop = nil
        IslandWindowCoordinator.shared.collapseShelfDrop(includeSettled: true)
        ShelfApproach.shared.stop()
        ShelfApproach.shared.fileDragChanged = nil
        ShelfApproach.shared.occludingPresentationChanged = nil
        ShelfApproach.shared.presentInNotch = nil
        ShelfApproach.shared.closeNotchShelf = nil
        ShelfApproach.shared.notchDropLanded = nil
        IslandWindowCoordinator.shared.endSharePresentation()
        ShellMessageRoute.notchHasScreen = { false }
        Kernel.shared.removeResultHandler(id: id)
        IslandSurfaceResolver.shared.unregister(id: .pluginToast)
        IslandSurfaceResolver.shared.unregister(id: .shelf)
        IslandWindowCoordinator.shared.stop()
        MessageCenter.shared.notePresentationChanged()
    }

    /// 当前拓扑里是否有物理刘海屏。
    public var hasNotchScreen: Bool {
        IslandWindowCoordinator.shared.hasNotchScreen
    }

    /// 收起已经展开的岛。外壳没在跑时什么都不做。
    public func collapse() {
        guard running else { return }
        IslandWindowCoordinator.shared.collapseExpandedIslands()
    }

    /// 辅助功能授权回来之后，补齐光标监听。外壳没在跑时什么都不做。
    public func resumeMonitoring() {
        guard running else { return }
        InteractionMonitor.shared.start()
    }

    private func present(title: String, message: String, isFailure: Bool) {
        guard running, ShellMessageRoute.notchPresents(kernel: Kernel.shared) else { return }
        ShellMessageRoute.record(kernel: Kernel.shared, title: title, message: message, isFailure: isFailure)
    }
}
