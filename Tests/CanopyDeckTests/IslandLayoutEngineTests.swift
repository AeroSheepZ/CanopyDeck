import Foundation
import CoreGraphics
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
            expandedSize: expandedSize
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
            isAwakened: false
        )
        // 未唤醒时，胶囊宽度刚好等于物理刘海自身宽度 (160)，两翼耳带未伸展
        #expect(layout.capsuleWidth == 160)
        #expect(layout.capsuleHeight == 32)
        #expect(layout.spatial.leadingWingBounds.width == 0)
        #expect(layout.spatial.trailingWingBounds.width == 0)
    }
    
    @Test("刘海屏展开态：取插件期望尺寸，圆角为展开值")
    func testNotchExpandedLayout() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .extended,
            expandedSize: expandedSize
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
            expandedSize: expandedSize
        )
        #expect(layout.capsuleWidth == 0)
        #expect(layout.isVisible == false)
        #expect(layout.opacity == 0.0)
        
        let viewportSize = CGSize(width: 640, height: 220)
        #expect(layout.interactiveRect(inViewportSize: viewportSize) == .zero)
    }
    
    @Test("平直屏展开态：胶囊在视口内水平居中、顶部贴合")
    func testFlatExpandedLayoutRect() {
        let layout = IslandLayoutEngine.layout(
            geometry: makeFlatGeometry(),
            state: .extended,
            expandedSize: expandedSize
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
            expandedSize: expandedSize
        )
        let compactSpatial = compactLayout.spatial
        #expect(compactSpatial.hasPhysicalNotch == true)
        #expect(compactSpatial.isExpanded == false)
        #expect(compactSpatial.hardwareNotchBounds.width == 160)
        #expect(compactSpatial.hardwareNotchBounds.height == 32)
        #expect(compactSpatial.leadingWingBounds.width > 0)
        #expect(compactSpatial.trailingWingBounds.width > 0)
        #expect(compactSpatial.subNotchContentBounds == .zero)
        
        // 2. 展开态
        let expandedLayout = IslandLayoutEngine.layout(
            geometry: makeNotchGeometry(),
            state: .extended,
            expandedSize: expandedSize
        )
        let expandedSpatial = expandedLayout.spatial
        #expect(expandedSpatial.hasPhysicalNotch == true)
        #expect(expandedSpatial.isExpanded == true)
        
        // 物理刘海在 360 宽胶囊中居中: originX = (360 - 160) / 2 = 100
        #expect(expandedSpatial.hardwareNotchBounds == CGRect(x: 100, y: 0, width: 160, height: 32))
        
        // 左耳翼有效宽度: 100 - WING_OUTER_PADDING - WING_INNER_PADDING
        let expectedWingWidth = 100 - FluidTheme.Dimension.WING_OUTER_PADDING - FluidTheme.Dimension.WING_INNER_PADDING
        #expect(expandedSpatial.leadingWingBounds.width == expectedWingWidth)
        #expect(expandedSpatial.trailingWingBounds.width == expectedWingWidth)
        
        // 下沉主内容严格位于刘海下方避让呼吸间距
        let expectedTop = 32 + FluidTheme.Dimension.NOTCH_CONTENT_SPACING
        #expect(expandedSpatial.subNotchContentBounds.minY == expectedTop)
        #expect(expandedSpatial.subNotchContentBounds.width == 360 - (FluidTheme.Dimension.EXPANDED_HORIZONTAL_PADDING * 2.0))
    }
    
    @Test("验证平直外接屏空间拓扑：无硬件死区，主内容直接从顶部安全间距展开")
    func testFlatSpatialTopology() {
        let expandedLayout = IslandLayoutEngine.layout(
            geometry: makeFlatGeometry(),
            state: .extended,
            expandedSize: expandedSize
        )
        let spatial = expandedLayout.spatial
        #expect(spatial.hasPhysicalNotch == false)
        #expect(spatial.isExpanded == true)
        #expect(spatial.hardwareNotchBounds == .zero)
        #expect(spatial.leadingWingBounds == .zero)
        #expect(spatial.trailingWingBounds == .zero)
        #expect(spatial.subNotchContentBounds.minY == FluidTheme.Dimension.FLAT_CONTENT_TOP_PADDING)
    }
}
