import CanopyToolWire
import Foundation
import Observation
import Security

/// 集中式用户配置管理仓储（单一真实来源，杜绝散落的 @AppStorage）
@Observable
@MainActor
public final class SettingsStore {
    public static let SETTINGS_KEY = "com.canopydeck.settings.v1"
    public static let CORRUPT_BACKUP_PREFIX = "\(SETTINGS_KEY).corrupt-"
    private static let KEYCHAIN_SERVICE = "com.canopydeck.plugin.credentials"
    private static let MAX_CORRUPT_BACKUPS = SafeFileStore.MAX_CORRUPT_BACKUPS
    private static let MAX_CORRUPT_COLLISION_ATTEMPTS = 1_000
    private static let LOG_TAG = "SettingsStore"

    public static let shared = SettingsStore()

    public private(set) var settings: UserSettings
    /// 启动时若现有设置载荷损坏，记录错误上下文与备份键名，供诊断与界面提示。
    public private(set) var lastLoadError: String?

    @ObservationIgnored
    private let userDefaults: UserDefaults
    @ObservationIgnored
    private let domainName: String?
    @ObservationIgnored
    private var corruptBackupPending = false

    public init(userDefaults: UserDefaults = .standard, domainName: String? = nil) {
        self.userDefaults = userDefaults
        self.domainName = domainName ?? (userDefaults === UserDefaults.standard ? Bundle.main.bundleIdentifier : nil)
        if let data = userDefaults.data(forKey: Self.SETTINGS_KEY) {
            do {
                self.settings = try JSONDecoder().decode(UserSettings.self, from: data)
                self.lastLoadError = nil
                self.corruptBackupPending = false
            } catch {
                let backupKey = Self.backupCorruptPayload(data, in: userDefaults, domainName: self.domainName)
                let message: String
                if let backupKey {
                    self.corruptBackupPending = false
                    message = "设置载荷解码失败，已备份至 \(backupKey)，暂以默认值运行且未覆盖原键：\(error)"
                } else {
                    self.corruptBackupPending = true
                    message = "设置载荷解码失败，备份失败，暂以默认值运行且已阻止静默覆盖原键：\(error)"
                }
                SafeFileStore.logError(message, tag: Self.LOG_TAG)
                self.settings = UserSettings()
                self.lastLoadError = message
            }
        } else {
            self.settings = UserSettings()
            self.lastLoadError = nil
            self.corruptBackupPending = false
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
        _ = persist(newSettings)
    }

    /// 恢复默认设置
    public func resetToDefaults() {
        var nextSettings = UserSettings()
        for (pluginID, prefs) in settings.pluginPreferences {
            for (fieldID, val) in prefs {
                if case .secure = val {
                    if !removeSecureValue(forPluginID: pluginID, fieldID: fieldID) {
                        SafeFileStore.logError(
                            "恢复默认时未能删除 Keychain 凭据，保留引用以防孤儿凭据（plugin=\(pluginID), field=\(fieldID)）",
                            tag: Self.LOG_TAG
                        )
                        var retained = nextSettings.pluginPreferences[pluginID] ?? [:]
                        retained[fieldID] = .secure("")
                        nextSettings.pluginPreferences[pluginID] = retained
                    }
                }
            }
        }
        _ = persist(nextSettings, forceOverwrite: true)
    }

    @discardableResult
    private func persist(_ newSettings: UserSettings, forceOverwrite: Bool = false) -> Bool {
        if corruptBackupPending && !forceOverwrite {
            let message = "原损坏设置尚未成功备份，已拒绝覆盖原键（可通过恢复默认强制重置）"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            Kernel.shared.log("[SettingsStore] \(message)")
            return false
        }
        do {
            let encoded = try JSONEncoder().encode(newSettings)
            self.settings = newSettings
            userDefaults.set(encoded, forKey: Self.SETTINGS_KEY)
            if forceOverwrite {
                corruptBackupPending = false
            }
            if lastLoadError != nil && !corruptBackupPending {
                lastLoadError = nil
            }
            Kernel.shared.refreshToolPreferences()
            return true
        } catch {
            let message = "设置编码失败，已保留原持久化配置：\(error)"
            SafeFileStore.logError(message, tag: Self.LOG_TAG)
            Kernel.shared.log("[SettingsStore] \(message)")
            return false
        }
    }

    // MARK: - Keychain 敏感凭据存取 (docs 6.2)

    static func keychainAccount(forPluginID pluginID: String, fieldID: String) -> String {
        "\(pluginID.utf8.count):\(pluginID):\(fieldID)"
    }

    private func baseKeychainQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.KEYCHAIN_SERVICE,
            kSecAttrAccount as String: account
        ]
    }

    @discardableResult
    public func saveSecureValue(_ value: String, forPluginID pluginID: String, fieldID: String) -> Bool {
        let account = Self.keychainAccount(forPluginID: pluginID, fieldID: fieldID)
        guard let data = value.data(using: .utf8) else {
            SafeFileStore.logError("Keychain 凭据 UTF-8 编码失败（plugin=\(pluginID), field=\(fieldID)）", tag: Self.LOG_TAG)
            return false
        }
        let query = baseKeychainQuery(account: account)
        let updateAttributes: [String: Any] = [kSecValueData as String: data]

        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus != errSecItemNotFound {
            SafeFileStore.logError(
                "Keychain 更新凭据失败（plugin=\(pluginID), field=\(fieldID), status=\(updateStatus)）",
                tag: Self.LOG_TAG
            )
            return false
        }

        var newAttributes = query
        newAttributes[kSecValueData as String] = data
        let addStatus = SecItemAdd(newAttributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            SafeFileStore.logError(
                "Keychain 写入凭据失败（plugin=\(pluginID), field=\(fieldID), status=\(addStatus)）",
                tag: Self.LOG_TAG
            )
            return false
        }
        return true
    }

    public func getSecureValue(forPluginID pluginID: String, fieldID: String) -> String? {
        let account = Self.keychainAccount(forPluginID: pluginID, fieldID: fieldID)
        var query = baseKeychainQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            SafeFileStore.logError(
                "Keychain 读取凭据失败（plugin=\(pluginID), field=\(fieldID), status=\(status)）",
                tag: Self.LOG_TAG
            )
            return nil
        }
        guard let data = result as? Data else {
            SafeFileStore.logError("Keychain 凭据数据类型异常（plugin=\(pluginID), field=\(fieldID)）", tag: Self.LOG_TAG)
            return nil
        }
        guard let text = String(data: data, encoding: .utf8) else {
            SafeFileStore.logError("Keychain 凭据 UTF-8 解码失败（plugin=\(pluginID), field=\(fieldID)）", tag: Self.LOG_TAG)
            return nil
        }
        return text
    }

    @discardableResult
    public func removeSecureValue(forPluginID pluginID: String, fieldID: String) -> Bool {
        let account = Self.keychainAccount(forPluginID: pluginID, fieldID: fieldID)
        let query = baseKeychainQuery(account: account)
        let deleteStatus = SecItemDelete(query as CFDictionary)
        if deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound {
            return true
        }
        SafeFileStore.logError(
            "Keychain 删除凭据失败（plugin=\(pluginID), field=\(fieldID), status=\(deleteStatus)）",
            tag: Self.LOG_TAG
        )
        return false
    }

    // MARK: - 损坏载荷备份

    private static func existingKeys(in userDefaults: UserDefaults, domainName: String?) -> [String] {
        if let domainName, let domain = userDefaults.persistentDomain(forName: domainName) {
            return Array(domain.keys)
        }
        return Array(userDefaults.dictionaryRepresentation().keys)
    }

    private static func backupCorruptPayload(_ data: Data, in userDefaults: UserDefaults, domainName: String?) -> String? {
        let timestamp = SafeFileStore.formatUTCTimestamp()
        let keys = existingKeys(in: userDefaults, domainName: domainName)
        let startSuffix = nextCorruptSuffix(in: keys, timestamp: timestamp)

        for offset in 0..<MAX_CORRUPT_COLLISION_ATTEMPTS {
            let (suffix, overflow) = startSuffix.addingReportingOverflow(offset)
            if overflow || suffix >= Int.max { break }
            let candidateKey = suffix == 0
                ? "\(CORRUPT_BACKUP_PREFIX)\(timestamp)"
                : "\(CORRUPT_BACKUP_PREFIX)\(timestamp)-\(suffix)"
            guard userDefaults.object(forKey: candidateKey) == nil else { continue }
            userDefaults.set(data, forKey: candidateKey)
            let updatedKeys = existingKeys(in: userDefaults, domainName: domainName)
            let staleKeys = SafeFileStore.backupsToPrune(
                names: updatedKeys,
                prefix: CORRUPT_BACKUP_PREFIX,
                protecting: candidateKey,
                keepCount: MAX_CORRUPT_BACKUPS
            )
            for staleKey in staleKeys {
                userDefaults.removeObject(forKey: staleKey)
            }
            return candidateKey
        }

        SafeFileStore.logError("损坏设置备份序号已耗尽（timestamp=\(timestamp)）", tag: LOG_TAG)
        return nil
    }

    private static func nextCorruptSuffix(in keys: [String], timestamp: String) -> Int {
        var maxSuffix: Int?
        for key in keys {
            guard let parsed = SafeFileStore.parseCorruptBackupName(key, prefix: CORRUPT_BACKUP_PREFIX),
                  parsed.timestamp == timestamp else {
                continue
            }
            maxSuffix = max(maxSuffix ?? parsed.suffix, parsed.suffix)
        }
        guard let currentMax = maxSuffix else { return 0 }
        let (next, overflow) = currentMax.addingReportingOverflow(1)
        return overflow ? Int.max : next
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
            guard !corruptBackupPending else {
                SafeFileStore.logError(
                    "原损坏设置尚未成功备份，拒绝写入 Keychain 凭据以防产生孤儿凭据（plugin=\(pluginID), field=\(fieldID)）",
                    tag: Self.LOG_TAG
                )
                return
            }
            guard saveSecureValue(secret, forPluginID: pluginID, fieldID: fieldID) else {
                return
            }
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
