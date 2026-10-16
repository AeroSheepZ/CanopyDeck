import Foundation

/// 登记表上的状态级别。帧里的同名类型只在工具进程里编码，由工具插件译到这里。
public enum StatusLevel: Sendable, Equatable {
    /// 只是读数。可以钉在常驻短指标上，不单独提醒。
    case quiet
    /// 值得看一眼，不是坏事。
    case notice
    /// 偏离了。
    case warning
    /// 要马上看。
    case critical

    /// 提醒排序。数值小的排前面。
    public var alertRank: Int {
        switch self {
        case .critical: return 0
        case .warning: return 1
        case .notice: return 2
        case .quiet: return 3
        }
    }

    /// 静默不进提醒位。
    public var raisesAlert: Bool { self != .quiet }

    /// 告警和严重用强调色。提示保持普通前景。
    public var usesAccent: Bool {
        self == .warning || self == .critical
    }
}

/// 一条横条或叠条里的一段。`fraction` 是这一段占整条的比例。
public struct StatusMeter: Sendable, Equatable {
    public var label: String
    public var fraction: Double

    public init(label: String, fraction: Double) {
        self.label = label
        self.fraction = fraction
    }
}

/// 排行里的一行。`fraction` 以满宽为百分之百，不跟同组里的最大值比。
public struct StatusRank: Sendable, Equatable {
    public var name: String
    public var fraction: Double
    public var value: String

    public init(name: String, fraction: Double, value: String) {
        self.name = name
        self.fraction = fraction
        self.value = value
    }
}

/// 视窗能画的一块图。工具只给数，不指定窗口。
public enum StatusFigure: Sendable, Equatable {
    /// 一排细条，加上行尾说明和一条已归一化的矮曲线。
    case cores(label: String, fractions: [Double], detail: String, history: [Double], accent: Bool)
    /// 多段叠成一条。
    case stacked(label: String, segments: [StatusMeter], detail: String, accent: Bool)
    /// 一条表示满了多少。
    case meter(label: String, fraction: Double, detail: String, accent: Bool)
    /// 没有天然上限的速度，直接写字，曲线按窗口内最大值归一化。
    case rates(label: String, detail: String, history: [Double])
    /// 每行一条，满宽是百分之百。
    case ranks(label: String, rows: [StatusRank])
}

/// 一条命令怎样使用访达路径。缺省表示这条命令不靠路径预览。
public enum FinderPathUse: Sendable, Equatable {
    /// 恰好一项，打开这一项本身。
    case item
    /// 恰好一项。文件打开所在目录，目录打开自身。
    case parent
    /// 一项或多项都使用。
    case all
}
