import Foundation

/// 工具进程与宿主共用的语言环境键。宿主写入，工具启动时读入本进程的 AppleLanguages。
public enum ProcessLocalization {
    public static let environmentKey = "CANOPY_APPLE_LANGUAGES"
    /// 跟随系统时环境变量取值。
    public static let systemToken = "system"

    /// 工具进程入口最先调用：按宿主传入的语言偏好写入本进程 UserDefaults。
    public static func bootstrapFromEnvironment() {
        guard let raw = ProcessInfo.processInfo.environment[environmentKey] else { return }
        applyAppleLanguagesCode(raw == systemToken ? nil : raw)
    }

    /// 写入或清除本进程的 AppleLanguages。nil 表示跟随系统。
    public static func applyAppleLanguagesCode(_ code: String?) {
        if let code, !code.isEmpty {
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
        UserDefaults.standard.synchronize()
    }
}
