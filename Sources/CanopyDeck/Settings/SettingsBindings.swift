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

    /// 为 CGFloat 型几何偏好字段生成「整数点步进」双向绑定，读/写均钳制到给定步进区间
    ///
    /// 热区跨度 / 高度这类几何字段以 CGFloat 存储、界面以整数点步进编辑（get 取整、set 还原几何量），
    /// 收敛逐字段手写 Binding 的重复样板。钳制两侧同置：读侧收敛历史载荷中的越界值
    /// （旧版 `EXTERNAL_HOT_ZONE_SPAN` 允许 120~240，新下限提到等效紧凑胶囊宽后这些旧值越界，
    /// 若读到 Stepper 会造成首次步进即跳变），写侧杜绝界面注入非法值污染偏好。
    func integerBinding(
        _ keyPath: WritableKeyPath<UserSettings, CGFloat>,
        range: ClosedRange<Int>
    ) -> Binding<Int> {
        Binding(
            get: {
                let raw = Int(self.settings[keyPath: keyPath])
                return min(max(raw, range.lowerBound), range.upperBound)
            },
            set: { newValue in
                let clamped = min(max(newValue, range.lowerBound), range.upperBound)
                self.set(keyPath, to: CGFloat(clamped))
            }
        )
    }
}
