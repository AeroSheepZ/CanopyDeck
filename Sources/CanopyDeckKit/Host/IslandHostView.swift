import SwiftUI
import AppKit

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
            .clipped()
            .position(x: bounds.midX, y: bounds.midY)
            .opacity(isVisible ? 1.0 : 0.0)
            .scaleEffect(isVisible ? 1.0 : FluidTheme.Scale.UNCONCEALED_WING)
    }
}

/// CanopyDeck 灵动岛核心宿主渲染容器
///
/// 只做三件事：解析空间拓扑、把三个槽位交给当前插槽填充者、驱动胶囊形变。
/// **不认识任何具体面板身份**——面板一律经 `IslandSurface` 契约接入，新增面板无需改动本文件。
struct IslandHostView: View {
    let displayID: CGDirectDisplayID
    var stateMachine: IslandStateMachine
    var screenManager = ScreenManager.shared
    var surfaceResolver = IslandSurfaceResolver.shared
    var settingsStore = SettingsStore.shared
    /// 最近一次点击展开的时刻。同一次点击里不得接着收起。
    @State private var lastTapExpandUptime: TimeInterval = 0
    
    init(displayID: CGDirectDisplayID, stateMachine: IslandStateMachine) {
        self.displayID = displayID
        self.stateMachine = stateMachine
    }
    
    var body: some View {
        if let geometry = screenManager.geometry(for: displayID),
           let surface = surfaceResolver.surface(for: stateMachine.activeSurfaceID) {
            contentView(for: geometry, surface: surface)
        }
    }
    
    /// 胶囊形变过渡曲线（流体弹簧，唯一出处为 FluidTheme.Animation）
    private var shapeAnimation: SwiftUI.Animation? {
        FluidTheme.Animation.FLUID_SPRING
    }
    
    /// 岛体透明度动画（按展开/收起方向区分，时序常量见 FluidTheme.Timing）
    ///
    /// 透明度若沿用带回弹的形状弹簧会过冲；更关键的是收起侧——弹簧曲线 1 → 0 会在前段
    /// 指数式快速塌陷，抢在形状弹簧收缩（0.32s）之前把岛体「整块抹透明」，收缩过程被完全掩盖，
    /// 观感退化为「直接整个消失」。故展开侧平滑淡入，收起侧先保持不透明让弹簧收缩主导视觉、
    /// 延迟一段再淡出，并与收缩大体同步收尾，呈现真正的「弹簧收缩淡出消失」。
    private func opacityAnimation(isExpanded: Bool) -> SwiftUI.Animation {
        if isExpanded {
            return .easeOut(duration: FluidTheme.Timing.EXPAND_FADE_DURATION)
        } else {
            return .easeOut(duration: FluidTheme.Timing.COLLAPSE_FADE_DURATION)
                .delay(FluidTheme.Timing.COLLAPSE_FADE_DELAY)
        }
    }
    
    /// 主槽位内容入场曲线：与形变同源并带次序延迟，确保岛体轮廓先行长出（详见 FluidTheme.Animation）
    private var contentRevealAnimation: SwiftUI.Animation? {
        FluidTheme.Animation.EXPANDED_CONTENT_REVEAL
    }
    
    /// 构建插槽填充上下文：面板借此导航与自我描述，全程无需认识任何其他面板的身份
    private func makeContext() -> IslandSurfaceContext {
        let machine = stateMachine
        return IslandSurfaceContext(
            displayID: displayID,
            showSurface: { id in machine.showSurface(id) },
            switchableSurfaces: surfaceResolver.switchableSurfaces(excluding: machine.activeSurfaceID)
        )
    }
    
