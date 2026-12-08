import CoreGraphics

/// 紧凑刘海把提示收成右耳翼一行。岛展开或命令面板开着时不撑胶囊。
@MainActor
enum MessageSneak {
    struct Input {
        var shows: Bool
        var showsOnWing: Bool
        var trailingSpan: CGFloat
        var extraHeight: CGFloat
        var message: ShellMessage?
    }

    static func input(
        isExpanded: Bool,
        isAwakened: Bool,
        geometry: NotchGeometry,
        showsLeadingWingContent: Bool,
        showsTrailingWingContent: Bool
    ) -> Input {
        guard isAwakened, !isExpanded, !MessageCenter.shared.hidesLoosePrompts,
              let message = MessageCenter.shared.prompts.first else {
            return Input(shows: false, showsOnWing: false, trailingSpan: 0, extraHeight: 0, message: nil)
        }
        var line = message
        line.body = message.body.replacingOccurrences(of: "\n", with: " ")
        let span = IslandLayoutEngine.promptTrailingSpan(
            geometry: geometry,
            showsLeadingWingContent: showsLeadingWingContent,
            showsTrailingWingContent: showsTrailingWingContent,
            contentWidth: MessageMeasure.inlineWidth(line),
            fillsCapsule: false
        )
        return Input(shows: true, showsOnWing: true, trailingSpan: span, extraHeight: 0, message: message)
    }
}
