import AppKit
import SwiftUI

/// 设置窗、命令面板、HUD 等浮层工作台的材质入口。
/// macOS 26+ 用系统 `glassEffect`；更早系统用 Material 降级。岛体底座不走这里。
public enum WorkbenchMaterial {
    public enum Role {
        /// 命令面板、HUD、设置详情等主工作面。
        case panel
        /// 设置侧栏。
        case sidebar
    }

    /// 在内容背后铺工作台材质，并按 `shape` 裁剪。
    public struct Backdrop<S: Shape>: ViewModifier {
        let role: Role
        let shape: S

        public func body(content: Content) -> some View {
            content.background {
                if #available(macOS 26.0, *) {
                    shape
                        .fill(.clear)
                        .glassEffect(glass, in: shape)
                } else {
                    shape.fill(fallbackMaterial)
                }
            }
        }

        @available(macOS 26.0, *)
        private var glass: Glass {
            .regular
        }

        private var fallbackMaterial: Material {
            switch role {
            case .panel:
                return .regularMaterial
            case .sidebar:
                return .thickMaterial
            }
        }
    }
}

public extension View {
    /// 工作台浮层背景：有玻璃用玻璃，否则 Material。
    func workbenchBackdrop<S: Shape>(
        _ role: WorkbenchMaterial.Role,
        in shape: S
    ) -> some View {
        modifier(WorkbenchMaterial.Backdrop(role: role, shape: shape))
    }

    /// 直角铺满父容器的工作台背景（设置窗分区用）。
    func workbenchBackdrop(_ role: WorkbenchMaterial.Role) -> some View {
        workbenchBackdrop(role, in: Rectangle())
    }
}
