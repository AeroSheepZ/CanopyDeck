import Foundation
import Testing
@testable import CanopyDeckKit
import CanopyToolWire

@Suite("SettingsStore 偏好仓储测试")
struct SettingsStoreTests {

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

        #expect(store.settings.launchAtLogin == false)
        #expect(store.settings.hideDockIcon == UserSettings.DEFAULT_HIDE_DOCK_ICON)
        #expect(store.settings.showMenuBarMetric == true)
        #expect(store.settings.appLanguage == .system)
        #expect(store.settings.appAppearance == .system)
        #expect(store.settings.disabledPluginIDs.isEmpty)
        #expect(store.settings.pinnedProjectIDs.isEmpty)
        #expect(store.settings.lastScriptByProject.isEmpty)
    }

    @Test("验证置顶项目与默认脚本字段兼容旧载荷并可往返持久化")
    @MainActor
    func testPinnedProjectsAndLastScriptRoundTrip() throws {
        let legacy = try #require("{\"launchAtLogin\":false}".data(using: .utf8))
        let decodedLegacy = try JSONDecoder().decode(UserSettings.self, from: legacy)
        #expect(decodedLegacy.pinnedProjectIDs.isEmpty)
        #expect(decodedLegacy.lastScriptByProject.isEmpty)

        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        store.update { settings in
            settings.pinnedProjectIDs = ["/tmp/app-a", "custom:worker-1"]
            settings.lastScriptByProject = ["/tmp/app-a": "dev:mp-weixin"]
        }
        let reloaded = SettingsStore(userDefaults: defaults)
        #expect(reloaded.settings.pinnedProjectIDs == ["/tmp/app-a", "custom:worker-1"])
        #expect(reloaded.settings.lastScriptByProject == ["/tmp/app-a": "dev:mp-weixin"])

        let dupJSON = """
        {"pinnedProjectIDs":["/tmp/a","","/tmp/a","custom:c1","custom:c1"]}
        """
        let decodedDup = try JSONDecoder().decode(UserSettings.self, from: Data(dupJSON.utf8))
        #expect(decodedDup.pinnedProjectIDs == ["/tmp/a", "custom:c1"])
    }

    @Test("验证旧版本持久化载荷可兼容解码")
    @MainActor
    func testLegacyPayloadDecoding() throws {
        let payload = try #require(legacyPayloadJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(UserSettings.self, from: payload)
        let defaults = UserSettings()

        #expect(decoded.launchAtLogin == true)
        #expect(decoded.showMenuBarMetric == defaults.showMenuBarMetric)
        #expect(decoded.disabledPluginIDs == defaults.disabledPluginIDs)
        #expect(decoded.appLanguage == .system)
        #expect(decoded.appAppearance == .system)
    }

    @Test("回归：跟随系统时工具环境键必须是 systemToken，不得改用级联 AppleLanguages 的具体 code")
    func testSystemLanguageToolEnvIsTokenNotCascadedDefaults() {
        #expect(AppLanguagePreference.system.processEnvironmentValue == ProcessLocalization.systemToken)
        #expect(AppLanguagePreference.english.processEnvironmentValue == "en")
        #expect(AppLanguagePreference.chineseSimplified.processEnvironmentValue == "zh-Hans")

        UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        if let cascaded = UserDefaults.standard.array(forKey: "AppleLanguages") as? [String],
           let first = cascaded.first {
            #expect(AppLanguagePreference.system.processEnvironmentValue != first)
        }
    }

    @Test("回归：ProcessLocalization.resolvedLocale 只读环境变量且不写入持久化 AppleLanguages")
    func testProcessLocalizationResolvedLocaleDoesNotWriteDefaults() {
        let key = ProcessLocalization.environmentKey
        let previousEnv = getenv(key).map { String(cString: $0) }
        func persistentAppleLanguages() -> [String]? {
            CFPreferencesCopyValue(
                "AppleLanguages" as CFString,
                kCFPreferencesCurrentApplication,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            ) as? [String]
        }
        let beforePersistent = persistentAppleLanguages()
        defer {
            if let previousEnv {
                setenv(key, previousEnv, 1)
            } else {
                unsetenv(key)
            }
        }

        setenv(key, "en", 1)
        #expect(ProcessLocalization.resolvedLanguageCode() == "en")
        #expect(ProcessLocalization.resolvedLocale().identifier == "en")

        setenv(key, "zh-Hans", 1)
        #expect(ProcessLocalization.resolvedLanguageCode() == "zh-Hans")
        #expect(ProcessLocalization.resolvedLocale().identifier == "zh-Hans")

        #expect(persistentAppleLanguages() == beforePersistent)
    }

    @Test("回归：恢复默认后语言有变才需要重开进程")
    func testRelaunchPredicateForLanguageRestore() {
        #expect(AppLanguagePreference.shouldRelaunch(from: .english, to: .system))
        #expect(AppLanguagePreference.shouldRelaunch(from: .chineseSimplified, to: .english))
        #expect(!AppLanguagePreference.shouldRelaunch(from: .system, to: .system))
    }

    @Test("验证携带已废弃字段的历史载荷仍可解码，且重新编码不再写出废弃字段")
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
            "showWingContent": false,
            "showLeadingWingContent": false,
            "showTrailingWingContent": false,
            "disabledShellIDs": ["com.canopydeck.shell.notch"],
            "launcherShortcut": "ctrl+opt+space",
            "installedExternalTools": [{"repository": "AeroSheepZ/CanopyText", "commit": "abc", "id": "com.canopydeck.plugin.text", "name": "转换器", "executable": "CanopyText", "permissions": [], "serviceDependencies": [], "publishesStatus": false}]
        }
        """.data(using: .utf8))

        let decoded = try JSONDecoder().decode(UserSettings.self, from: payload)

        #expect(decoded.launchAtLogin == true)
        #expect(decoded.showMenuBarMetric == true)

        let reencoded = try JSONEncoder().encode(decoded)
        let json = try #require(String(data: reencoded, encoding: .utf8))
        for deprecatedKey in [
            "enableHoverToExpand",
            "isMotionReduced",
            "enableExternalHotZone",
            "externalHotZoneSpan",
            "externalHotZoneDepth",
            "hoverExpandDelayMs",
            "collapseDelayMs",
            "enableClickOutsideToCollapse",
            "enableEscapeToCollapse",
            "showWingContent",
            "showLeadingWingContent",
            "showTrailingWingContent",
            "disabledShellIDs",
            "launcherShortcut",
            "installedExternalTools"
        ] {
            #expect(!json.contains(deprecatedKey))
        }
    }

    @Test("验证 update 与 set 写入并持久化生效")
    @MainActor
    func testUpdateAndSetSettings() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)

        store.update { settings in
            settings.hideDockIcon = false
            settings.launchAtLogin = true
            settings.showMenuBarMetric = false
        }
        store.set(\.disabledPluginIDs, to: ["com.canopydeck.core"])

        let reloaded = SettingsStore(userDefaults: defaults)
        #expect(reloaded.settings.hideDockIcon == false)
        #expect(reloaded.settings.launchAtLogin == true)
        #expect(reloaded.settings.showMenuBarMetric == false)
        #expect(reloaded.settings.disabledPluginIDs == ["com.canopydeck.core"])
    }

    @Test("验证重置为默认值清空停用工具与指标偏好")
    @MainActor
    func testResetToDefaults() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)

        store.update { settings in
            settings.hideDockIcon = false
            settings.launchAtLogin = true
            settings.showMenuBarMetric = false
            settings.disabledPluginIDs = ["com.canopydeck.core"]
        }

        store.resetToDefaults()

        #expect(store.settings == UserSettings())
        #expect(store.settings.disabledPluginIDs.isEmpty)
    }

    @Test("验证工具偏好设置持久化与多字段重载")
    @MainActor
    func testPluginPreferencesPersistence() {
        let defaults = makeIsolatedDefaults()
        let store = SettingsStore(userDefaults: defaults)
        let pluginID = "com.canopydeck.test.plugin"

        store.setPluginPreference(value: .bool(true), forPluginID: pluginID, fieldID: "autoRefresh")
        store.setPluginPreference(value: .number(42.0), forPluginID: pluginID, fieldID: "interval")
        store.setPluginPreference(value: .text("hello"), forPluginID: pluginID, fieldID: "greeting")
        store.setPluginPreference(value: .selection("dark"), forPluginID: pluginID, fieldID: "theme")

        let reloadedPrefs = SettingsStore(userDefaults: defaults).pluginPreferences(for: pluginID)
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

        let savedData = defaults.data(forKey: SettingsStore.SETTINGS_KEY)
        let savedString = String(data: try #require(savedData), encoding: .utf8) ?? ""
        #expect(!savedString.contains(secretToken), "敏感凭据绝对禁止明文落盘 UserDefaults")

        let prefs = store.pluginPreferences(for: pluginID)
        #expect(prefs[fieldID] == .secure(secretToken))

        store.removeSecureValue(forPluginID: pluginID, fieldID: fieldID)
        #expect(store.pluginPreferences(for: pluginID)[fieldID] == .secure(""))
    }

    @Test("迁移：旧键 mcpHiddenCommandIDs 继承至 assistantHiddenCommandIDs 且重编码不再写出旧键")
    func testMigrateLegacyMcpHiddenCommandIDs() throws {
        let payload = try #require("""
        {
            "mcpHiddenCommandIDs": ["com.example.cmd.a", "com.example.cmd.b"]
        }
        """.data(using: .utf8))

        let decoded = try JSONDecoder().decode(UserSettings.self, from: payload)
        #expect(decoded.assistantHiddenCommandIDs == ["com.example.cmd.a", "com.example.cmd.b"])

        let reencoded = try JSONEncoder().encode(decoded)
        let text = String(data: reencoded, encoding: .utf8) ?? ""
        #expect(!text.contains("mcpHiddenCommandIDs"))
        #expect(text.contains("assistantHiddenCommandIDs"))
    }

    @Test("迁移：新旧隐藏命令键同时存在时以 assistantHiddenCommandIDs 为准")
    func testAssistantHiddenCommandIDsTakesPrecedence() throws {
        let payload = try #require("""
        {
            "mcpHiddenCommandIDs": ["com.example.old"],
            "assistantHiddenCommandIDs": ["com.example.new"]
        }
        """.data(using: .utf8))

        let decoded = try JSONDecoder().decode(UserSettings.self, from: payload)
        #expect(decoded.assistantHiddenCommandIDs == ["com.example.new"])
    }
}
