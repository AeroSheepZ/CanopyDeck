import SwiftUI
import CanopyDeckKit

/// 引导还在显示时的复查间隔。
private enum PermissionOnboardingTiming {
    static let GRANT_POLL_INTERVAL: TimeInterval = 0.5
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
        SettingsPage {
            SettingsCard(step.title) {
                Text(step.explanation)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                if step == .accessibility {
                    permissionMock
                }
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    if let action = step.primaryTitle(finderDenied: finderDenied) {
                        SettingsActionButton(action, isProminent: true) {
                            performPrimary()
                        }
                    }
                    if step != .done {
                        SettingsActionButton("稍后") {
                            advance()
                        }
                    }
                }
            }
        }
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

    private var permissionMock: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Text("CanopyDeck")
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
            Spacer(minLength: 0)
            Capsule()
                .fill(Color.white.opacity(FluidTheme.Panel.ACTION_PROMINENT_BACKGROUND_OPACITY))
                .frame(width: 36, height: 20)
                .overlay(alignment: .trailing) {
                    Circle()
                        .fill(Color.white)
                        .padding(2)
                        .frame(width: 20, height: 20)
                }
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .background(Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY))
        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CARD_CORNER_RADIUS, style: .continuous))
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

    private enum Step: Equatable {
        case accessibility
        case finder
        case done

        var title: String {
            switch self {
            case .accessibility:
                return "辅助功能"
            case .finder:
                return "访达自动化"
            case .done:
                return "可以开始使用"
            }
        }

        var explanation: String {
            switch self {
            case .accessibility:
                return "碰顶展开需要辅助功能。打开系统设置后，在列表里打开 CanopyDeck。"
            case .finder:
                return "在终端打开当前访达目标需要允许控制访达。已经拒绝过的话，系统不会再问第二次。"
            case .done:
                return "未授权的项目可以稍后在系统页打开。"
            }
        }

        func primaryTitle(finderDenied: Bool) -> String? {
            switch self {
            case .accessibility:
                return "打开辅助功能"
            case .finder:
                return finderDenied ? "打开自动化设置" : "允许控制访达"
            case .done:
                return "进入设置"
            }
        }
    }
}
