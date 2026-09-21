import Foundation
import Observation

/// 集中式用户配置管理仓储（单一真实来源，杜绝散落的 @AppStorage）
@Observable
@MainActor
public final class SettingsStore {
    public static let SETTINGS_KEY = "com.canopydeck.settings.v1"
    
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
    }
    
    /// 恢复默认设置
    public func resetToDefaults() {
        save(UserSettings())
    }
}
