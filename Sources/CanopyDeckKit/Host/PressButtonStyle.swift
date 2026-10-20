import SwiftUI

/// 按下缩一下。键盘触发的状态不走这里。减弱动态效果时不缩放，点击仍然成立。
public struct PressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? FluidTheme.Scale.PRESS_ACK : 1)
            .animation(
                reduceMotion ? nil : .easeOut(duration: FluidTheme.Timing.PRESS_ACK_DURATION),
                value: configuration.isPressed
            )
    }
}
