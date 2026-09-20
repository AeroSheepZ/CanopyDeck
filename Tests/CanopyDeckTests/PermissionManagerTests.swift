import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("PermissionManager 系统权限管理测试")
struct PermissionManagerTests {
    
    @Test("验证权限类型枚举与深层跳转 URL 完整有效")
    func testPermissionTypeProperties() {
        let allTypes = PermissionType.allCases
        #expect(allTypes.count == 2)
        #expect(allTypes.contains(.accessibility))
        #expect(allTypes.contains(.screenCapture))
        
        for type in allTypes {
            #expect(!type.displayName.isEmpty)
            #expect(!type.explanation.isEmpty)
            #expect(type.settingsURL != nil)
            #expect(type.settingsURL?.scheme == "x-apple.systempreferences")
        }
    }
    
    @Test("验证 PermissionManager 状态探测初始化与逻辑判定")
    @MainActor
    func testPermissionManagerLogic() {
        let manager = PermissionManager()
        manager.refreshStatus()
        
        let expectedAll = manager.isAccessibilityGranted && manager.isScreenCaptureGranted
        #expect(manager.hasAllRequiredPermissions == expectedAll)
    }
}
