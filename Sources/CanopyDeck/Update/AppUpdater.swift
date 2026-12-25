import AppKit
import CanopyDeckKit
import Sparkle

/// 基于 Sparkle 2 的应用内更新控制器。
/// 正式包启用自动检查；具备 Sparkle 配置的开发包仅开放手动检查，且不改写自动检查偏好。
@MainActor
final class AppUpdater: NSObject, SPUUpdaterDelegate {
    static let shared = AppUpdater()

    private var controller: SPUStandardUpdaterController!
    private var hasStartedUpdater: Bool

    private override init() {
        hasStartedUpdater = AppVersion.isRelease
        super.init()
        controller = SPUStandardUpdaterController(
            startingUpdater: AppVersion.isRelease,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
    }

    func configure() {
        let center = ShellUpdateCenter.shared
        center.isAvailable = AppVersion.hasSparkleConfiguration
        center.allowsAutomaticChecks = AppVersion.isRelease
        center.automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        center.onCheck = { [weak self] in
            self?.checkForUpdates()
        }
        center.onSetAutomaticChecks = { [weak self] enabled in
            guard let self, AppVersion.isRelease else { return }
            self.controller.updater.automaticallyChecksForUpdates = enabled
            ShellUpdateCenter.shared.automaticallyChecks = enabled
        }
    }

    func checkForUpdates() {
        guard AppVersion.hasSparkleConfiguration else { return }
        if !hasStartedUpdater {
            do {
                try controller.updater.start()
                hasStartedUpdater = true
            } catch {
                Kernel.shared.log("启动 Sparkle 更新器失败：\(error.localizedDescription)")
                return
            }
        }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        // 开发包仅放行用户主动触发的检查更新，拦截后台定时检查与探测。
        if !AppVersion.isRelease && updateCheck != .updates {
            throw NSError(
                domain: "com.canopydeck.updater",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "开发包已禁用后台自动检查更新"]
            )
        }
    }
}
