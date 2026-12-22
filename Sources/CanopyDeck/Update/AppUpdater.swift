import AppKit
import CanopyDeckKit
import Sparkle

/// 基于 Sparkle 2 的应用内更新控制器。仅在干净正式包中启用。
@MainActor
final class AppUpdater {
    static let shared = AppUpdater()

    private let controller: SPUStandardUpdaterController

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: AppVersion.isRelease,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    func configure() {
        let center = ShellUpdateCenter.shared
        center.isAvailable = AppVersion.isRelease
        center.automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        center.onCheck = { [weak self] in
            self?.checkForUpdates()
        }
        center.onSetAutomaticChecks = { [weak self] enabled in
            guard let self else { return }
            self.controller.updater.automaticallyChecksForUpdates = enabled
            ShellUpdateCenter.shared.automaticallyChecks = enabled
        }
    }

    func checkForUpdates() {
        guard AppVersion.isRelease else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }
}
