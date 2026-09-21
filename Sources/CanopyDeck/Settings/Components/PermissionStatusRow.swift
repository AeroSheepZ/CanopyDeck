import SwiftUI
import CanopyDeckKit

/// 设置面板权限状态行：权限名称与用途说明 + 授权状态 + 申请授权与跳转系统设置双通路
@MainActor
struct PermissionStatusRow: View {
    let type: PermissionType
    let isGranted: Bool
    let onRequest: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text(type.displayName)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                
                Text(isGranted ? "已授权" : "未授权")
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                    .foregroundColor(
                        isGranted
                            ? FluidTheme.Panel.STATUS_GRANTED_COLOR
                            : FluidTheme.Panel.STATUS_WARNING_COLOR
                    )
                
                if !isGranted {
                    SettingsActionButton("申请授权", isProminent: true, action: onRequest)
                }
                
                SettingsActionButton("系统设置") {
                    PermissionManager.openSystemSettings(for: type)
                }
            }
            
            Text(type.explanation)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                .lineLimit(2)
        }
    }
}
