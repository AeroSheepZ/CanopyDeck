import Foundation
import Observation
import Security

/// 集中式用户配置管理仓储（单一真实来源，杜绝散落的 @AppStorage）
@Observable
@MainActor
public final class SettingsStore {
    public static let SETTINGS_KEY = "com.canopydeck.settings.v1"
    private static let KEYCHAIN_SERVICE = "com.canopydeck.plugin.credentials"
    
    public static let shared = SettingsStore()
    
    public private(set) var settings: UserSettings
    
    @ObservationIgnored
    private let userDefaults: UserDefaults
    
    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if let data = userDefaults.data(forKey: Self.SETTINGS_KEY),
           let decoded = try? JSONDecoder().decode(UserSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = UserSettings()
        }
    }
    
    /// 更新并持久化设置
    public func update(_ modifier: (inout UserSettings) -> Void) {
        var current = settings
        modifier(&current)
        save(current)
    }
    
    /// 类型安全的单字段写入（统一收敛视图层的偏好写入路径）
    public func set<Value>(_ keyPath: WritableKeyPath<UserSettings, Value>, to value: Value) {
        update { $0[keyPath: keyPath] = value }
    }
    
    /// 保存设置
    public func save(_ newSettings: UserSettings) {
        self.settings = newSettings
        if let encoded = try? JSONEncoder().encode(newSettings) {
            userDefaults.set(encoded, forKey: Self.SETTINGS_KEY)
        }
        Kernel.shared.refreshToolPreferences()
    }
    
    /// 恢复默认设置
    public func resetToDefaults() {
        for (pluginID, prefs) in settings.pluginPreferences {
            for (fieldID, val) in prefs {
                if case .secure = val {
                    removeSecureValue(forPluginID: pluginID, fieldID: fieldID)
                }
            }
        }
        save(UserSettings())
    }
    
    // MARK: - Keychain 敏感凭据存取 (docs 6.2)
    
    private func keychainAccount(forPluginID pluginID: String, fieldID: String) -> String {
        "\(pluginID).\(fieldID)"
    }
    
    private func baseKeychainQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.KEYCHAIN_SERVICE,
            kSecAttrAccount as String: account
        ]
    }
    
    public func saveSecureValue(_ value: String, forPluginID pluginID: String, fieldID: String) {
        let account = keychainAccount(forPluginID: pluginID, fieldID: fieldID)
        guard let data = value.data(using: .utf8) else { return }
        let query = baseKeychainQuery(account: account)
        
        SecItemDelete(query as CFDictionary)
        
        var newAttributes = query
        newAttributes[kSecValueData as String] = data
        SecItemAdd(newAttributes as CFDictionary, nil)
    }
    
    public func getSecureValue(forPluginID pluginID: String, fieldID: String) -> String? {
        let account = keychainAccount(forPluginID: pluginID, fieldID: fieldID)
        var query = baseKeychainQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    public func removeSecureValue(forPluginID pluginID: String, fieldID: String) {
        let account = keychainAccount(forPluginID: pluginID, fieldID: fieldID)
        let query = baseKeychainQuery(account: account)
        SecItemDelete(query as CFDictionary)
    }
    
    // MARK: - 插件偏好读写 (docs 6.2 / 6.4)
    
    public func pluginPreferences(for pluginID: String) -> PluginPreferenceValues {
        var values = settings.pluginPreferences[pluginID] ?? [:]
        for (fieldID, value) in values {
            if case .secure = value {
                if let secret = getSecureValue(forPluginID: pluginID, fieldID: fieldID) {
                    values[fieldID] = .secure(secret)
                }
            }
        }
        return values
    }
    
    public func setPluginPreference(value: PluginPreferenceValue, forPluginID pluginID: String, fieldID: String) {
        if case .secure(let secret) = value {
            saveSecureValue(secret, forPluginID: pluginID, fieldID: fieldID)
            update { settings in
                var prefs = settings.pluginPreferences[pluginID] ?? [:]
                prefs[fieldID] = .secure("")
                settings.pluginPreferences[pluginID] = prefs
            }
        } else {
            update { settings in
                var prefs = settings.pluginPreferences[pluginID] ?? [:]
                prefs[fieldID] = value
                settings.pluginPreferences[pluginID] = prefs
            }
        }
    }
}
