import AppKit
import Foundation
import CoreGraphics
import SwiftUI
import Testing
@testable import CanopyDeckKit

@Suite("IslandLayoutEngine 布局唯一事实源测试")
struct IslandLayoutEngineTests {
    
    /// 构造刘海屏几何（物理刘海宽 160，状态栏高 32）
    private func makeNotchGeometry() -> NotchGeometry {
        let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        return NotchGeometry(
            displayID: 1,
            isBuiltIn: true,
            hasPhysicalNotch: true,
            screenFrame: screenFrame,
            visibleFrame: screenFrame,
            physicalNotchRect: CGRect(x: 0, y: 0, width: 160, height: 32),
            statusBarHeight: 32
        )
    }
    
    /// 构造平直外接屏几何（无刘海，状态栏高 24）
    private func makeFlatGeometry() -> NotchGeometry {
        let screenFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        return NotchGeometry(
            displayID: 2,
            isBuiltIn: false,
            hasPhysicalNotch: false,
            screenFrame: screenFrame,
            visibleFrame: screenFrame,
            physicalNotchRect: .zero,
            statusBarHeight: 24
        )
    }
    
    private let expandedSize = CGSize(width: 360, height: 108)
    
    @Test("刘海屏紧凑态：取紧凑宽与状态栏高，圆角为紧凑值，可见")
    func testNotchCompactLayout() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        let expectedWidth = 160 + (FluidTheme.Dimension.EAR_WING_SPAN * 2.0)
        #expect(layout.capsuleWidth == expectedWidth)
        #expect(layout.capsuleHeight == 32)
        #expect(layout.bottomCornerRadius == FluidTheme.CornerRadius.COMPACT_BOTTOM)
        #expect(layout.isVisible == true)
        #expect(layout.opacity == 1.0)
    }
    
    @Test("刘海屏冷启动隐匿态：未唤醒时紧凑宽严格等于硬件刘海宽，实现硬件死区首帧隐匿")
    func testNotchUnawakenedConcealedLayout() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            isAwakened: false,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        // 未唤醒时，胶囊宽度刚好等于物理刘海自身宽度 (160)，两翼耳带未伸展
        #expect(layout.capsuleWidth == 160)
        #expect(layout.capsuleHeight == 32)
        #expect(layout.spatial.leadingWingBounds.width == 0)
        #expect(layout.spatial.trailingWingBounds.width == 0)
    }
    
    @Test("紧凑态耳翼收拢：关闭耳翼内容后胶囊整体收拢至物理刘海宽，而非仅隐藏内容")
    func testNotchCompactWingsCollapseWhenWingContentDisabled() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: false, showsTrailingWingContent: false
        )
        // 收拢目标即物理刘海宽度 (160)，不取耳翼延伸宽，亦不受 COMPACT_MIN_WIDTH 钳制
        #expect(layout.capsuleWidth == 160)
        #expect(layout.capsuleHeight == 32)
        #expect(layout.isVisible == true)
        // 无耳翼可承载内容：两侧槽位严格归零，宿主的槽位构建条件（width > 0）随之自然为假
        #expect(layout.spatial.leadingWingBounds.width == 0)
        #expect(layout.spatial.trailingWingBounds.width == 0)
        // 硬件死区占满整个胶囊
        #expect(layout.spatial.hardwareNotchBounds == CGRect(x: 0, y: 0, width: 160, height: 32))
    }
    
    @Test("耳翼收拢与冷启动隐匿严格收敛到同一几何目标（两情形共用一条判定）")
    func testWingCollapsedWidthConvergesWithUnawakenedConcealedWidth() {
        let viewportSize = CGSize(width: 640, height: 510)
        let unawakened = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            isAwakened: false,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        let wingsRetracted = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: false, showsTrailingWingContent: false
        )
        #expect(unawakened.capsuleWidth == wingsRetracted.capsuleWidth)
        // 渲染与 Hit-Test 双消费方必须同步收敛，否则会出现「看不见的耳翼照样能唤起」
        #expect(unawakened.interactiveRect(inViewportSize: viewportSize)
                == wingsRetracted.interactiveRect(inViewportSize: viewportSize))
    }
    
    @Test("耳翼内容偏好只作用于紧凑态：展开态画幅与耳翼槽位不受影响（返回与切换入口必须始终可达）")
    func testWingContentPreferenceDoesNotAffectExpandedLayout() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .extended,
            expandedSize: expandedSize,
            showsLeadingWingContent: false, showsTrailingWingContent: false
        )
        #expect(layout.capsuleWidth == 360)
        #expect(layout.capsuleHeight == 108)
        #expect(layout.spatial.leadingWingBounds.width > 0)
        #expect(layout.spatial.trailingWingBounds.width > 0)
    }
    
    @Test("平直外接屏不受耳翼内容偏好影响：未展开常态恒为 0 宽隐退")
    func testFlatScreenUnaffectedByWingContentPreference() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeFlatGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: false, showsTrailingWingContent: false
        )
        #expect(layout.capsuleWidth == 0)
        #expect(layout.isVisible == false)
    }
    
    @Test("耳翼收拢态屏幕坐标系交互矩形：与 Hit-Test 同源，宽度收窄至物理刘海宽且吸顶居中")
    func testWingCollapsedCapsuleScreenRectIsNotchWide() {
        let geometry = makeNotchGeometry()
        let rect = IslandLayoutEngine.capsuleScreenRect(
            for: geometry,
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: false, showsTrailingWingContent: false
        )
        #expect(rect.width == geometry.physicalNotchRect.width)
        #expect(rect.height == geometry.statusBarHeight)
        #expect(rect.maxY == geometry.screenFrame.maxY)
        #expect(rect.midX == geometry.screenFrame.midX)
    }
    
    @Test("刘海屏展开态：取插件期望尺寸，圆角为展开值")
    func testNotchExpandedLayout() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .extended,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        #expect(layout.capsuleWidth == 360)
        #expect(layout.capsuleHeight == 108)
        #expect(layout.bottomCornerRadius == FluidTheme.CornerRadius.EXTENDED_BOTTOM)
        #expect(layout.isVisible == true)
    }
    
    @Test("平直屏未展开常态：严格隐藏，Hit-Test 交互区归零")
    func testFlatCompactLayoutIsInvisible() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeFlatGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        #expect(layout.capsuleWidth == 0)
        #expect(layout.isVisible == false)
        // 渲染透明度取极限小值而非严格 0：SwiftUI 以 opacity == 0 判定「移出屏幕」，
        // 会把收起动画整体吞掉（见 HIDDEN_OPACITY_FLOOR）；交互穿透由下方 interactiveRect 严格归零保证
        #expect(layout.opacity == FluidTheme.Scale.HIDDEN_OPACITY_FLOOR)
        
        let viewportSize = CGSize(width: 640, height: 220)
        #expect(layout.interactiveRect(inViewportSize: viewportSize) == .zero)
    }
    
    @Test("平直屏展开态：胶囊在视口内水平居中、顶部贴合")
    func testFlatExpandedLayoutRect() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeFlatGeometry(),
            state: .extended,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        #expect(layout.isVisible == true)
        
        let viewportSize = CGSize(width: 640, height: 220)
        let rect = layout.interactiveRect(inViewportSize: viewportSize)
        #expect(rect == CGRect(x: 140, y: 112, width: 360, height: 108))
    }
    
    @Test("验证刘海屏空间拓扑：硬件死区居中、耳翼精准对称避让且展开态主内容严格下沉避让")
    func testNotchSpatialTopology() {
        // 1. 紧凑态
        let compactLayout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        let compactSpatial = compactLayout.spatial
        #expect(compactSpatial.hasPhysicalNotch == true)
        #expect(compactSpatial.isExpanded == false)
        #expect(compactSpatial.hardwareNotchBounds.width == 160)
        #expect(compactSpatial.hardwareNotchBounds.height == 32)
        // 紧凑态胶囊宽 = 刘海宽 + 单侧耳翼跨度 × 2，故 notchX == EAR_WING_SPAN
        // 耳翼留白统一自「可见体边缘」起算：标称胶囊框与可见轮廓之间还差一个喇叭弧半径
        // （底座主竖边取 minX + topEarRadius），故槽位左起点 = topEarRadius + WING_CONTENT_PADDING，
        // 槽位右端点落在 notchX − WING_CONTENT_PADDING，两侧留白严格等宽。
        let earRadius = FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch: true)
        let contentPadding = FluidTheme.Dimension.WING_CONTENT_PADDING
        let expectedCompactWingWidth = FluidTheme.Dimension.EAR_WING_SPAN
            - earRadius
            - contentPadding * 2.0
        #expect(compactSpatial.leadingWingBounds.width == expectedCompactWingWidth)
        #expect(compactSpatial.trailingWingBounds.width == expectedCompactWingWidth)
        #expect(compactSpatial.subNotchContentBounds == .zero)
        
        // 紧凑态：到可见外边缘 == 到物理刘海边缘
        let compactLeadingToEdge = compactSpatial.leadingWingBounds.minX - earRadius
        let compactLeadingToNotch = compactSpatial.hardwareNotchBounds.minX
            - compactSpatial.leadingWingBounds.maxX
        let compactTrailingToNotch = compactSpatial.trailingWingBounds.minX
            - compactSpatial.hardwareNotchBounds.maxX
        let compactTrailingToEdge = compactSpatial.capsuleSize.width
            - earRadius
            - compactSpatial.trailingWingBounds.maxX
        #expect(compactLeadingToEdge == contentPadding)
        #expect(compactLeadingToNotch == contentPadding)
        #expect(compactTrailingToNotch == contentPadding)
        #expect(compactTrailingToEdge == contentPadding)
        
        // 2. 展开态
        let expandedLayout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .extended,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        let expandedSpatial = expandedLayout.spatial
        #expect(expandedSpatial.hasPhysicalNotch == true)
        #expect(expandedSpatial.isExpanded == true)
        
        // 物理刘海在 360 宽胶囊中居中: originX = (360 - 160) / 2 = 100
        #expect(expandedSpatial.hardwareNotchBounds == CGRect(x: 100, y: 0, width: 160, height: 32))
        
        // 左耳翼有效宽度: notchX(100) − topEarRadius − WING_CONTENT_PADDING × 2
        // 关键不变式：留白与紧凑态**同值**——边距随胶囊宽度自适应，但「到边 == 到刘海」的
        // 视觉契约跨态恒定，用户视觉上才不会出现展开态内容贴边框、紧凑态内容贴刘海的不统一。
        let expectedWingWidth = 100 - earRadius - contentPadding * 2.0
        #expect(expandedSpatial.leadingWingBounds.width == expectedWingWidth)
        #expect(expandedSpatial.trailingWingBounds.width == expectedWingWidth)
        
        // 展开态：到可见外边缘 == 到物理刘海边缘 == 紧凑态同值
        let expandedLeadingToEdge = expandedSpatial.leadingWingBounds.minX - earRadius
        let expandedLeadingToNotch = expandedSpatial.hardwareNotchBounds.minX
            - expandedSpatial.leadingWingBounds.maxX
        let expandedTrailingToNotch = expandedSpatial.trailingWingBounds.minX
            - expandedSpatial.hardwareNotchBounds.maxX
        let expandedTrailingToEdge = expandedSpatial.capsuleSize.width
            - earRadius
            - expandedSpatial.trailingWingBounds.maxX
        #expect(expandedLeadingToEdge == contentPadding)
        #expect(expandedLeadingToNotch == contentPadding)
        #expect(expandedTrailingToNotch == contentPadding)
        #expect(expandedTrailingToEdge == contentPadding)
        
        // 跨态一致性守卫：紧凑与展开的四段留白逐项恒等
        #expect(expandedLeadingToEdge == compactLeadingToEdge)
        #expect(expandedLeadingToNotch == compactLeadingToNotch)
        #expect(expandedTrailingToNotch == compactTrailingToNotch)
        #expect(expandedTrailingToEdge == compactTrailingToEdge)
        
        // 左右耳翼槽位严格镜像对称
        #expect(expandedSpatial.leadingWingBounds.width == expandedSpatial.trailingWingBounds.width)
        
        // 下沉主内容严格位于刘海下方避让呼吸间距
        let expectedTop = 32 + FluidTheme.Dimension.NOTCH_CONTENT_SPACING
        #expect(expandedSpatial.subNotchContentBounds.minY == expectedTop)
        #expect(expandedSpatial.subNotchContentBounds.width == 360 - (FluidTheme.Dimension.EXPANDED_HORIZONTAL_PADDING * 2.0))
    }
    
    @Test("验证平直外接屏空间拓扑：无硬件死区，但耳翼槽位必须存在且左右镜像")
    func testFlatSpatialTopology() {
        let expandedLayout = IslandLayoutEngine.layout(
            geometry: makeFlatGeometry(),
            state: .extended,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        let spatial = expandedLayout.spatial
        #expect(spatial.hasPhysicalNotch == false)
        #expect(spatial.isExpanded == true)
        #expect(spatial.hardwareNotchBounds == .zero)
        
        // 平直屏虽无刘海可避让，耳翼槽仍必须存在：它是返回 / 插件面孔 / 面板切换（设置入口）
        // 的唯一落点，归零会让外接屏展开态彻底失去设置入口
        let headerHeight = FluidTheme.Dimension.FLAT_HEADER_HEIGHT
        let contentPadding = FluidTheme.Dimension.WING_CONTENT_PADDING
        #expect(spatial.leadingWingBounds.width > 0)
        #expect(spatial.trailingWingBounds.width > 0)
        #expect(spatial.leadingWingBounds.width == spatial.trailingWingBounds.width)
        #expect(spatial.leadingWingBounds.height == headerHeight)
        #expect(spatial.trailingWingBounds.height == headerHeight)
        // 到胶囊两侧可见边缘留白同值，左右严格镜像
        #expect(spatial.leadingWingBounds.minX == contentPadding)
        #expect(spatial.capsuleSize.width - spatial.trailingWingBounds.maxX == contentPadding)
        #expect(spatial.leadingWingBounds.minY == 0)
        #expect(spatial.trailingWingBounds.minY == 0)
        // 主内容自顶部条带下沿 + 呼吸间距处展开
        #expect(spatial.subNotchContentBounds.minY == headerHeight + FluidTheme.Dimension.NOTCH_CONTENT_SPACING)
    }
    
    @Test("验证平直外接屏未展开常态耳翼严格归零（直通不变量不被展开态改动波及）")
    func testFlatCompactWingsRemainZero() {
        let compactLayout = IslandLayoutEngine.layout(
            geometry: makeFlatGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        #expect(compactLayout.spatial.leadingWingBounds == .zero)
        #expect(compactLayout.spatial.trailingWingBounds == .zero)
        #expect(compactLayout.spatial.subNotchContentBounds == .zero)
    }
    
    @Test("视口 Frame：水平居中吸顶，高度恒为固定视口高，不随交互态变化")
    func testViewportFrameIsStableAndTopPinned() {
        let geometry = makeNotchGeometry()
        let frame = IslandLayoutEngine.viewportFrame(for: geometry)
        
        let expectedWidth = min(geometry.screenFrame.width, FluidTheme.Dimension.MAX_VIEWPORT_WIDTH)
        #expect(frame.width == expectedWidth)
        #expect(frame.height == FluidTheme.Dimension.VIEWPORT_HEIGHT)
        #expect(frame.midX == geometry.screenFrame.midX)
        // 吸顶：视口顶边必须与屏幕顶边严格重合
        #expect(frame.maxY == geometry.screenFrame.maxY)
    }
    
    /// 回归守卫：`InteractionMonitor` 的 CPU 熔断阈值取视口底沿，只有当它不高于岛体最大展开高度时
    /// 才是安全的短路。一旦熔断阈值切入展开面板范围，光标在面板内下移就会被误判为「移出」而收起，
    /// 面板下半屏控件全部失效。故此处钉死：视口底沿必须覆盖岛内最高展开面板。
    @Test("熔断阈值守卫：视口底沿不得切入岛内最高展开面板范围")
    func testFuseThresholdCoversTallestExpandedSurface() {
        for geometry in [makeNotchGeometry(), makeFlatGeometry()] {
            let viewportFrame = IslandLayoutEngine.viewportFrame(for: geometry)
            // 熔断阈值即视口底沿（Cocoa 坐标），其下方不可能出现岛体任何形态
            let fuseThresholdY = viewportFrame.minY
            // 岛内最高的展开页：实况页（含底栏）
            let tallestPanelBottomY = viewportFrame.maxY - FluidTheme.Dimension.DECK_PAGE_HEIGHT
            #expect(fuseThresholdY <= tallestPanelBottomY)
            // 且熔断阈值必须仍在屏内，否则熔断形同虚设
            #expect(fuseThresholdY >= geometry.screenFrame.minY)
        }
    }
    
    @Test("屏幕坐标系交互矩形：由视口 Frame 与胶囊矩形合成，与 Hit-Test 同源同算")
    func testCapsuleScreenRectComposition() {
        let geometry = makeNotchGeometry()
        let viewportFrame = IslandLayoutEngine.viewportFrame(for: geometry)
        let localLayout = IslandLayoutEngine.layout(
            geometry: geometry,
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        let localRect = localLayout.capsuleRect(inViewportSize: viewportFrame.size)
        let screenRect = IslandLayoutEngine.capsuleScreenRect(
            for: geometry,
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        
        #expect(screenRect == localRect.offsetBy(dx: viewportFrame.minX, dy: viewportFrame.minY))
        // 紧凑态胶囊吸顶：屏幕坐标系下顶边与屏幕顶边重合
        #expect(screenRect.maxY == geometry.screenFrame.maxY)
        #expect(screenRect.width == localLayout.capsuleWidth)
    }
    
    @Test("平直外接屏未展开：屏幕坐标系交互矩形严格归零，100% 物理穿透")
    func testFlatCompactScreenRectIsZero() {
        let screenRect = IslandLayoutEngine.capsuleScreenRect(
            for: makeFlatGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        #expect(screenRect == .zero)
    }
    
    @Test("平直外接屏展开态：屏幕坐标系交互矩形非空并吸顶贴合")
    func testFlatExpandedScreenRectIsTopPinned() {
        let geometry = makeFlatGeometry()
        let screenRect = IslandLayoutEngine.capsuleScreenRect(
            for: geometry,
            state: .extended,
            expandedSize: expandedSize,
            showsLeadingWingContent: true, showsTrailingWingContent: true
        )
        #expect(screenRect.isEmpty == false)
        #expect(screenRect.maxY == geometry.screenFrame.maxY)
        #expect(screenRect.width == expandedSize.width)
        #expect(screenRect.height == expandedSize.height)
    }
    
    @Test("左右耳翼独立伸缩：仅左侧有内容时单侧延伸，右侧槽位严格归零")
    func testAsymmetricWingLeadingOnly() {
        let geometry = makeNotchGeometry()
        let layout = IslandLayoutEngine.layout(
            geometry: geometry,
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true,
            showsTrailingWingContent: false
        )
        let earRadius = FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch: true)
        let span = FluidTheme.Dimension.EAR_WING_SPAN
        #expect(layout.capsuleWidth == 160 + span)
        // 以物理刘海为锚：视口内刘海居中 (1200 - 160)/2 = 520，胶囊向左延伸 span 即起点 520 - span
        let viewportFrame = IslandLayoutEngine.viewportFrame(for: geometry)
        let notchXInViewport = (viewportFrame.width - 160) / 2.0
        #expect(layout.capsuleOriginX == notchXInViewport - span)
        let rect = layout.interactiveRect(inViewportSize: viewportFrame.size)
        #expect(rect.minX == notchXInViewport - span)
        #expect(rect.maxX == notchXInViewport + 160) // 右侧紧贴物理刘海右缘，零突兀黑底座
        
        #expect(layout.spatial.hardwareNotchBounds.minX == span)
        #expect(layout.spatial.leadingWingBounds.width == span
            - earRadius
            - FluidTheme.Dimension.WING_CONTENT_PADDING * 2.0)
        #expect(layout.spatial.trailingWingBounds.width == 0)
    }
    
    @Test("左右耳翼独立伸缩：仅右侧有内容时右侧延伸，左侧槽位严格归零")
    func testAsymmetricWingTrailingOnly() {
        let geometry = makeNotchGeometry()
        let layout = IslandLayoutEngine.layout(
            geometry: geometry,
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: false,
            showsTrailingWingContent: true
        )
        let span = FluidTheme.Dimension.EAR_WING_SPAN
        #expect(layout.capsuleWidth == 160 + span)
        // 左侧无延伸，胶囊起点紧贴物理刘海左缘
        let viewportFrame = IslandLayoutEngine.viewportFrame(for: geometry)
        let notchXInViewport = (viewportFrame.width - 160) / 2.0
        #expect(layout.capsuleOriginX == notchXInViewport)
        let rect = layout.interactiveRect(inViewportSize: viewportFrame.size)
        #expect(rect.minX == notchXInViewport) // 左侧紧贴物理刘海左缘，零裸露刘海
        #expect(rect.maxX == notchXInViewport + 160 + span)
        
        #expect(layout.spatial.hardwareNotchBounds.minX == 0)
        #expect(layout.spatial.leadingWingBounds.width == 0)
        #expect(layout.spatial.trailingWingBounds.width > 0)
    }
    
    @Test("左右耳翼独立伸缩：两侧均无内容时胶囊与物理刘海全等宽（按内容动态收拢）")
    func testAsymmetricWingBothCollapsed() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: false,
            showsTrailingWingContent: false
        )
        #expect(layout.capsuleWidth == 160)
        #expect(layout.spatial.leadingWingBounds.width == 0)
        #expect(layout.spatial.trailingWingBounds.width == 0)
        #expect(layout.spatial.hardwareNotchBounds == CGRect(x: 0, y: 0, width: 160, height: 32))
    }
    
    @Test("冷启动未唤醒时左右耳翼整体收拢：即使某侧有内容也不延伸（与偏好收拢收敛同一几何目标）")
    func testUnawakenedCollapsesBothWingsRegardlessOfContent() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            isAwakened: false,
            showsLeadingWingContent: true,
            showsTrailingWingContent: false
        )
        #expect(layout.capsuleWidth == 160)
        #expect(layout.spatial.leadingWingBounds.width == 0)
        #expect(layout.spatial.trailingWingBounds.width == 0)
    }

    @Test("岛体黑带起止对齐 hardwareNotchBounds：紧凑仅左翼时不得按胶囊中心对称")
    func testCapsuleVoidBandStopsFollowLeadingOnlyHardwareNotch() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: true,
            showsTrailingWingContent: false
        )
        let notch = layout.spatial.hardwareNotchBounds
        let stops = FluidTheme.ColorPalette.capsuleVoidBandStops(
            hardwareNotchMinX: notch.minX,
            hardwareNotchWidth: notch.width,
            capsuleWidth: layout.capsuleWidth
        )
        #expect(stops.leading == notch.minX / layout.capsuleWidth)
        #expect(stops.trailing == notch.maxX / layout.capsuleWidth)
        // 回归：旧实现把黑带夹在 0.5±half，仅左翼时与真实刘海错位。
        let half = (notch.width / layout.capsuleWidth) / 2
        let centeredLeading = 0.5 - half
        #expect(abs(stops.leading - centeredLeading) > 0.01)
    }

    @Test("岛体黑带起止对齐 hardwareNotchBounds：紧凑仅右翼时左缘落在 0")
    func testCapsuleVoidBandStopsFollowTrailingOnlyHardwareNotch() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .compact,
            expandedSize: expandedSize,
            showsLeadingWingContent: false,
            showsTrailingWingContent: true
        )
        let notch = layout.spatial.hardwareNotchBounds
        let stops = FluidTheme.ColorPalette.capsuleVoidBandStops(
            hardwareNotchMinX: notch.minX,
            hardwareNotchWidth: notch.width,
            capsuleWidth: layout.capsuleWidth
        )
        #expect(notch.minX == 0)
        #expect(stops.leading == 0)
        #expect(stops.trailing == notch.width / layout.capsuleWidth)
        let half = (notch.width / layout.capsuleWidth) / 2
        #expect(abs(stops.leading - (0.5 - half)) > 0.01)
    }
}

