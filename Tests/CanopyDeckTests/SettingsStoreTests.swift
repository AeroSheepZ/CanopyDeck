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
        #expect(store.settings.menuBarDisplayStyle == .iconAndMetric)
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
        #expect(decoded.menuBarDisplayStyle == defaults.menuBarDisplayStyle)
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
        #expect(decoded.menuBarDisplayStyle == .iconAndMetric)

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
            settings.menuBarDisplayStyle = .iconOnly
        }
        store.set(\.disabledPluginIDs, to: ["com.canopydeck.core"])

        let reloaded = SettingsStore(userDefaults: defaults)
        #expect(reloaded.settings.hideDockIcon == false)
        #expect(reloaded.settings.launchAtLogin == true)
        #expect(reloaded.settings.menuBarDisplayStyle == .iconOnly)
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
            settings.menuBarDisplayStyle = .metricOnly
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

    @Test("损坏载荷初始化时不静默覆写原键，会写入 .corrupt-* 备份并暴露 lastLoadError")
    @MainActor
    func testCorruptPayloadQuarantinesWithoutOverwritingOriginalKey() throws {
        let defaults = makeIsolatedDefaults()
        let corruptPayload = Data("{not-valid-json".utf8)
        defaults.set(corruptPayload, forKey: SettingsStore.SETTINGS_KEY)

        let store = SettingsStore(userDefaults: defaults)

        #expect(store.lastLoadError != nil)
        #expect(store.settings == UserSettings())
        #expect(defaults.data(forKey: SettingsStore.SETTINGS_KEY) == corruptPayload)

        let backupKeys = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(SettingsStore.CORRUPT_BACKUP_PREFIX) }
            .sorted()
        #expect(backupKeys.count == 1)
        let backupKey = try #require(backupKeys.first)
        #expect(defaults.data(forKey: backupKey) == corruptPayload)

        store.resetToDefaults()
        #expect(store.lastLoadError == nil)
        let resetData = try #require(defaults.data(forKey: SettingsStore.SETTINGS_KEY))
        #expect(try JSONDecoder().decode(UserSettings.self, from: resetData) == UserSettings())
    }

    @Test("连续损坏加载不会覆盖旧备份，且最多保留最近 3 份 .corrupt-* 备份")
    @MainActor
    func testCorruptPayloadBackupsRetainLatestThreeWithoutOverwrite() throws {
        let defaults = makeIsolatedDefaults()
        var payloads: [Data] = []
        for idx in 1...4 {
            let data = Data("{broken-\(idx)".utf8)
            payloads.append(data)
            defaults.set(data, forKey: SettingsStore.SETTINGS_KEY)
            let store = SettingsStore(userDefaults: defaults)
            #expect(store.lastLoadError != nil)
            #expect(defaults.data(forKey: SettingsStore.SETTINGS_KEY) == data)
        }

        let backupKeys = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(SettingsStore.CORRUPT_BACKUP_PREFIX) }
            .sorted()
        #expect(backupKeys.count == 3)
        let backupPayloads = Set(backupKeys.compactMap { defaults.data(forKey: $0) })
        #expect(backupPayloads == Set(payloads.suffix(3)))
    }

    @Test("回归：未来时间戳备份已满 3 份时，新增损坏备份不被误删且 lastLoadError 指向真实存在的键")
    @MainActor
    func testCorruptPayloadProtectsNewBackupUnderClockSkew() throws {
        let defaults = makeIsolatedDefaults()
        let futureKeys = [
            "\(SettingsStore.CORRUPT_BACKUP_PREFIX)20991231-235957",
            "\(SettingsStore.CORRUPT_BACKUP_PREFIX)20991231-235958",
            "\(SettingsStore.CORRUPT_BACKUP_PREFIX)20991231-235959"
        ]
        for (idx, key) in futureKeys.enumerated() {
            defaults.set(Data("{\"future\":\(idx)}".utf8), forKey: key)
        }
        let corruptPayload = Data("{clock-skew-broken".utf8)
        defaults.set(corruptPayload, forKey: SettingsStore.SETTINGS_KEY)

        let store = SettingsStore(userDefaults: defaults)
        let errorMessage = try #require(store.lastLoadError)
        let backupKeys = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(SettingsStore.CORRUPT_BACKUP_PREFIX) }
            .sorted()

        #expect(backupKeys.count == 3)
        let createdKey = try #require(backupKeys.first { defaults.data(forKey: $0) == corruptPayload })
        #expect(errorMessage.contains(createdKey))
        #expect(!backupKeys.contains(futureKeys[0]))
        #expect(backupKeys.contains(futureKeys[1]))
        #expect(backupKeys.contains(futureKeys[2]))
    }

    @Test("回归：Keychain account 键使用长度前缀避免点号与冒号碰撞")
    @MainActor
    func testKeychainAccountHasNoDelimiterCollision() {
        #expect(
            SettingsStore.keychainAccount(forPluginID: "a.b", fieldID: "c")
                != SettingsStore.keychainAccount(forPluginID: "a", fieldID: "b.c")
        )
        #expect(
            SettingsStore.keychainAccount(forPluginID: "a:b", fieldID: "c")
                != SettingsStore.keychainAccount(forPluginID: "a", fieldID: "b:c")
        )
    }

    @Test("验证备份成功且用户主动保存后清除 lastLoadError")
    @MainActor
    func testSaveAfterQuarantinedLoadClearsLastLoadError() {
        let defaults = makeIsolatedDefaults()
        defaults.set(Data("{invalid".utf8), forKey: SettingsStore.SETTINGS_KEY)

        let store = SettingsStore(userDefaults: defaults)
        #expect(store.lastLoadError != nil)

        store.set(\.launchAtLogin, to: true)
        #expect(store.lastLoadError == nil)
    }

    @Test("回归：人工构造 Int.max 后缀损坏备份键时不溢出崩溃且正常生成新备份")
    @MainActor
    func testCorruptPayloadWithIntMaxSuffixDoesNotOverflow() throws {
        let defaults = makeIsolatedDefaults()
        let timestamp = SafeFileStore.formatUTCTimestamp()
        let extremeKey = "\(SettingsStore.CORRUPT_BACKUP_PREFIX)\(timestamp)-\(Int.max)"
        defaults.set(Data("{\"extreme\":true}".utf8), forKey: extremeKey)

        let corruptPayload = Data("{after-int-max".utf8)
        defaults.set(corruptPayload, forKey: SettingsStore.SETTINGS_KEY)

        let store = SettingsStore(userDefaults: defaults)
        let errorMessage = try #require(store.lastLoadError)
        let backupKeys = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(SettingsStore.CORRUPT_BACKUP_PREFIX) }

        let createdKey = try #require(backupKeys.first { defaults.data(forKey: $0) == corruptPayload })
        #expect(createdKey != extremeKey)
        #expect(errorMessage.contains(createdKey))
    }

    @Test("回归：隔离 UserDefaults suite 损坏备份不读取宿主 bundleIdentifier 域")
    @MainActor
    func testIsolatedDefaultsSuiteDoesNotInspectHostBundleDomain() throws {
        let suiteA = "test.canopydeck.settings.a.\(UUID().uuidString)"
        let suiteB = "test.canopydeck.settings.b.\(UUID().uuidString)"
        let defaultsA = try #require(UserDefaults(suiteName: suiteA))
        let defaultsB = try #require(UserDefaults(suiteName: suiteB))
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let foreignKey = "\(SettingsStore.CORRUPT_BACKUP_PREFIX)20990101-000000"
        defaultsB.set(Data("{\"other\":true}".utf8), forKey: foreignKey)

        let corruptA = Data("{broken-a".utf8)
        defaultsA.set(corruptA, forKey: SettingsStore.SETTINGS_KEY)
        let storeA = SettingsStore(userDefaults: defaultsA)

        #expect(storeA.lastLoadError != nil)
        #expect(defaultsB.data(forKey: foreignKey) != nil)
        #expect(defaultsA.persistentDomain(forName: suiteA)?.keys.contains { $0.hasPrefix(SettingsStore.CORRUPT_BACKUP_PREFIX) } == true)
    }

    @Test("回归：损坏备份失败锁定期间拒写原键与 Keychain，恢复默认后解除锁定")
    @MainActor
    func testCorruptBackupPendingLocksWritesAndKeychainUntilReset() throws {
        let defaults = makeIsolatedDefaults()
        let now = Date()
        let maxUsableSuffix = Int.max - 1
        // 预先占满当前与下一 UTC 秒的 Int.max - 1 序号，确定性触发备份失败且无跨秒抖动。
        for delta in 0...1 {
            let ts = SafeFileStore.formatUTCTimestamp(now.addingTimeInterval(TimeInterval(delta)))
            defaults.set(Data("{\"cap\":true}".utf8), forKey: "\(SettingsStore.CORRUPT_BACKUP_PREFIX)\(ts)-\(maxUsableSuffix)")
        }
        let corruptPayload = Data("{locked-broken".utf8)
        defaults.set(corruptPayload, forKey: SettingsStore.SETTINGS_KEY)

        let pluginID = "test.canopydeck.lock.\(UUID().uuidString)"
        let fieldID = "apiKey"
        let store = SettingsStore(userDefaults: defaults)
        defer { _ = store.removeSecureValue(forPluginID: pluginID, fieldID: fieldID) }

        let errorMessage = try #require(store.lastLoadError)
        #expect(errorMessage.contains("备份失败"))

        store.set(\.launchAtLogin, to: true)
        var manual = UserSettings()
        manual.menuBarDisplayStyle = .iconOnly
        store.save(manual)
        #expect(defaults.data(forKey: SettingsStore.SETTINGS_KEY) == corruptPayload)
        #expect(store.lastLoadError != nil)

        store.setPluginPreference(value: .secure("secret-should-not-persist"), forPluginID: pluginID, fieldID: fieldID)
        #expect(store.settings.pluginPreferences[pluginID]?[fieldID] == nil)
        #expect(store.getSecureValue(forPluginID: pluginID, fieldID: fieldID) == nil)

        store.resetToDefaults()
        #expect(store.lastLoadError == nil)
        let resetData = try #require(defaults.data(forKey: SettingsStore.SETTINGS_KEY))
        #expect(resetData != corruptPayload)

        store.set(\.launchAtLogin, to: true)
        #expect(store.settings.launchAtLogin == true)
    }

    @Test("迁移：旧键 showMenuBarMetric 映射到 menuBarDisplayStyle，新键优先且未知枚举/错型旧键不牵连权限重置")
    func testMigrateLegacyShowMenuBarMetric() throws {
        let falseLegacy = try #require("{\"showMenuBarMetric\":false}".data(using: .utf8))
        let decodedFalse = try JSONDecoder().decode(UserSettings.self, from: falseLegacy)
        #expect(decodedFalse.menuBarDisplayStyle == .iconOnly)

        let trueLegacy = try #require("{\"showMenuBarMetric\":true}".data(using: .utf8))
        let decodedTrue = try JSONDecoder().decode(UserSettings.self, from: trueLegacy)
        #expect(decodedTrue.menuBarDisplayStyle == .iconAndMetric)

        let bothPayload = try #require("{\"showMenuBarMetric\":false,\"menuBarDisplayStyle\":\"metricOnly\"}".data(using: .utf8))
        let decodedBoth = try JSONDecoder().decode(UserSettings.self, from: bothPayload)
        #expect(decodedBoth.menuBarDisplayStyle == .metricOnly)

        let reencoded = try JSONEncoder().encode(decodedBoth)
        let text = try #require(String(data: reencoded, encoding: .utf8))
        #expect(!text.contains("showMenuBarMetric"))
        #expect(text.contains("menuBarDisplayStyle"))

        // 回归：未知枚举字符串或类型异常的旧键不得抛错重置 assistantHiddenCommandIDs / disabledPluginIDs。
        let futureEnumPayload = try #require("""
        {
            "menuBarDisplayStyle": "futureStyle",
            "appLanguage": "fr-FR",
            "appAppearance": "sepia",
            "assistantHiddenCommandIDs": ["com.canopydeck.plugin.openinterminal.openInTerminal"],
            "disabledPluginIDs": ["com.canopydeck.plugin.clipboard"]
        }
        """.data(using: .utf8))
        let decodedFuture = try JSONDecoder().decode(UserSettings.self, from: futureEnumPayload)
        #expect(decodedFuture.menuBarDisplayStyle == .iconAndMetric)
        #expect(decodedFuture.appLanguage == .system)
        #expect(decodedFuture.appAppearance == .system)
        #expect(decodedFuture.assistantHiddenCommandIDs == ["com.canopydeck.plugin.openinterminal.openInTerminal"])
        #expect(decodedFuture.disabledPluginIDs == ["com.canopydeck.plugin.clipboard"])

        let badLegacyTypePayload = try #require("""
        {
            "showMenuBarMetric": "false",
            "menuBarDisplayStyle": "iconOnly",
            "assistantHiddenCommandIDs": ["com.canopydeck.plugin.ports.refresh"]
        }
        """.data(using: .utf8))
        let decodedBadLegacy = try JSONDecoder().decode(UserSettings.self, from: badLegacyTypePayload)
        #expect(decodedBadLegacy.menuBarDisplayStyle == .iconOnly)
        #expect(decodedBadLegacy.assistantHiddenCommandIDs == ["com.canopydeck.plugin.ports.refresh"])
    }
}
