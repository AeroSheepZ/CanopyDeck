import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("SettingsStore 偏好仓储测试")
struct SettingsStoreTests {
    
    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "test.canopydeck.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
    
    @Test("验证默认设置属性值符合预期")
    @MainActor
    func testDefaultSettings() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        
        let expectedHoverMs = Int(FluidTheme.Timing.HOVER_EXPAND_DELAY * 1000)
        let expectedCollapseMs = Int(FluidTheme.Timing.COLLAPSE_DELAY * 1000)
        
        #expect(store.settings.hoverExpandDelayMs == expectedHoverMs)
        #expect(store.settings.collapseDelayMs == expectedCollapseMs)
        #expect(store.settings.launchAtLogin == false)
        #expect(store.settings.enableExternalHotZone == true)
    }
    
    @Test("验证 update 修改并持久化生效")
    @MainActor
    func testUpdateSettings() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        
        store.update { settings in
            settings.hoverExpandDelayMs = 250
            settings.launchAtLogin = true
            settings.enableExternalHotZone = false
        }
        
        #expect(store.settings.hoverExpandDelayMs == 250)
        #expect(store.settings.launchAtLogin == true)
        #expect(store.settings.enableExternalHotZone == false)
        
        // 验证重载后的独立 store 能够反序列化得到新值
        let reloadedStore = SettingsStore(userDefaults: defaults)
        #expect(reloadedStore.settings.hoverExpandDelayMs == 250)
        #expect(reloadedStore.settings.launchAtLogin == true)
        #expect(reloadedStore.settings.enableExternalHotZone == false)
    }
    
    @Test("验证重置为默认值")
    @MainActor
    func testResetToDefaults() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        
        store.update { settings in
            settings.hoverExpandDelayMs = 500
            settings.launchAtLogin = true
        }
        #expect(store.settings.launchAtLogin == true)
        
        store.resetToDefaults()
        
        let expectedHoverMs = Int(FluidTheme.Timing.HOVER_EXPAND_DELAY * 1000)
        #expect(store.settings.hoverExpandDelayMs == expectedHoverMs)
        #expect(store.settings.launchAtLogin == false)
    }
}