@Suite("甲板气泡命中")
struct DeckBubbleShapeTests {
    @Test("气泡主体中心认领点击，圆角外的矩形角穿透")
    func testInteriorClaimsAndCornerPassesThrough() {
        let size = CGSize(
            width: FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.DECK_PAGE_HEIGHT + FluidTheme.Dimension.DECK_BUBBLE_TIP_HEIGHT
        )
        let bounds = CGRect(origin: .zero, size: size)
        let tipX = size.width / 2
        // AppKit 底左原点：垂直中点落在圆角主体内。
        let center = CGPoint(x: tipX, y: size.height / 2)
        #expect(
            DeckBubbleShape.containsAppKitPoint(
                center,
                in: bounds,
                tipCenterX: tipX,
                tipPointsUp: true
            )
        )
        // 左下角在圆角之外，应穿透。
        let corner = CGPoint(x: 0, y: 0)
        #expect(
            DeckBubbleShape.containsAppKitPoint(
                corner,
                in: bounds,
                tipCenterX: tipX,
                tipPointsUp: true
            ) == false
        )
    }

    /// 非不透明窗口按缓冲里的 alpha 决定点击落点。玻璃不写 alpha，上一版只改 hitTest，点击仍穿到下层。
    @Test("气泡内窗口缓冲不透明，圆角外仍全透明")
    @MainActor
    func testBubbleBackingOpaqueInsideClearOutside() {
        let size = NSSize(
            width: FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH,
            height: FluidTheme.Dimension.DECK_PAGE_HEIGHT + FluidTheme.Dimension.DECK_BUBBLE_TIP_HEIGHT
        )
        let root = DeckBubbleHitContainer(frame: NSRect(origin: .zero, size: size))
        root.tipCenterX = size.width / 2
        root.tipPointsUp = true
        // 与甲板相同：整窗铺一块透明 layer 子视图。它不能把气泡内的不透明底抠掉。
        let host = NSView(frame: root.bounds)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        root.addSubview(host)
        let window = NSWindow(
            contentRect: root.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = root

        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
            Issue.record("无法取得气泡缓冲")
            return
        }
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor.clear.setFill()
            root.bounds.fill(using: .copy)
            NSGraphicsContext.restoreGraphicsState()
        }
        root.cacheDisplay(in: root.bounds, to: rep)

        let midX = Int(size.width / 2)
        let midY = Int(size.height / 2)
        let center = rep.colorAt(x: midX, y: midY)
        let corner = rep.colorAt(x: 0, y: 0)
        #expect(center?.alphaComponent == 1)
        #expect(corner?.alphaComponent == 0)
    }
}

