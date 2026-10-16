import Foundation

/// 一条状态在视觉目录里的归类。视窗只拿结果去摆。
public enum StatusRole {
    /// 可作常驻短指标，也可画成页面里的状态卡。
    public static func isIndicator(_ status: StatusContribution) -> Bool {
        !status.alertOnly
    }

    /// 提醒位。只提醒的内容不进这里。
    public static func isAlert(_ status: StatusContribution) -> Bool {
        status.level.raisesAlert && isIndicator(status)
    }

    /// 只走提示，不进短指标和状态卡。
    public static func isPrompt(_ status: StatusContribution) -> Bool {
        status.alertOnly
    }
}
