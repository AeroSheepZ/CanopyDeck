import Foundation
import CoreGraphics
import Testing
@testable import CanopyDeckKit

@Suite("NotchGeometry 几何测绘测试")
struct NotchGeometryTests {
    
    @Test("验证内置物理刘海屏的紧凑尺寸居中计算")
    func testPhysicalNotchCompactBounds() {
        let screenRect = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notchRect = CGRect(x: 654, y: 948, width: 204, height: 34)
        
        let geometry = NotchGeometry(
            displayID: 1,
            displayName: "Built-in Liquid Retina XDR",
            isBuiltIn: true,
            hasPhysicalNotch: true,
            scaleFactor: 2.0,
            screenFrame: screenRect,
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 948),
            physicalNotchRect: notchRect,
            statusBarHeight: 34.0
        )
        
        #expect(geometry.hasPhysicalNotch == true)
        #expect(geometry.screenCenterX == 756.0)
        
        let compactBounds = geometry.defaultCompactBounds
        let expectedWidth = 204.0 + (FluidTheme.Dimension.EAR_WING_SPAN * 2.0)
        let expectedX: CGFloat = (1512.0 - expectedWidth) / 2.0
        #expect(abs(compactBounds.origin.x - expectedX) < 0.001)
        #expect(compactBounds.origin.y == 0)
        #expect(compactBounds.width == expectedWidth)
        #expect(compactBounds.height == 34.0)
        
        // 验证刘海屏内容安全顶部内边距避让硬件刘海
        #expect(geometry.contentSafeTopInset == 34.0 + FluidTheme.Dimension.NOTCH_CONTENT_SPACING)
        #expect(geometry.singleEarWingWidth == FluidTheme.Dimension.EAR_WING_SPAN)
    }
    
    @Test("验证外接平直显示器默认折叠常态为 0 宽隐退")
    func testExternalFlatDisplayCompactBounds() {
        let screenRect = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        
        let geometry = NotchGeometry(
            displayID: 2,
            displayName: "External 4K Monitor",
            isBuiltIn: false,
            hasPhysicalNotch: false,
            scaleFactor: 2.0,
            screenFrame: screenRect,
            visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1416),
            physicalNotchRect: .zero,
            statusBarHeight: FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT
        )
        
        #expect(geometry.hasPhysicalNotch == false)
        #expect(geometry.screenCenterX == 1512 + 1280.0)
        
        let compactBounds = geometry.defaultCompactBounds
        #expect(compactBounds.width == 0.0)
        #expect(compactBounds.height == FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT)
    }
    
    @Test("验证几何相等性比较运算符")
    func testEquality() {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let g1 = NotchGeometry(
            displayID: 10,
            isBuiltIn: true,
            hasPhysicalNotch: false,
            screenFrame: frame,
            visibleFrame: frame,
            physicalNotchRect: .zero
        )
        let g2 = NotchGeometry(
            displayID: 10,
            isBuiltIn: true,
            hasPhysicalNotch: false,
            screenFrame: frame,
            visibleFrame: frame,
            physicalNotchRect: .zero
        )
        let g3 = NotchGeometry(
            displayID: 11,
            isBuiltIn: false,
            hasPhysicalNotch: false,
            screenFrame: frame,
            visibleFrame: frame,
            physicalNotchRect: .zero
        )
        
        #expect(g1 == g2)
        #expect(g1 != g3)
    }
    
    @Test("验证顶边缘唤醒热区判定 (刘海屏全顶边 vs 平直屏中央受限)")
    func testIsPointInTopHotZone() {
        let notchGeom = NotchGeometry(
            displayID: 1,
            isBuiltIn: true,
            hasPhysicalNotch: true,
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 948),
            physicalNotchRect: CGRect(x: 654, y: 948, width: 204, height: 34)
        )
        
        // 碰顶点 (y = 981，距离顶边 1pt <= 4pt)
        #expect(notchGeom.isPointInTopHotZone(CGPoint(x: 100, y: 981)))
        // 远离顶边点 (y = 970，距离顶边 12pt > 4pt)
        #expect(!notchGeom.isPointInTopHotZone(CGPoint(x: 100, y: 970)))
        
        let flatGeom = NotchGeometry(
            displayID: 2,
            isBuiltIn: false,
            hasPhysicalNotch: false,
            screenFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1416),
            physicalNotchRect: .zero
        )
        let flatCenterX = 1512.0 + 1280.0
        
        // 中央受限热区内碰顶 (x 距中心 50pt < 140pt，y 距顶 2pt)
        #expect(flatGeom.isPointInTopHotZone(CGPoint(x: flatCenterX + 50, y: 1438), enableExternalHotZone: true))
        // 中央受限热区外碰顶 (x 距中心 200pt > 140pt)
        #expect(!flatGeom.isPointInTopHotZone(CGPoint(x: flatCenterX + 200, y: 1438), enableExternalHotZone: true))
        // 开关关闭时，即使在中央受限热区碰顶也不唤醒
        #expect(!flatGeom.isPointInTopHotZone(CGPoint(x: flatCenterX, y: 1438), enableExternalHotZone: false))
    }
}
