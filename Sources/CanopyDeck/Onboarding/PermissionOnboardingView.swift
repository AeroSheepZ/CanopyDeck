import SwiftUI
import CanopyDeckKit

/// 引导还在显示时的复查间隔。
private enum PermissionOnboardingTiming {
    static let GRANT_POLL_INTERVAL: TimeInterval = 0.5
}

/// 引导占满设置窗口。字号和按钮按这扇窗来，不借用设置行里的小按钮。
private enum PermissionOnboardingMetrics {
    static let STEP_COUNT = 3
    /// 默认窗宽下左右仍留得住黑边。再窄，说明在最小窗宽里会贴边。
    static let COLUMN_MAX_WIDTH: CGFloat = 560
    static let BLOCK_GAP: CGFloat = 28
    static let TITLE_BODY_GAP: CGFloat = 12
    static let BUTTON_GAP: CGFloat = 16
    static let ROW_GAP: CGFloat = 8
    static let TITLE_FONT_SIZE: CGFloat = 28
    static let BODY_FONT_SIZE: CGFloat = 17
    static let RAIL_FONT_SIZE: CGFloat = 13
    static let ROW_HINT_FONT_SIZE: CGFloat = 14
    static let BUTTON_FONT_SIZE: CGFloat = 16
    static let BUTTON_HORIZONTAL_PADDING: CGFloat = 22
    /// 加上字高后，按钮高度够得着指针，不再是设置行里的小胶囊。
    static let BUTTON_VERTICAL_PADDING: CGFloat = 12
    static let RAIL_MARK_HEIGHT: CGFloat = 2
    static let SWITCH_WIDTH: CGFloat = 52
    static let SWITCH_HEIGHT: CGFloat = 32
    /// 示意图旋钮离槽边的空隙。再小会贴边，再大槽就不成胶囊。
    static let SWITCH_KNOB_INSET: CGFloat = 3
}

/// 首次打开和系统页「重新查看」共用这一份。走完或跳过之后不再自动出现。
@MainActor
@Observable
final class PermissionOnboardingSession {
    static let shared = PermissionOnboardingSession()
    var replaying = false

    var shows: Bool {
        replaying || !SettingsStore.shared.settings.hasFinishedPermissionOnboarding
    }
}

/// 辅助功能和访达自动化的引导。屏幕录制不在这里。
@MainActor
struct PermissionOnboardingView: View {
    var permissionManager = PermissionManager.shared
    @State private var step: Step = .accessibility
    /// 访达是否已经拒绝。只在轮询里更新，按钮标题不再每次刷新都去问系统。
    @State private var finderDenied = false