/// 两端切线竖直的三次曲线。t = 0 在右下角，t = 1 在左下角。
/// x = left + width * (1-t)^2 * (1+2t)，y = top + 3 * drop * t * (1-t)。
private func joinCurveY(x: CGFloat, drop: CGFloat, in notch: CGRect) -> CGFloat {
    let fraction = min(max((x - notch.minX) / notch.width, 0), 1)
    var low: CGFloat = 0
    var high: CGFloat = 1
    for _ in 0..<48 {
        let mid = (low + high) / 2
        let xFraction = (1 - mid) * (1 - mid) * (1 + 2 * mid)
        if xFraction > fraction {
            low = mid
        } else {
            high = mid
        }
    }
    let t = (low + high) / 2
    return notch.height + 3 * drop * t * (1 - t)
}

@Suite("展开岛顶带渐变")
struct ExpandedIslandBandTests {
    /// 展开态黑只盖住物理刘海，下沿是一条向下的弧。菜单栏高度上刘海左右保持浅色。
    @Test("下沿圆弧过渡，菜单栏肩部和主槽保持浅色")
    @MainActor
    func testExpandedTopBandFadesAndBodyStaysLight() {
        let width: CGFloat = 440
        let height: CGFloat = 280
        let notch = CGRect(x: 120, y: 0, width: 200, height: 32)
        let root = IslandBaseShape(
            isExpanded: true,
            voidLeadingStop: notch.minX / width,
            voidTrailingStop: notch.maxX / width,
            hardwareNotchBounds: notch
        )
        .frame(width: width, height: height)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            Issue.record("无法取得岛体缓冲")
            return
        }
        host.cacheDisplay(in: host.bounds, to: rep)

