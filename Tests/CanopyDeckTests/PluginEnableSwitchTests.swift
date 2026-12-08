import Testing
@testable import CanopyDeckKit

@Suite("插件启用开关")
struct PluginEnableSwitchTests {
    @Test("服务挡住时开关仍表示偏好，并且只拦住从关拨到开")
    func testBlockedServiceKeepsPreferenceVisible() {
        #expect(PluginEnableSwitch.showsOn(preferenceEnabled: true, serviceBlocked: true))
        #expect(PluginEnableSwitch.allowsToggle(preferenceEnabled: true, serviceBlocked: true))
        #expect(!PluginEnableSwitch.showsOn(preferenceEnabled: false, serviceBlocked: true))
        #expect(!PluginEnableSwitch.allowsToggle(preferenceEnabled: false, serviceBlocked: true))
        #expect(PluginEnableSwitch.showsOn(preferenceEnabled: true, serviceBlocked: false))
        #expect(PluginEnableSwitch.allowsToggle(preferenceEnabled: false, serviceBlocked: false))
    }
}
