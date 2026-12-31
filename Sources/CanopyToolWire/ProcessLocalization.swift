import Foundation

/// 工具进程与宿主共用的语言环境键。宿主写入；工具用 `resolvedLanguageCode()` / `resolvedLocale()` 读取，
/// 不要依赖 `String(localized:bundle:)`——工具进程里 `Bundle.module` 的 preferredLocalizations
/// 不跟随 `AppleLanguages`，且外部工具安装也不会附带资源包。
public enum ProcessLocalization {
    public static let environmentKey = "CANOPY_APPLE_LANGUAGES"
    /// 跟随系统时环境变量取值。
    public static let systemToken = "system"

    /// 仅限宿主应用写入或清除自身进程的 `AppleLanguages`（nil 表示跟随系统）。
    /// 禁止在工具进程调用：工具位于 `CanopyDeck.app/Contents/MacOS/` 内，写入会污染宿主偏好文件。
    public static func applyAppleLanguagesCode(_ code: String?) {
        if let code, !code.isEmpty {
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
        UserDefaults.standard.synchronize()
    }

    /// 当前应使用的界面语言：宿主强制项优先，否则按系统偏好归一到 `zh-Hans` / `en`。
    public static func resolvedLanguageCode() -> String {
        if let raw = ProcessInfo.processInfo.environment[environmentKey],
           raw != systemToken,
           !raw.isEmpty {
            return normalize(raw)
        }
        let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
        return normalize(preferred)
    }

    /// 从工具资源包按宿主语言取文案。内置工具有 sidecar；外部单文件工具不要走这条。
    public static func string(_ key: String, bundle: Bundle, table: String = "Localizable") -> String {
        lookup(key, bundle: bundle, table: table)
    }

    /// 带参数的文案；`key` 须与 String Catalog 里带 `%@` / `%lld` 的键一致。
    public static func string(
        _ key: String,
        bundle: Bundle,
        table: String = "Localizable",
        _ arguments: CVarArg...
    ) -> String {
        let template = lookup(key, bundle: bundle, table: table)
        return String(format: template, locale: resolvedLocale(), arguments: arguments)
    }

    /// 当前进程应使用的 `Locale`（优先遵循 `CANOPY_APPLE_LANGUAGES`，不读写 `UserDefaults`）。
    public static func resolvedLocale() -> Locale {
        Locale(identifier: resolvedLanguageCode())
    }

    private static func normalize(_ raw: String) -> String {
        if raw.hasPrefix("en") { return "en" }
        if raw.hasPrefix("zh") { return "zh-Hans" }
        return raw
    }

    /// 当前应使用的语言偏好链：宿主强制项优先；跟随系统时保留完整 `Locale.preferredLanguages` 与宿主对齐。
    private static func preferredLanguageCodes() -> [String] {
        if let raw = ProcessInfo.processInfo.environment[environmentKey],
           raw != systemToken,
           !raw.isEmpty {
            return [normalize(raw)]
        }
        let preferred = Locale.preferredLanguages
        return preferred.isEmpty ? ["zh-Hans"] : preferred
    }

    private static func lookup(_ key: String, bundle: Bundle, table: String) -> String {
        let preferences = preferredLanguageCodes()
        let available = bundle.localizations.filter { $0 != "Base" }
        let ordered = Bundle.preferredLocalizations(from: available, forPreferences: preferences)
        let candidates = ordered
            + [bundle.developmentLocalization].compactMap { $0 }
            + available
        var seen = Set<String>()
        for localization in candidates where seen.insert(localization).inserted {
            if let path = bundle.path(
                forResource: table,
                ofType: "strings",
                inDirectory: nil,
                forLocalization: localization
            ),
                let dict = NSDictionary(contentsOfFile: path) as? [String: String],
                let value = dict[key] {
                return value
            }
        }
        return key
    }
}
