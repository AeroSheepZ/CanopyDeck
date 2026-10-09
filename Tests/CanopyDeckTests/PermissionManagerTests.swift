import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("PermissionManager 系统权限管理测试")
struct PermissionManagerTests {
    
    @Test("验证权限类型枚举与深层跳转 URL 完整有效")
    func testPermissionTypeProperties() {
        let allTypes = PermissionType.allCases
        #expect(allTypes.count == 3)
        #expect(allTypes.contains(.accessibility))
        #expect(allTypes.contains(.screenCapture))
        #expect(allTypes.contains(.finderAutomation))
        
        for type in allTypes {
            #expect(!type.displayName.isEmpty)
            #expect(!type.explanation.isEmpty)
            #expect(type.settingsURL != nil)
            #expect(type.settingsURL?.scheme == "x-apple.systempreferences")
        }
    }
    
    @Test("验证设置面板只呈现当前版本实际消费的权限（无消费点不得索取授权）")
    func testSettingsPresentedPermissionsOnlyIncludeConsumed() {
        let presented = PermissionType.presentedInSettings
        
        #expect(!presented.isEmpty)
        #expect(presented.contains(.accessibility))
        
        for type in presented {
            #expect(type.isConsumedByCurrentBuild)
        }
        
        let unconsumed = PermissionType.allCases.filter { !$0.isConsumedByCurrentBuild }
        for type in unconsumed {
            #expect(!presented.contains(type))
        }
    }
    
    @Test("验证 PermissionManager 状态探测初始化与逻辑判定")
    @MainActor
    func testPermissionManagerLogic() {
        let manager = PermissionManager()
        manager.refreshStatus()
        
        // 就绪门槛只统计当前版本实际消费的权限（presentedInSettings 亦为面板呈现的唯一依据）。
        // 辅助功能与访达自动化在消费中，屏幕录制仍是无消费点探针，不得计入「必需」门槛。
        let consumedGranted = PermissionType.presentedInSettings.allSatisfy { manager.isGranted($0) }
        #expect(manager.hasAllRequiredPermissions == consumedGranted)
        #expect(manager.isGranted(.finderAutomation) == manager.isFinderAutomationGranted)
        
        // 按类型分派的状态读取必须与具名状态一致（界面层据此统一取值，不做类型分派）
        #expect(manager.isGranted(.accessibility) == manager.isAccessibilityGranted)
        #expect(manager.isGranted(.screenCapture) == manager.isScreenCaptureGranted)
    }
}
