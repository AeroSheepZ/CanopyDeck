import Foundation

/// 插件偏好设置选项（用于 Picker）
public struct PreferenceOption: Codable, Sendable, Equatable {
    public let value: String
    public let label: String
    
    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

/// 插件偏好设置字段定义（由插件声明，宿主自动渲染设置表单）
public enum PreferenceField: Codable, Sendable, Equatable {
    case toggle(id: String, label: String, defaultValue: Bool)
    case stepper(id: String, label: String, min: Double, max: Double, step: Double, defaultValue: Double)
    case text(id: String, label: String, placeholder: String, defaultValue: String)
    case secure(id: String, label: String, placeholder: String)
    case picker(id: String, label: String, options: [PreferenceOption], defaultValue: String)
    
    public var id: String {
        switch self {
        case .toggle(let id, _, _): return id
        case .stepper(let id, _, _, _, _, _): return id
        case .text(let id, _, _, _): return id
        case .secure(let id, _, _): return id
        case .picker(let id, _, _, _): return id
        }
    }
    
    public var label: String {
        switch self {
        case .toggle(_, let label, _): return label
        case .stepper(_, let label, _, _, _, _): return label
        case .text(_, let label, _, _): return label
        case .secure(_, let label, _): return label
        case .picker(_, let label, _, _): return label
        }
    }
    
    public var defaultPreferenceValue: PluginPreferenceValue {
        switch self {
        case .toggle(_, _, let defaultValue): return .bool(defaultValue)
        case .stepper(_, _, _, _, _, let defaultValue): return .number(defaultValue)
        case .text(_, _, _, let defaultValue): return .text(defaultValue)
        case .secure: return .secure("")
        case .picker(_, _, _, let defaultValue): return .selection(defaultValue)
        }
    }
}

/// 插件偏好设置 Schema
public struct PreferenceSchema: Codable, Sendable, Equatable {
    public let fields: [PreferenceField]
    
    public init(fields: [PreferenceField] = []) {
        self.fields = fields
    }
}

/// 插件偏好设置实际值类型
public enum PluginPreferenceValue: Codable, Sendable, Equatable {
    case bool(Bool)
    case number(Double)
    case text(String)
    case secure(String)
    case selection(String)
}

/// 插件偏好设置键值集合（以字段 ID 为键）
public typealias PluginPreferenceValues = [String: PluginPreferenceValue]
