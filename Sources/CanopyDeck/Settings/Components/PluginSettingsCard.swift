import CanopyDeckKit
import SwiftUI

/// 工具卡片行：只负责排序手柄、启停开关与依赖提示；偏好设置与快捷键已分别移至「通用」和「快捷键」页。
@MainActor
struct PluginSettingsCard<DragHandleGesture: Gesture>: View {
    var plugin: any CanopyPlugin
    var isDragging: Bool = false
    var canMoveUp: Bool = true
    var canMoveDown: Bool = true
    var dragHandleGesture: DragHandleGesture?
    var kernel = Kernel.shared
    @State private var isHandleHovering = false

    private var pluginID: String { plugin.id }

    private var isPluginEnabled: Bool {
        kernel.isEnabled(pluginID)
    }

    private var blockedServiceName: String? {
        let missing = plugin.serviceDependencies.first { serviceID in
            !kernel.isEnabled(serviceID) || !kernel.plugins.contains { $0.id == serviceID }
        }
        guard let missing else { return nil }
        return kernel.plugins.first { $0.id == missing }?.displayName ?? missing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                dragHandle
                Text(plugin.displayName)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                Toggle("", isOn: enabledBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!PluginEnableSwitch.allowsToggle(
                        preferenceEnabled: isPluginEnabled,
                        serviceBlocked: blockedServiceName != nil
                    ))
            }
            .accessibilityActions {
                if canMoveUp {
                    Button(String(localized: "上移", bundle: .module)) {
                        kernel.movePlugin(pluginID, earlier: true)
                    }
                }
                if canMoveDown {
                    Button(String(localized: "下移", bundle: .module)) {
                        kernel.movePlugin(pluginID, earlier: false)
                    }
                }
            }
            if let blockedServiceName {
                SettingsFootnote(text: String(localized: "依赖的服务「\(blockedServiceName)」已关闭，现在不运行。开关仍是启用偏好：可以关掉，不能在服务关闭时打开。", bundle: .module))
            }
        }
    }

    @ViewBuilder
    private var dragHandle: some View {
        let icon = Image(systemName: "line.3.horizontal")
            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .medium))
            .foregroundStyle(isDragging ? FluidTheme.ColorPalette.RUNNING_STRONG : (isHandleHovering ? FluidTheme.Ink.primary : FluidTheme.Ink.caption))
            .frame(width: FluidTheme.Chrome.FINDER_TARGET_ROW_ICON_SIZE, height: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE)
            .background {
                if isHandleHovering && !isDragging {
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS - 4, style: .continuous)
                        .fill(FluidTheme.Surface.action)
                }
            }
            .contentShape(Rectangle())
            .onHover { isHandleHovering = $0 }
            .help(String(localized: "拖动排序", bundle: .module))
            .accessibilityHidden(true)
        if let dragHandleGesture {
            icon.gesture(dragHandleGesture)
        } else {
            icon
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: {
                PluginEnableSwitch.showsOn(
                    preferenceEnabled: kernel.isEnabled(pluginID),
                    serviceBlocked: blockedServiceName != nil
                )
            },
            set: { kernel.setEnabled($0, id: pluginID) }
        )
    }
}