        let scale = CGFloat(rep.pixelsWide) / width
        func luminance(x: CGFloat, y: CGFloat) -> CGFloat {
            let px = min(max(Int(x * scale), 0), rep.pixelsWide - 1)
            let py = min(max(Int(y * scale), 0), rep.pixelsHigh - 1)
            guard let color = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return -1 }
            return (color.redComponent + color.greenComponent + color.blueComponent) / 3
        }

        // colorAt 的 y 从图像上沿起算。缓冲可能是 2x，采样按点乘像素比。
        let radius = FluidTheme.Dimension.EXPANDED_NOTCH_JOIN_RADIUS
        let solidStop = FluidTheme.Dimension.EXPANDED_NOTCH_JOIN_SOLID_STOP
        // 控制点下沉 radius，三次曲线中点下沉是它的 3/4，与绘制同一条弧。
        let innerSag = notch.height + radius * solidStop * 3 / 4
        let outerSag = notch.height + radius * 3 / 4
        let notchCenter = luminance(x: notch.midX, y: notch.height / 2)
        let farWing = luminance(x: 24, y: notch.height / 2)
        // 菜单栏高度上，刘海旁边必须是浅色。水平涂肩会把这里涂灰。
        let menuShoulder = luminance(x: notch.minX - radius / 2, y: notch.height / 2)
        // 弧不向肩部鼓出。直角块垫阴影时，这个点会变黑。
        let besideCorner = luminance(x: notch.minX - 8, y: notch.height + 6)
        let onSolidArc = luminance(x: notch.midX, y: (notch.height + innerSag) / 2)
        let inFade = luminance(x: notch.midX, y: (innerSag + outerSag) / 2)
        let body = luminance(x: width / 2, y: height / 2)
        let belowFade = luminance(x: notch.midX, y: outerSag + 10)
        // 水平色标会把内弧中点以上的整段涂黑。侧点落在内弧之下、外弧之上，必须已经离开纯黑。
        let sideX = notch.minX + 24
        let sideInnerY = joinCurveY(x: sideX, drop: radius * solidStop, in: notch)
        let sideOuterY = joinCurveY(x: sideX, drop: radius, in: notch)
        let aboveSideArc = luminance(x: sideX, y: (notch.height + sideInnerY) / 2)
        let besideArc = luminance(x: sideX, y: sideInnerY + 2)
        let belowSideArc = luminance(x: sideX, y: sideOuterY + 4)
        #expect(notchCenter < 0.15)
        #expect(farWing > 0.85)
        #expect(menuShoulder > 0.85)
        #expect(besideCorner > 0.85)
        #expect(onSolidArc < 0.15)
        #expect(inFade > 0.2)
        #expect(inFade < 0.85)
        #expect(body > 0.85)
        #expect(belowFade > 0.85)
        #expect(aboveSideArc < 0.15)
        #expect(besideArc > 0.2)
        #expect(besideArc < 0.85)
        #expect(belowSideArc > 0.85)
    }

    /// 弹簧中途帧宽小于布局宽，刘海矩形仍是终态坐标。黑必须按当前帧重新居中，并保持硬件宽度。
    @Test("弹簧中途帧宽变窄时黑带仍以硬件宽度居中")
    @MainActor
    func testExpandedBandStaysCenteredWhenFrameIsNarrowerThanLayout() {
        let layoutWidth: CGFloat = 440
        let frameWidth: CGFloat = 300
        let notchWidth: CGFloat = 200
        let notch = CGRect(x: (layoutWidth - notchWidth) / 2, y: 0, width: notchWidth, height: 32)
        let height: CGFloat = 80
        let root = IslandBaseShape(
            isExpanded: true,
            voidLeadingStop: notch.minX / layoutWidth,
            voidTrailingStop: notch.maxX / layoutWidth,
            hardwareNotchBounds: notch
        )
        .frame(width: frameWidth, height: height)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(x: 0, y: 0, width: frameWidth, height: height)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            Issue.record("无法取得岛体缓冲")
            return
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / frameWidth
        func luminance(x: CGFloat, y: CGFloat) -> CGFloat {
            let px = min(max(Int(x * scale), 0), rep.pixelsWide - 1)
            let py = min(max(Int(y * scale), 0), rep.pixelsHigh - 1)
            guard let color = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return -1 }
            return (color.redComponent + color.greenComponent + color.blueComponent) / 3
        }
        let bandY = notch.height / 2
        let liveNotchMinX = (frameWidth - notchWidth) / 2
        #expect(luminance(x: frameWidth / 2, y: bandY) < 0.15)
        #expect(luminance(x: liveNotchMinX + 8, y: bandY) < 0.15)
        #expect(luminance(x: liveNotchMinX + notchWidth - 8, y: bandY) < 0.15)
        #expect(luminance(x: 16, y: bandY) > 0.85)
        #expect(luminance(x: frameWidth - 16, y: bandY) > 0.85)
    }
}