    var body: some View {
        VStack(alignment: .leading, spacing: PermissionOnboardingMetrics.BLOCK_GAP) {
            stepRail
            VStack(alignment: .leading, spacing: PermissionOnboardingMetrics.TITLE_BODY_GAP) {
                Text(step.title)
                    .font(FluidTheme.Typography.heading(size: PermissionOnboardingMetrics.TITLE_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                Text(step.explanation)
                    .font(.system(size: PermissionOnboardingMetrics.BODY_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if step == .accessibility {
                accessibilityRow
            }
            if step == .finder {
                finderRow
            }
            HStack(spacing: PermissionOnboardingMetrics.BUTTON_GAP) {
                Spacer(minLength: 0)
                if step != .done {
                    OnboardingActionButton(String(localized: "稍后", bundle: .module)) {
                        advance()
                    }
                }
                if let action = step.primaryTitle(finderDenied: finderDenied) {
                    OnboardingActionButton(action, isProminent: true) {
                        performPrimary()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxWidth: PermissionOnboardingMetrics.COLUMN_MAX_WIDTH)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(Color.clear)
        .task(id: step) {
            while !Task.isCancelled {
                permissionManager.refreshStatus()
                if step == .finder {
                    finderDenied = PermissionManager.probeFinderAutomation() == .denied
                }
                considerAdvance()
                try? await Task.sleep(nanoseconds: UInt64(PermissionOnboardingTiming.GRANT_POLL_INTERVAL * 1_000_000_000))
            }
        }
    }

    private var stepRail: some View {
        HStack(alignment: .top, spacing: PermissionOnboardingMetrics.BUTTON_GAP) {
            ForEach(Step.allCases, id: \.self) { item in
                VStack(alignment: .leading, spacing: PermissionOnboardingMetrics.ROW_GAP) {
                    Text(item.railTitle)
                        .font(.system(size: PermissionOnboardingMetrics.RAIL_FONT_SIZE, weight: item == step ? .semibold : .medium))
                        .foregroundStyle(item.railInk(current: step))
                        .lineLimit(1)
                    Rectangle()
                        .fill(item.railMark(current: step))
                        .frame(height: PermissionOnboardingMetrics.RAIL_MARK_HEIGHT)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var accessibilityRow: some View {
        OnboardingExampleRow(hint: String(localized: "在系统设置的列表里打开这一项。", bundle: .module)) {
            Capsule()
                .fill(FluidTheme.Surface.selected)
                .frame(
                    width: PermissionOnboardingMetrics.SWITCH_WIDTH,
                    height: PermissionOnboardingMetrics.SWITCH_HEIGHT
                )
                .overlay(alignment: .trailing) {
                    Circle()
                        .fill(FluidTheme.Ink.primary)
                        .padding(PermissionOnboardingMetrics.SWITCH_KNOB_INSET)
                        .frame(
                            width: PermissionOnboardingMetrics.SWITCH_HEIGHT,
                            height: PermissionOnboardingMetrics.SWITCH_HEIGHT
                        )
                }
                .accessibilityHidden(true)
        }
    }

    private var finderRow: some View {
        OnboardingExampleRow(hint: finderDenied ? String(localized: "已经拒绝过，系统不会再问第二次。", bundle: .module) : String(localized: "点下面的按钮，系统会询问是否允许控制访达。", bundle: .module)) {
            Text(finderDenied ? String(localized: "已拒绝", bundle: .module) : String(localized: "未允许", bundle: .module))
                .font(.system(size: PermissionOnboardingMetrics.BODY_FONT_SIZE, weight: .medium))
                .foregroundStyle(finderDenied ? FluidTheme.Ink.error : FluidTheme.Ink.caption)
        }
    }

    private func performPrimary() {
        switch step {
        case .accessibility:
            permissionManager.requestAccessibility()
            PermissionManager.openSystemSettings(for: .accessibility)
        case .finder:
            if permissionManager.isFinderAutomationGranted {
                advance()
            } else {
                let denied = PermissionManager.probeFinderAutomation() == .denied
                finderDenied = denied
                if denied {
                    PermissionManager.openSystemSettings(for: .finderAutomation)
                } else {
                    _ = permissionManager.requestFinderAutomation()
                }
            }
        case .done:
            SettingsStore.shared.update { $0.hasFinishedPermissionOnboarding = true }
            PermissionOnboardingSession.shared.replaying = false
        }
        permissionManager.refreshStatus()
        considerAdvance()
    }

    private func considerAdvance() {
        switch step {
        case .accessibility:
            if permissionManager.isAccessibilityGranted { step = .finder }
        case .finder:
            if permissionManager.isFinderAutomationGranted { step = .done }
        case .done:
            break
        }
    }

    private func advance() {
        switch step {
        case .accessibility:
            step = .finder
        case .finder:
            step = .done
        case .done:
            break
        }
    }

    private enum Step: Equatable, CaseIterable {
        case accessibility
        case finder
        case done

        var index: Int {
            switch self {
            case .accessibility:
                return 1
            case .finder:
                return 2
            case .done:
                return PermissionOnboardingMetrics.STEP_COUNT
            }
        }

        var railTitle: String {
            switch self {
            case .accessibility:
                return String(localized: "辅助功能", bundle: .module)
            case .finder:
                return String(localized: "访达", bundle: .module)
            case .done:
                return String(localized: "完成", bundle: .module)
            }
        }

        var title: String {
            switch self {
            case .accessibility:
                return PermissionType.accessibility.displayName
            case .finder:
                return PermissionType.finderAutomation.displayName
            case .done:
                return String(localized: "可以开始使用", bundle: .module)
            }
        }

        var explanation: String {
            switch self {
            case .accessibility:
                return PermissionType.accessibility.explanation
            case .finder:
                return PermissionType.finderAutomation.explanation
            case .done:
                return String(localized: "未授权的项目可以稍后在系统页打开。", bundle: .module)
            }
        }

        func railInk(current: Step) -> Color {
            if self == current {
                return FluidTheme.Ink.primary
            }
            if index < current.index {
                return FluidTheme.Ink.secondary
            }
            return FluidTheme.Ink.caption
        }

        func railMark(current: Step) -> Color {
            if self == current {
                return FluidTheme.ColorPalette.RUNNING_STRONG
            }
            if index < current.index {
                return FluidTheme.Ink.secondary
            }
            return FluidTheme.Surface.hairline
        }

        func primaryTitle(finderDenied: Bool) -> String? {
            switch self {
            case .accessibility:
                return String(localized: "打开辅助功能", bundle: .module)
            case .finder:
                return finderDenied ? String(localized: "打开自动化设置", bundle: .module) : String(localized: "允许控制访达", bundle: .module)
            case .done:
                return String(localized: "进入设置", bundle: .module)
            }
        }
    }
}

/// 引导页的 Handmade 胶囊按钮。
private struct OnboardingActionButton: View {
    let title: String
    let isProminent: Bool
    let action: () -> Void
    @State private var isHovering = false

    init(_ title: String, isProminent: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isProminent = isProminent
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: PermissionOnboardingMetrics.BUTTON_FONT_SIZE, weight: .medium))
                .foregroundStyle(isProminent ? FluidTheme.ColorPalette.ON_BARK : FluidTheme.Ink.primary)
                .padding(.horizontal, PermissionOnboardingMetrics.BUTTON_HORIZONTAL_PADDING)
                .padding(.vertical, PermissionOnboardingMetrics.BUTTON_VERTICAL_PADDING)
                .background(
                    Capsule().fill(
                        isProminent
                            ? (isHovering ? FluidTheme.ColorPalette.BARK.opacity(0.90) : FluidTheme.ColorPalette.BARK)
                            : (isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action)
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
    }
}

/// 引导页里的示例行。字号跟这一页的正文走，不跟设置行走。
private struct OnboardingExampleRow<Control: View>: View {
    let hint: String
    let control: Control

    init(hint: String, @ViewBuilder control: () -> Control) {
        self.hint = hint
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PermissionOnboardingMetrics.ROW_GAP) {
            HStack(alignment: .center, spacing: PermissionOnboardingMetrics.BUTTON_GAP) {
                VStack(alignment: .leading, spacing: PermissionOnboardingMetrics.ROW_GAP) {
                    Text("CanopyDeck")
                        .font(.system(size: PermissionOnboardingMetrics.BODY_FONT_SIZE, weight: .medium))
                        .foregroundStyle(FluidTheme.Ink.primary)
                    Text(hint)
                        .font(.system(size: PermissionOnboardingMetrics.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(FluidTheme.Ink.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: PermissionOnboardingMetrics.BUTTON_GAP)
                control
            }
            Rectangle()
                .fill(FluidTheme.Surface.hairline)
                .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
        }
    }
}
