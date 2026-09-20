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
}
