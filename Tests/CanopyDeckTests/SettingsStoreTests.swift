import Foundation
import Testing
@testable import CanopyDeckKit
import CanopyToolWire

@Suite("SettingsStore 偏好仓储测试")
struct SettingsStoreTests {
    
    /// v0.2.0 时期的历史持久化载荷（仅含当时已存在的四个字段）
    private let legacyPayloadJSON = """
    {
        "hoverExpandDelayMs": 320,
        "collapseDelayMs": 800,
        "launchAtLogin": true,
        "enableExternalHotZone": false
    }
    """
    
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
        #expect(store.settings.enableClickOutsideToCollapse == true)
    }
    
    @Test("验证新增偏好字段默认值派生自常量与确定性初始值")
    @MainActor
    func testExtendedDefaultSettings() {
        let defaults = UserSettings()
        
        #expect(defaults.launcherShortcut == UserSettings.DEFAULT_LAUNCHER_SHORTCUT)
        #expect(defaults.appLanguage == .system)
        #expect(defaults.appAppearance == .system)
        #expect(defaults.enableClickOutsideToCollapse == true)
        #expect(defaults.enableEscapeToCollapse == true)
        #expect(defaults.showWingContent == true)
        // 左右耳翼子开关默认开启（跟随总开关语义）
        #expect(defaults.showLeadingWingContent == true)
        #expect(defaults.showTrailingWingContent == true)
        #expect(defaults.disabledPluginIDs.isEmpty)
        #expect(defaults.disabledShellIDs == UserSettings.DEFAULT_DISABLED_SHELL_IDS)
    }
    
    @Test("验证旧版本持久化载荷在新增字段后可兼容解码（schema 演进不清空既有偏好）")
    @MainActor
    func testLegacyPayloadDecoding() throws {
        let payload = try #require(legacyPayloadJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(UserSettings.self, from: payload)
        let defaults = UserSettings()
        
        // 历史字段完整保留
        #expect(decoded.hoverExpandDelayMs == 320)
        #expect(decoded.collapseDelayMs == 800)
        #expect(decoded.launchAtLogin == true)
        
        // 新增字段各自回落至默认值
        #expect(decoded.enableClickOutsideToCollapse == defaults.enableClickOutsideToCollapse)
        #expect(decoded.enableEscapeToCollapse == defaults.enableEscapeToCollapse)
        #expect(decoded.showWingContent == defaults.showWingContent)
        // 历史载荷缺失左右子开关字段时各自回落至默认开启
        #expect(decoded.showLeadingWingContent == defaults.showLeadingWingContent)
        #expect(decoded.showTrailingWingContent == defaults.showTrailingWingContent)
        #expect(decoded.disabledPluginIDs == defaults.disabledPluginIDs)
        #expect(decoded.appLanguage == .system)
        #expect(decoded.appAppearance == .system)
    }

    @Test("回归：跟随系统时工具环境键必须是 systemToken，不得改用级联 AppleLanguages 的具体 code")
    func testSystemLanguageToolEnvIsTokenNotCascadedDefaults() {
        #expect(AppLanguagePreference.system.processEnvironmentValue == ProcessLocalization.systemToken)
        #expect(AppLanguagePreference.english.processEnvironmentValue == "en")
        #expect(AppLanguagePreference.chineseSimplified.processEnvironmentValue == "zh-Hans")

        // 证明旧路径会误读：清掉应用域后 standard 仍可能级联出具体语言。
        UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        if let cascaded = UserDefaults.standard.array(forKey: "AppleLanguages") as? [String],
           let first = cascaded.first {
            #expect(AppLanguagePreference.system.processEnvironmentValue != first)
        }
    }

    @Test("回归：恢复默认后语言有变才需要重开进程")
    func testRelaunchPredicateForLanguageRestore() {
        #expect(AppLanguagePreference.shouldRelaunch(from: .english, to: .system))
        #expect(AppLanguagePreference.shouldRelaunch(from: .chineseSimplified, to: .english))
        #expect(!AppLanguagePreference.shouldRelaunch(from: .system, to: .system))
    }
    
    /// 已废弃字段容错：`enableHoverToExpand` 与 `isMotionReduced` 已从模型中移除并登记为「解码时显式忽略」。
    /// 升级用户的载荷必然仍带着它们，若它们导致解码失败，整份偏好会被静默清空（3.3 的唯一例外边界）。
    @Test("验证携带已废弃字段的历史载荷仍可解码且不影响其余偏好")
    @MainActor
    func testPayloadCarryingDeprecatedFieldDecodes() throws {
        let payload = try #require("""
        {
            "hoverExpandDelayMs": 210,
            "collapseDelayMs": 640,
            "launchAtLogin": true,
            "enableExternalHotZone": true,
            "enableHoverToExpand": false,
            "externalHotZoneSpan": 320,
            "isMotionReduced": true,
            "showWingContent": false
        }
        """.data(using: .utf8))
        
        let decoded = try JSONDecoder().decode(UserSettings.self, from: payload)
        let defaults = UserSettings()
        
        #expect(decoded.hoverExpandDelayMs == 210)
        #expect(decoded.collapseDelayMs == 640)
        #expect(decoded.launchAtLogin == true)
        // 已废弃的外接屏热区字段既不被读取也不影响其余字段
        #expect(decoded.enableClickOutsideToCollapse == defaults.enableClickOutsideToCollapse)
        #expect(decoded.enableEscapeToCollapse == defaults.enableEscapeToCollapse)
        // 附带显示已废弃的 isMotionReduced 时按默认语义解码（该字段已无运行时含义）
        #expect(decoded.showWingContent == false)
        
        // 重新编码后不得再写出已废弃字段（否则它们会借持久化层复活）
        let reencoded = try JSONEncoder().encode(decoded)
        let json = try #require(String(data: reencoded, encoding: .utf8))
        #expect(!json.contains("enableHoverToExpand"))
        #expect(!json.contains("isMotionReduced"))
        #expect(!json.contains("enableExternalHotZone"))
        #expect(!json.contains("externalHotZoneSpan"))
        #expect(!json.contains("externalHotZoneDepth"))
    }
    
    @Test("验证仓储加载历史载荷时保留既有偏好而非整体回落默认")
    @MainActor
    func testStoreLoadsLegacyPayload() throws {
        let defaults = makeIsolatedDefaults()
        let payload = try #require(legacyPayloadJSON.data(using: .utf8))
        defaults.set(payload, forKey: SettingsStore.SETTINGS_KEY)
        
        let store = SettingsStore(userDefaults: defaults)
        
        #expect(store.settings.hoverExpandDelayMs == 320)
        #expect(store.settings.collapseDelayMs == 800)
        #expect(store.settings.launchAtLogin == true)
        #expect(store.settings.enableClickOutsideToCollapse == UserSettings().enableClickOutsideToCollapse)
    }
    
    @Test("验证 update 修改并持久化生效")
    @MainActor
    func testUpdateSettings() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        
        store.update { settings in
            settings.hoverExpandDelayMs = 250
            settings.launchAtLogin = true
            settings.enableEscapeToCollapse = false
        }
        
        #expect(store.settings.hoverExpandDelayMs == 250)
        #expect(store.settings.launchAtLogin == true)
        #expect(store.settings.enableEscapeToCollapse == false)
        
        // 验证重载后的独立 store 能够反序列化得到新值
        let reloadedStore = SettingsStore(userDefaults: defaults)
        #expect(reloadedStore.settings.hoverExpandDelayMs == 250)
        #expect(reloadedStore.settings.launchAtLogin == true)
        #expect(reloadedStore.settings.enableEscapeToCollapse == false)
    }
    
    @Test("验证 set 单字段写入与新增字段持久化")
    @MainActor
    func testSetSingleField() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        
        store.set(\.launcherShortcut, to: "ctrl+opt+k")
        store.set(\.showLeadingWingContent, to: false)
        store.set(\.showTrailingWingContent, to: false)
        store.set(\.disabledPluginIDs, to: ["com.canopydeck.core"])
        
        #expect(store.settings.launcherShortcut == "ctrl+opt+k")
        #expect(store.settings.showLeadingWingContent == false)
        #expect(store.settings.showTrailingWingContent == false)
        #expect(store.settings.disabledPluginIDs == ["com.canopydeck.core"])
        
        let reloadedStore = SettingsStore(userDefaults: defaults)
        #expect(reloadedStore.settings.launcherShortcut == "ctrl+opt+k")
        #expect(reloadedStore.settings.showLeadingWingContent == false)
        #expect(reloadedStore.settings.showTrailingWingContent == false)
        #expect(reloadedStore.settings.disabledPluginIDs == ["com.canopydeck.core"])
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
    
    @Test("验证重置默认值同时清空新增偏好（含插件停用集合）")
    @MainActor
    func testResetClearsExtendedSettings() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        let expected = UserSettings()
        
        store.update { settings in
            settings.enableClickOutsideToCollapse = false
            settings.enableEscapeToCollapse = false
            settings.showWingContent = false
            settings.showLeadingWingContent = false
            settings.showTrailingWingContent = false
            settings.disabledPluginIDs = ["com.canopydeck.core"]
        }
        
        store.resetToDefaults()
        
        #expect(store.settings == expected)
        #expect(store.settings.disabledPluginIDs.isEmpty)
    }
    
    // MARK: - 插件偏好持久化与 Keychain 隔离测试 (docs 6.2 / 6.4)
    
    @Test("验证插件偏好设置持久化与多字段重载")
    @MainActor
    func testPluginPreferencesPersistence() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        let pluginID = "com.canopydeck.test.plugin"
        
        store.setPluginPreference(value: .bool(true), forPluginID: pluginID, fieldID: "autoRefresh")
        store.setPluginPreference(value: .number(42.0), forPluginID: pluginID, fieldID: "interval")
        store.setPluginPreference(value: .text("hello"), forPluginID: pluginID, fieldID: "greeting")
        store.setPluginPreference(value: .selection("dark"), forPluginID: pluginID, fieldID: "theme")
        
        let prefs = store.pluginPreferences(for: pluginID)
        #expect(prefs["autoRefresh"] == .bool(true))
        #expect(prefs["interval"] == .number(42.0))
        #expect(prefs["greeting"] == .text("hello"))
        #expect(prefs["theme"] == .selection("dark"))
        
        // 验证持久化重载
        let reloadedStore = SettingsStore(userDefaults: defaults)
        let reloadedPrefs = reloadedStore.pluginPreferences(for: pluginID)
        #expect(reloadedPrefs["autoRefresh"] == .bool(true))
        #expect(reloadedPrefs["interval"] == .number(42.0))
        #expect(reloadedPrefs["greeting"] == .text("hello"))
        #expect(reloadedPrefs["theme"] == .selection("dark"))
    }
    
    @Test("验证敏感凭据经 Keychain 隔离存取且不将明文落盘至 UserDefaults")
    @MainActor
    func testPluginSecurePreferenceKeychainIsolation() throws {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        let pluginID = "com.canopydeck.test.secure.\(UUID().uuidString)"
        let fieldID = "apiKey"
        let secretToken = "super-secret-token-xyz-123"
        
        defer {
            store.removeSecureValue(forPluginID: pluginID, fieldID: fieldID)
        }
        
        store.setPluginPreference(value: .secure(secretToken), forPluginID: pluginID, fieldID: fieldID)
        
        // 1. UserDefaults 持久化载荷中严禁出现明文
        let savedData = defaults.data(forKey: SettingsStore.SETTINGS_KEY)
        let savedString = String(data: try #require(savedData), encoding: .utf8) ?? ""
        #expect(!savedString.contains(secretToken), "敏感凭据绝对禁止明文落盘 UserDefaults")
        
        // 2. 通过 pluginPreferences 能够经 Keychain 正确解析明文凭据
        let prefs = store.pluginPreferences(for: pluginID)
        #expect(prefs[fieldID] == .secure(secretToken))
        
        // 3. 删除凭据后返回空或不再命中
        store.removeSecureValue(forPluginID: pluginID, fieldID: fieldID)
        let prefsAfterDelete = store.pluginPreferences(for: pluginID)
        #expect(prefsAfterDelete[fieldID] == .secure(""))
    }
    
    @Test("验证旧版本历史载荷解码时 pluginPreferences 回落为空字典（演进向前兼容）")
    @MainActor
    func testLegacyPayloadWithoutPluginPreferencesDecodes() throws {
        let payload = try #require(legacyPayloadJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(UserSettings.self, from: payload)
        #expect(decoded.pluginPreferences.isEmpty)
    }
}

