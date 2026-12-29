import AppKit
import SwiftUI

/// 工作台表面材质入口：统一采用自然有机风的暖米/亚麻实心纸面与极淡纸纹，不再使用冷灰毛玻璃。
public enum WorkbenchMaterial {
    public enum Role {
        /// HUD、设置详情等主工作面（暖米纸面）。
        case panel
        /// 主窗左侧导航轨（亚麻底色）。
        case sidebar
    }

    public struct Backdrop<S: Shape>: ViewModifier {
        let role: Role
        let shape: S

        public func body(content: Content) -> some View {
            content.background {
                ZStack {
                    shape.fill(role == .sidebar ? FluidTheme.Canvas.subtlePane : FluidTheme.Canvas.page)
                    PaperGrainOverlay()
                        .clipShape(shape)
                }
            }
        }
    }
}

public extension View {
    /// 工作台纸感背景。
    func workbenchBackdrop<S: Shape>(
        _ role: WorkbenchMaterial.Role,
        in shape: S
    ) -> some View {
        modifier(WorkbenchMaterial.Backdrop(role: role, shape: shape))
    }

    /// 直角铺满父容器的纸感背景。
    func workbenchBackdrop(_ role: WorkbenchMaterial.Role) -> some View {
        workbenchBackdrop(role, in: Rectangle())
    }
}
