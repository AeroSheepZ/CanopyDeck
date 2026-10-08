import Foundation

/// 纯 Codable 尺寸结构体（解耦 CoreGraphics，供跨进程通信）
public struct PluginSize: Codable, Sendable, Equatable {
    public let width: Double
    public let height: Double
    
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// 布局间距枚举档位（具体数值由宿主映射 FluidTheme 具名常量）
public enum PluginSpacing: String, Codable, Sendable {
    case compact
    case regular
    case loose
}

/// 相对尺寸档位（具体像素由宿主映射）
public enum PluginRelativeSize: String, Codable, Sendable {
    case small
    case medium
    case large
    /// 仪表读数。字号由宿主映射，介于正文与空态大图标之间。
    case readout
}

/// 文本排版样式
public struct PluginTextStyle: Codable, Sendable, Equatable {
    public let fontScale: PluginRelativeSize
    public let isBold: Bool
    public let isSecondary: Bool
    
    public init(
        fontScale: PluginRelativeSize = .medium,
        isBold: Bool = false,
        isSecondary: Bool = false
    ) {
        self.fontScale = fontScale
        self.isBold = isBold
        self.isSecondary = isSecondary
    }
}

/// 徽标组件描述
public struct PluginBadge: Codable, Sendable, Equatable {
    public let text: String
    public let colorName: String?
    
    public init(text: String, colorName: String? = nil) {
        self.text = text
        self.colorName = colorName
    }
}

/// 表单组件描述
public struct PluginForm: Codable, Sendable, Equatable {
    public let fields: [PreferenceField]
    public let submitButtonTitle: String
    
    public init(fields: [PreferenceField] = [], submitButtonTitle: String = "确定") {
        self.fields = fields
        self.submitButtonTitle = submitButtonTitle
    }
}

/// 列表项描述
public struct PluginListItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let iconSystemName: String?
    
    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        iconSystemName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.iconSystemName = iconSystemName
    }
}

/// 列表容器描述（对标 Raycast List 架构）
public struct PluginList: Codable, Sendable, Equatable {
    public let items: [PluginListItem]
    public let searchable: Bool
    
    public init(items: [PluginListItem] = [], searchable: Bool = false) {
        self.items = items
        self.searchable = searchable
    }
}

/// 波形色调。具体颜色由宿主映射，插件只声明语义。
public enum PluginWaveTone: String, Codable, Sendable, Equatable {
    case neutral
    case warning
}

/// 波形统计图。`samples` 为从旧到新的 0 到 1 占比，靠右对齐画在 `capacity` 个槽位上。
public struct PluginWave: Codable, Sendable, Equatable {
    public let samples: [Double]
    public let capacity: Int
    public let tone: PluginWaveTone
    
    public init(samples: [Double], capacity: Int, tone: PluginWaveTone = .neutral) {
        self.samples = samples
        self.capacity = capacity
        self.tone = tone
    }
}

/// 可点击动作按钮描述
public struct PluginActionButton: Codable, Sendable, Equatable {
    public let actionID: String
    public let title: String
    public let iconSystemName: String?
    
    public init(actionID: String, title: String, iconSystemName: String? = nil) {
        self.actionID = actionID
        self.title = title
        self.iconSystemName = iconSystemName
    }
}

/// 声明式内容树：数据的树，非视图本体
public indirect enum PluginContent: Codable, Sendable, Equatable {
    case stack([PluginContent], spacing: PluginSpacing)
    case text(String, style: PluginTextStyle)
    case badge(PluginBadge)
    case divider
    case spacer(size: PluginRelativeSize)
    case grid([[PluginContent]])
    case form(PluginForm)
    case list(PluginList)
    case action(PluginActionButton)
    case wave(PluginWave)
}
