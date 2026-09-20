import SwiftUI
import AppKit

/// CanopyDeck 灵动岛核心宿主渲染容器
struct IslandHostView: View {
    let displayID: CGDirectDisplayID
    var stateMachine: IslandStateMachine
    var screenManager = ScreenManager.shared
    var pluginRegistry = PluginRegistry.shared
    
    init(displayID: CGDirectDisplayID, stateMachine: IslandStateMachine) {
        self.displayID = displayID
        self.stateMachine = stateMachine
    }
    
    var body: some View {
        if let geometry = screenManager.geometry(for: displayID),
           let plugin = pluginRegistry.activePlugin {
            contentView(for: geometry, plugin: plugin)
        }
    }
    
    @ViewBuilder
    private func contentView(for geometry: NotchGeometry, plugin: any CanopyPlugin) -> some View {
        let isExpanded = stateMachine.currentState.isExpanded
        let isSettingsMode = stateMachine.presentationMode == .settings
        
        let targetExpandedSize: CGSize = isSettingsMode
            ? CGSize(width: FluidTheme.Dimension.SETTINGS_EXPANDED_WIDTH, height: FluidTheme.Dimension.SETTINGS_EXPANDED_HEIGHT)
            : plugin.preferredExpandedSize
        
        // 布局唯一事实源：渲染与 Hit-Test 由同一引擎驱动，杜绝双份算法漂移
        let layout = IslandLayoutEngine.layout(
            geometry: geometry,
            state: stateMachine.currentState,
            expandedSize: targetExpandedSize
        )
        
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // 1. 硬件纯黑吸光底座 (流体弹簧平滑形变)
                IslandBaseShape(
                    cornerRadius: layout.bottomCornerRadius,
                    hasPhysicalNotch: geometry.hasPhysicalNotch
                )
                .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
                
                // 2. 内容层（插件实况或内嵌设置）
                ZStack(alignment: .top) {
                    if isExpanded {
                        VStack(spacing: 0) {
                            // 顶部快捷导航栏（设置态显示返回，插件态右上角显示齿轮入口）
                            HStack {
                                if isSettingsMode {
                                    Button(action: {
                                        stateMachine.showPlugin()
                                    }) {
                                        HStack(spacing: 4) {
                                            Image(systemName: "chevron.backward")
                                                .font(.system(size: 11, weight: .semibold))
                                            Text("返回")
                                                .font(.system(size: 11, weight: .medium))
                                        }
                                        .foregroundColor(.white.opacity(0.85))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.white.opacity(0.12))
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                
                                Spacer()
                                
                                if !isSettingsMode {
                                    Button(action: {
                                        stateMachine.openSettings()
                                    }) {
                                        Image(systemName: "gearshape")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.white.opacity(0.7))
                                            .padding(6)
                                            .background(Color.white.opacity(0.1))
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 6)
                            
                            // 页面主内容
                            if isSettingsMode {
                                if let provider = IslandWindowCoordinator.shared.settingsViewProvider {
                                    provider()
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .transition(.opacity)
                                }
                            } else {
                                plugin.expandedView()
                                    .transition(.asymmetric(
                                        insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top)),
                                        removal: .opacity
                                    ))
                            }
                        }
                        .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
                    } else if geometry.hasPhysicalNotch {
                        // 紧凑态耳翼（仅在物理刘海屏呈现）
                        HStack {
                            if let leading = plugin.compactLeadingView() {
                                leading
                                    .padding(.leading, 8)
                            }
                            Spacer()
                            if let trailing = plugin.compactTrailingView() {
                                trailing
                                    .padding(.trailing, 8)
                            }
                        }
                        .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
                        .transition(.opacity)
                    }
                }
                .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
            }
            .animation(FluidTheme.Animation.FLUID_SPRING, value: layout.capsuleWidth)
            .animation(FluidTheme.Animation.FLUID_SPRING, value: layout.capsuleHeight)
            .animation(FluidTheme.Animation.FLUID_SPRING, value: layout.bottomCornerRadius)
            .opacity(layout.opacity)
            .animation(FluidTheme.Animation.SMOOTH_EASE, value: isExpanded)
            .contentShape(Rectangle())
            .onHover { isHovered in
                if isHovered {
                    stateMachine.handleMouseEnter()
                } else {
                    stateMachine.handleMouseLeave()
                }
            }
            .onTapGesture {
                if !isExpanded {
                    stateMachine.toggle()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: stateMachine.currentState) { _, newState in
            // 展开态变化上报注册表：引用计数驱动激活插件的 onExpand/onCollapse 能耗闭环
            pluginRegistry.noteIslandExpansionDidChange(isExpanded: newState.isExpanded)
        }
    }
}
