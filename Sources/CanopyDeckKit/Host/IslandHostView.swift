import SwiftUI
import AppKit

/// CanopyDeck 灵动岛核心宿主渲染容器
/// 耳翼插槽通用容器：统一管理几何定位、不透明度与流体唤醒缩放，杜绝重复布局代码
private struct WingSlotContainer<Content: View>: View {
    let bounds: CGRect
    let isVisible: Bool
    let content: Content
    
    init(bounds: CGRect, isVisible: Bool, @ViewBuilder content: () -> Content) {
        self.bounds = bounds
        self.isVisible = isVisible
        self.content = content()
    }
    
    var body: some View {
        content
            .frame(width: bounds.width, height: bounds.height)
            .position(x: bounds.midX, y: bounds.midY)
            .opacity(isVisible ? 1.0 : 0.0)
            .scaleEffect(isVisible ? 1.0 : FluidTheme.Scale.UNCONCEALED_WING)
    }
}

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
            expandedSize: targetExpandedSize,
            isAwakened: stateMachine.isAwakened
        )
        let spatial = layout.spatial
        let wingVisible = stateMachine.isAwakened || isExpanded
        
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // 1. 硬件纯黑吸光底座 (流体弹簧平滑形变)
                IslandBaseShape(
                    cornerRadius: layout.bottomCornerRadius,
                    hasPhysicalNotch: geometry.hasPhysicalNotch
                )
                .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
                
                // 2. 左耳翼插槽 (Leading Slot)：精准布局于硬件刘海左侧安全区
                if spatial.leadingWingBounds.width > 0 {
                    WingSlotContainer(bounds: spatial.leadingWingBounds, isVisible: wingVisible) {
                        leadingWingContent(plugin: plugin)
                    }
                }
                
                // 3. 右耳翼插槽 (Trailing Slot)：精准布局于硬件刘海右侧安全区
                if spatial.trailingWingBounds.width > 0 {
                    WingSlotContainer(bounds: spatial.trailingWingBounds, isVisible: wingVisible) {
                        trailingWingContent(plugin: plugin)
                    }
                }
                
                // 4. 刘海下方全宽安全内容插槽 (Sub-Notch Content Slot)
                if isExpanded && spatial.subNotchContentBounds.height > 0 {
                    subNotchContent(plugin: plugin, isSettingsMode: isSettingsMode)
                        .frame(width: spatial.subNotchContentBounds.width, height: spatial.subNotchContentBounds.height)
                        .position(
                            x: spatial.subNotchContentBounds.midX,
                            y: spatial.subNotchContentBounds.midY
                        )
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: FluidTheme.Scale.EXPANDED_CONTENT_ENTRY, anchor: .top)),
                            removal: .opacity
                        ))
                }
            }
            .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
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
        .onAppear {
            if !stateMachine.isAwakened {
                DispatchQueue.main.asyncAfter(deadline: .now() + FluidTheme.Timing.WAKEUP_ANIMATION_DELAY) {
                    withAnimation(FluidTheme.Animation.FLUID_SPRING) {
                        stateMachine.markAwakened()
                    }
                }
            }
        }
        .onChange(of: stateMachine.currentState) { _, newState in
            // 展开态变化上报注册表：引用计数驱动激活插件的 onExpand/onCollapse 能耗闭环
            pluginRegistry.noteIslandExpansionDidChange(isExpanded: newState.isExpanded)
        }
    }
    
    // MARK: - 耳翼与主内容组件构建
    
    @ViewBuilder
    private func leadingWingContent(plugin: any CanopyPlugin) -> some View {
        let isExpanded = stateMachine.currentState.isExpanded
        let isSettingsMode = stateMachine.presentationMode == .settings
        
        if isExpanded {
            if isSettingsMode {
                // 展开设置态：返回按钮置于左耳翼
                Button(action: {
                    stateMachine.showPlugin()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 11, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.9))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let customLeading = plugin.expandedLeadingView() {
                customLeading
            } else {
                // 默认展开左耳翼：显示插件图标与名称
                HStack(spacing: 6) {
                    Image(systemName: plugin.manifest.iconSystemName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                    Text(plugin.manifest.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            // 紧凑态左耳翼
            if let compactLeading = plugin.compactLeadingView() {
                compactLeading
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }
    
    @ViewBuilder
    private func trailingWingContent(plugin: any CanopyPlugin) -> some View {
        let isExpanded = stateMachine.currentState.isExpanded
        let isSettingsMode = stateMachine.presentationMode == .settings
        
        if isExpanded {
            if isSettingsMode {
                // 展开设置态：指示标签置于右耳翼
                Text("偏好设置")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                // 展开实况态：插件自定义右耳翼视图 + 设置按钮快捷入口
                HStack(spacing: 8) {
                    if let customTrailing = plugin.expandedTrailingView() {
                        customTrailing
                    }
                    
                    Button(action: {
                        stateMachine.openSettings()
                    }) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.7))
                            .padding(5)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            // 紧凑态右耳翼
            if let compactTrailing = plugin.compactTrailingView() {
                compactTrailing
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }
    
    @ViewBuilder
    private func subNotchContent(plugin: any CanopyPlugin, isSettingsMode: Bool) -> some View {
        if isSettingsMode {
            if let provider = IslandWindowCoordinator.shared.settingsViewProvider {
                provider()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            plugin.expandedView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
