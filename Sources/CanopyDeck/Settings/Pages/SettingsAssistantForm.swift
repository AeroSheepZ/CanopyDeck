import AppKit
import CanopyDeckKit
import SwiftUI

/// 助手页容器：顶部采用项目统一胶囊标签切换「集成」与「权限」。
@MainActor
struct SettingsAssistantForm: View {
    private enum Section: String, CaseIterable, Identifiable {
        case integration
        case permissions

        var id: String { rawValue }

        var title: String {
            switch self {
            case .integration:
                return String(localized: "集成", bundle: .module)
            case .permissions:
                return String(localized: "权限", bundle: .module)
            }
        }

        var systemImage: String {
            switch self {
            case .integration:
                return "link"
            case .permissions:
                return "lock.shield"
            }
        }
    }

    @State private var model = AssistantSettingsModel()
    @State private var section: Section = .integration

    var body: some View {
        SettingsPage(title: String(localized: "助手", bundle: .module)) {
            SettingsCapsuleTabs(
                options: Section.allCases,
                selection: $section,
                title: { $0.title },
                systemImage: { $0.systemImage }
            )

            switch section {
            case .integration:
                AssistantIntegrationSection(model: model)
            case .permissions:
                AssistantPermissionsSection(model: model)
            }
        }
        .onAppear {
            model.refreshState(probeShell: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshState(probeShell: true)
        }
    }
}
