import SwiftUI
import CanopyDeckKit

/// CanopyDeck 灵动岛内嵌设置面板（单一视口闭环：导航分组 + 滚动内容区）
@MainActor
struct SettingsPanelView: View {
    var permissionManager = PermissionManager.shared
    
    @State private var selectedTab: SettingsTab = .preferences
    
    var body: some View {
        VStack(spacing: FluidTheme.Panel.NAVIGATION_SPACING) {
            Picker("", selection: $selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
                    switch selectedTab {
                    case .preferences:
                        PreferencesSettingsPage()
                    case .plugins:
                        PluginSettingsPage()
                    case .system:
                        PermissionSettingsPage()
                    }
                }
                .padding(.vertical, FluidTheme.Panel.PANEL_TOP_PADDING)
            }
        }
        .onAppear {
            permissionManager.refreshStatus()
        }
    }
}
