import Foundation

/// 插件偏好的一项值。secure 只进 Keychain，不进 UserDefaults 明文。
public enum PluginPreferenceValue: Codable, Sendable, Equatable {
    case bool(Bool)
    case number(Double)
    case text(String)
    case secure(String)
    case selection(String)
}

public typealias PluginPreferenceValues = [String: PluginPreferenceValue]

/// 选择项。value 写入偏好，label 只用于设置页。
public struct PluginPreferenceOption: Identifiable, Equatable, Sendable {
    public var value: String
    public var label: String

    public var id: String { value }

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

/// 一个插件在设置里要画的字段。由工具登记，宿主不自己编字段表。
public enum PluginPreferenceField: Identifiable, Equatable, Sendable {
    case toggle(id: String, label: String, defaultValue: Bool)
    case stepper(id: String, label: String, min: Double, max: Double, step: Double, defaultValue: Double)
    case text(id: String, label: String, placeholder: String, defaultValue: String)
    case secure(id: String, label: String, placeholder: String)
    case picker(id: String, label: String, options: [PluginPreferenceOption], defaultValue: String)

    public var id: String {
        switch self {
        case .toggle(let id, _, _),
             .stepper(let id, _, _, _, _, _),
             .text(let id, _, _, _),
             .secure(let id, _, _),
             .picker(let id, _, _, _):
            return id
        }
    }
}

/// 设置侧栏里的一页插件偏好。
public struct PluginPreferencePage: Identifiable, Equatable, Sendable {
    public let pluginID: String
    public var title: String
    public var fields: [PluginPreferenceField]

    public var id: String { pluginID }

    public init(pluginID: String, title: String, fields: [PluginPreferenceField]) {
        self.pluginID = pluginID
        self.title = title
        self.fields = fields
    }
}
