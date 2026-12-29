import SwiftUI

/// 进行中的符号。macOS 15 起转动，更早的系统用脉冲。减弱动态效果时系统自己停掉。
public struct ActiveSymbol: View {
    var systemName: String
    var active: Bool

    public init(systemName: String, active: Bool) {
        self.systemName = systemName
        self.active = active
    }

    public var body: some View {
        if #available(macOS 15.0, *) {
            Image(systemName: systemName)
                .symbolEffect(.rotate, isActive: active)
        } else {
            Image(systemName: systemName)
                .symbolEffect(.pulse, isActive: active)
        }
    }
}

/// 按下反馈：对齐自然有机风，只做温和不透明度确认，不做位移或弹跳缩放。
public struct PressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.80 : 1.0)
            .animation(
                reduceMotion ? nil : .easeOut(duration: FluidTheme.Timing.PRESS_ACK_DURATION),
                value: configuration.isPressed
            )
    }
}

/// 把这一次命令返回的句子留在控件上，到 `FluidTheme.Timing.TOAST_DISPLAY_DURATION` 后收起。
@MainActor
enum CommandNoteHold {
    static func show(
        _ result: CommandRunResult,
        note: Binding<String?>,
        isFailure: Binding<Bool>,
        token: Binding<Int>
    ) {
        guard !result.message.isEmpty else { return }
        note.wrappedValue = result.message
        isFailure.wrappedValue = result.isFailure
        token.wrappedValue += 1
        let current = token.wrappedValue
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(FluidTheme.Timing.TOAST_DISPLAY_DURATION))
            guard token.wrappedValue == current else { return }
            note.wrappedValue = nil
        }
    }
}
