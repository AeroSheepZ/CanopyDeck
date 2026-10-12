import SwiftUI
import CanopyDeckKit

/// 偏好设置的泛型 Binding 工厂：统一收敛视图层写入路径，消除逐字段手写 Binding 的重复样板
extension SettingsStore {
    /// 为指定偏好字段生成双向绑定（读取即时生效，写入统一经 SettingsStore 持久化）
    func binding<Value>(_ keyPath: WritableKeyPath<UserSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in self.set(keyPath, to: newValue) }
        )
    }
}
