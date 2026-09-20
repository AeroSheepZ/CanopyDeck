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
        let expectedX: CGFloat = (1512.0 - 204.0) / 2.0
        #expect(abs(compactBounds.origin.x - expectedX) < 0.001)
        #expect(compactBounds.origin.y == 0)
        #expect(compactBounds.width == 204.0)
        #expect(compactBounds.height == 34.0)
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
}
