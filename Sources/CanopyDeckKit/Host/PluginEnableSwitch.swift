import Foundation

/// 插件页启用开关怎么读、什么时候能拨。
/// 开关只表示偏好。依赖的服务没开时，工具不在跑，但偏好仍可以是开。
public enum PluginEnableSwitch {
    /// 界面上是否显示为开。不把「服务没放行」写成关。
    /// `serviceBlocked` 不参与结果。留在参数里，测试才能锁住「挡住时仍按偏好显示」。
    public static func showsOn(preferenceEnabled: Bool, serviceBlocked: Bool) -> Bool {
        _ = serviceBlocked
        return preferenceEnabled
    }

    /// 服务没开时不能从关拨到开。已经开着的可以关掉，避免服务恢复后自己起来。
    public static func allowsToggle(preferenceEnabled: Bool, serviceBlocked: Bool) -> Bool {
        !serviceBlocked || preferenceEnabled
    }
}
