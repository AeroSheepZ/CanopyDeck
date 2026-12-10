import AppKit
import Foundation
import CanopyToolWire

public extension Notification.Name {
    /// 设置窗、命令面板与 HUD 的外观偏好已变更。各窗口各自锁 `appearance`，不改 `NSApp.appearance`。刘海不跟这项。
    static let canopyDeckAppearanceDidChange = Notification.Name("canopyDeckAppearanceDidChange")
}

/// 界面语言。默认跟随系统；强制项写入本应用的 AppleLanguages，并传给工具进程。
public enum AppLanguagePreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case chineseSimplified = "zh-Hans"
    case english = "en"

    public var id: String { rawValue }

    public var menuTitle: String {
        switch self {
        case .system:
            return String(localized: "跟随系统", bundle: .module)
        case .chineseSimplified:
            return String(localized: "简体中文", bundle: .module)
        case .english:
            return "English"
        }
    }

    /// 传给工具进程的环境变量值。跟随系统时必须是 systemToken，禁止改写为级联后的具体语言 code。
    public var processEnvironmentValue: String {
        switch self {
        case .system: return ProcessLocalization.systemToken
        case .chineseSimplified, .english: return rawValue
        }
    }

    /// 语言偏好从 from 变到 to 时，是否需要重开进程才能整页换上 Bundle 文案（与系统按应用语言相同）。
    public static func shouldRelaunch(from: AppLanguagePreference, to: AppLanguagePreference) -> Bool {
        from != to
    }

    public func applyToProcess() {
        switch self {
        case .system:
            ProcessLocalization.applyAppleLanguagesCode(nil)
        case .chineseSimplified, .english:
            ProcessLocalization.applyAppleLanguagesCode(rawValue)
        }
    }
}

/// 设置窗、命令面板与 HUD 的外观。只锁窗口 `appearance`，不改 `NSApp.appearance`。刘海固定深色，不读这项。
public enum AppAppearancePreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var menuTitle: String {
        switch self {
        case .system:
            return String(localized: "跟随系统", bundle: .module)
        case .light:
            return String(localized: "浅色", bundle: .module)
        case .dark:
            return String(localized: "深色", bundle: .module)
        }
    }

    /// nil 表示继承系统；非 nil 时由窗口显式锁定。
    public var windowAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
