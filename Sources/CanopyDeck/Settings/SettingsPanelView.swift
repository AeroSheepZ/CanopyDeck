import SwiftUI
import CoreGraphics
import CanopyDeckKit

/// 刘海外壳自己的设置。插件开关、登录启动、Dock、权限和恢复默认在菜单栏外壳的设置窗口里。
@MainActor
struct SettingsPanelView: View {
    /// 本面板当前所在的屏幕（由宿主注入，偏好页据此判断外接屏专属项是否适用）
    let displayID: CGDirectDisplayID

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            PreferencesSettingsPage(displayID: displayID)
                .padding(.vertical, FluidTheme.Panel.PANEL_TOP_PADDING)
        }
    }
}