    @ViewBuilder
    private func contentView(for geometry: NotchGeometry, surface: any IslandSurface) -> some View {
        let isExpanded = stateMachine.currentState.isExpanded
        let context = makeContext()
        
        // 布局唯一事实源：渲染与 Hit-Test 由同一引擎驱动，杜绝双份算法漂移。
        // 每侧展示判定收敛于 `compactWingVisibility(settings:)` 单一出处（总开关 && 子开关 && 有内容）。
        let wingVisibility = surface.compactWingVisibility(settings: settingsStore.settings)
        let sneak = MessageSneak.input(
            isExpanded: isExpanded,
            isAwakened: stateMachine.isAwakened,
            geometry: geometry,
            showsLeadingWingContent: wingVisibility.leading,
            showsTrailingWingContent: wingVisibility.trailing
        )
        let layout = IslandLayoutEngine.layout(
            geometry: geometry,
            state: stateMachine.currentState,
            expandedSize: surface.preferredExpandedSize,
            isAwakened: stateMachine.isAwakened,
            showsLeadingWingContent: wingVisibility.leading,
            showsTrailingWingContent: wingVisibility.trailing,
            showsPrompt: sneak.shows,
            promptTrailingSpan: sneak.trailingSpan,
            promptExtraHeight: sneak.extraHeight
        )
        let spatial = layout.spatial
        let wingVisible = stateMachine.isAwakened || isExpanded
        let switchers = isExpanded ? context.switchableSurfaces : []
        let voidStops = FluidTheme.ColorPalette.capsuleVoidBandStops(
            hardwareNotchMinX: spatial.hardwareNotchBounds.minX,
            hardwareNotchWidth: spatial.hardwareNotchBounds.width,
            capsuleWidth: layout.capsuleWidth
        )
        
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    // 1. 底座：收拢隐匿纯黑；紧凑伸出用水平黑带渐变；展开主槽实心，顶带同高渐变（不贯穿主槽）
                    IslandBaseShape(
                        cornerRadius: layout.bottomCornerRadius,
                        hasPhysicalNotch: geometry.hasPhysicalNotch,
                        matchesHardwareDeadZone: !isExpanded
                            && spatial.leadingWingBounds.width == 0
                            && spatial.trailingWingBounds.width == 0,
                        isExpanded: isExpanded,
                        voidLeadingStop: voidStops.leading,
                        voidTrailingStop: voidStops.trailing,
                        hardwareNotchBounds: spatial.hardwareNotchBounds
                    )
                    .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
                    .animation(shapeAnimation, value: layout.capsuleWidth)
                    .animation(shapeAnimation, value: layout.capsuleHeight)
                    .animation(shapeAnimation, value: layout.bottomCornerRadius)
                    
                    // 2. 三个插槽的内容层：整体按胶囊轮廓裁剪
                    //
                    // 主槽位内容按终态几何静态布局，其可见性完全交由随形变生长的轮廓决定。
                    // 缺少此裁剪时，内容会直接绘制到尚未长出的胶囊之外，造成「内容先于岛体出现」。
                    // 仅裁剪内容层而不裁剪底座：底座描边居中压在轮廓上，一并裁剪会把外半线宽削掉。
                    ZStack(alignment: .top) {
                        // 2a. 左耳翼插槽 (Leading Slot)：精准布局于硬件刘海左侧安全区
                        if spatial.leadingWingBounds.width > 0 {
                            WingSlotContainer(bounds: spatial.leadingWingBounds, isVisible: wingVisible) {
                                leadingWingContent(
                                    surface: surface,
                                    context: context,
                                    isExpanded: isExpanded
                                )
                            }
                        }
                        
                        // 2b. 右耳翼插槽 (Trailing Slot)：精准布局于硬件刘海右侧安全区
                        if spatial.trailingWingBounds.width > 0 {
                            WingSlotContainer(bounds: spatial.trailingWingBounds, isVisible: wingVisible) {
                                trailingWingContent(
                                    surface: surface,
                                    context: context,
                                    isExpanded: isExpanded,
                                    switchers: switchers,
                                    prompt: sneak.showsOnWing ? sneak.message : nil
                                )
                            }
                        }
                        
                        // 2c. 刘海下方全宽安全内容插槽 (Sub-Notch Content Slot)
                        if spatial.subNotchContentBounds.height > 0 {
                            if isExpanded {
                                surface.expandedMainView(context: context)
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
                    }
                    .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
                    .clipShape(NotchShape(
                        cornerRadius: layout.bottomCornerRadius,
                        hasPhysicalNotch: geometry.hasPhysicalNotch
                    ))
                    .animation(shapeAnimation, value: layout.capsuleWidth)
                    .animation(shapeAnimation, value: layout.capsuleHeight)
                    .animation(shapeAnimation, value: layout.bottomCornerRadius)
                    .animation(contentRevealAnimation, value: isExpanded)
                }
                .frame(width: layout.capsuleWidth, height: layout.capsuleHeight)
                // 透明度按展开/收起方向驱动（见 opacityAnimation）：外接平直屏的可见性完全由 opacity 承载
                //（紧凑态 0 / 展开态 1），收起侧延迟淡出让弹簧收缩过程清晰可见，而非整块瞬没。
                // 内建屏 opacity 恒为 1，值不变故不受任何影响。
                .opacity(layout.opacity)
                .animation(opacityAnimation(isExpanded: isExpanded), value: layout.opacity)
                .contentShape(Rectangle())
                // 点击是与悬停对称的完整通路（AGENTS.md 3.2 I2）：紧凑态点击=立即展开，展开态点击岛体=
                // 显式收起（面板内控件自身的点击先于本手势被其消费，故只有空白区会走到这里）。
                // 点击**不设驻留**、**不干预悬停定时器**——两个判定源互相撤销对方的未决定时器是 3.2 明文禁止的坑。
                .onTapGesture {
                    let now = ProcessInfo.processInfo.systemUptime
                    if isExpanded {
                        guard now - lastTapExpandUptime >= FluidTheme.Timing.CLICK_TOGGLE_COALESCE else { return }
                        stateMachine.collapseExplicitly()
                    } else {
                        lastTapExpandUptime = now
                        stateMachine.expandByTap()
                    }
                }
            }
            .offset(x: layout.capsuleOriginX, y: 0)
            .animation(shapeAnimation, value: layout.capsuleOriginX)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            if !stateMachine.isAwakened {
                DispatchQueue.main.asyncAfter(deadline: .now() + FluidTheme.Timing.WAKEUP_ANIMATION_DELAY) {
                    withAnimation(shapeAnimation) {
                        stateMachine.markAwakened()
                    }
                }
            }
        }
        .onChange(of: stateMachine.currentState) { _, newState in
            if !newState.isExpanded {
                _ = stateMachine.consumeExplicitCollapse()
                IslandWindowCoordinator.shared.resignKeyboard(on: displayID)
            }
        }
    }
    
    // MARK: - 耳翼槽渲染（紧凑 / 展开由灵动岛自身交互态决定，与面板身份无关）
    
    @ViewBuilder
    private func leadingWingContent(
        surface: any IslandSurface,
        context: IslandSurfaceContext,
        isExpanded: Bool
    ) -> some View {
        if isExpanded {
            // 面板未提供左耳翼内容时该槽保持空白，绝不伪造兜底面孔
            if let content = surface.expandedLeadingView(context: context) {
                // 槽内排布唯一由支持层施加：撑满槽位并贴住岛体可见左边缘，
                // 留白集中到靠刘海一侧，不在两侧各摊一块浪费空间。内容只提供固有尺寸。
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        } else if let content = surface.compactLeadingView() {
            // 紧凑态同理：撑满槽位并贴可见外沿（左侧即 .leading），严禁居中浪费耳翼空间
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
    
    @ViewBuilder
    private func trailingWingContent(
        surface: any IslandSurface,
        context: IslandSurfaceContext,
        isExpanded: Bool,
        switchers: [IslandSwitchDescriptor],
        prompt: ShellMessage?
    ) -> some View {
        if let prompt, !isExpanded {
            SneakPromptWing(message: prompt)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        } else if isExpanded {
            HStack(spacing: FluidTheme.Chrome.TRAILING_WING_SPACING) {
                if let content = surface.expandedTrailingView(context: context) {
                    // 只提供固有尺寸内容：贴外沿排布由组合容器统一施加（见下方 HStack frame）
                    content
                }
                
                // 宿主统一注入的面板切换 chrome：按钮集合完全由已登记的可切换面板决定
                ForEach(switchers, id: \.id) { target in
                    Button {
                        context.showSurface(target.id)
                    } label: {
                        Image(systemName: target.iconSystemName)
                            .font(.system(size: FluidTheme.Chrome.SWITCH_ICON_FONT_SIZE, weight: .semibold))
                            .foregroundStyle(FluidTheme.Ink.primary.opacity(FluidTheme.Chrome.SWITCH_ICON_OPACITY))
                            .padding(FluidTheme.Chrome.SWITCH_ICON_PADDING)
                            .background(FluidTheme.Surface.switchWell)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(target.name)
                }
            }
            // 贴外沿排布收敛到组合容器这一处：插件内容为 nil 时切换按钮组也恒贴右缘，
            // 不会因缺少吸收视图而退化为槽内居中（留白始终集中在靠刘海一侧，见 AGENTS.md 3.1）。
            // 此 frame 是展开态右耳翼「贴可见右边缘」的唯一出处，禁止在各面板内自行内联同义排布。
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        } else if let content = surface.compactTrailingView() {
            // 同展开态：撑满槽位并贴岛体可见右边缘
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }
}
