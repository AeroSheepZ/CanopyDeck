import Foundation
import ServiceManagement
import CanopyDeckKit

/// 登录启动项管理：应用持久化的 launchAtLogin 偏好（macOS 13+ SMAppService）
@MainActor
enum LoginItemManager {
    /// 按当前用户设置注册/注销登录启动项（状态一致时不动作，避免无谓系统调用）
    static func applyCurrentSetting() {
        let enabled = SettingsStore.shared.settings.launchAtLogin
        let status = SMAppService.mainApp.status
        
        do {
            if enabled && status != .enabled {
                try SMAppService.mainApp.register()
            } else if !enabled && status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("CanopyDeck: 登录启动项设置失败 - \(error.localizedDescription)")
        }
    }
}
