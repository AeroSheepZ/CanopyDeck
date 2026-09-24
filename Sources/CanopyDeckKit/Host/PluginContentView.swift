import SwiftUI
import CanopyPluginSPI

/// 声明式插件内容树映射器（将 Codable 数据模型无损映射为原生 SwiftUI 视图树）
///
/// 遵循设计规范：
/// 1. 严格映射 `FluidTheme.Panel` 与 `FluidTheme.Chrome` 的具名常量，绝不向视图层内联任何裸数值（C1）；
/// 2. 递归深度保护，杜绝过度嵌套导致主线程卡顿；
/// 3. 用户交互事件统一经闭包路由，解耦视图与具体进程通道。
@MainActor
public struct PluginContentView: View {
    private let content: PluginContent
    private let depth: Int
    private let onAction: ((String) -> Void)?
    
    public init(
        content: PluginContent,
        depth: Int = 0,
        onAction: ((String) -> Void)? = nil
    ) {
        self.content = content
        self.depth = depth
        self.onAction = onAction
    }
    
    public var body: some View {
        if depth > FluidTheme.Panel.CONTENT_TREE_MAX_DEPTH {
            // 递归深度超限熔断：避免恶性嵌套树耗尽计算资源
            Text("内容嵌套层级过深")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
        } else {
            renderContent(content)
        }
    }
    
    @ViewBuilder
    private func renderContent(_ content: PluginContent) -> some View {
        switch content {
        case .stack(let children, let spacing):
            VStack(alignment: .leading, spacing: mapSpacing(spacing)) {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    PluginContentView(content: child, depth: depth + 1, onAction: onAction)
                }
            }
            
        case .text(let text, let style):
            Text(text)
                .font(.system(
                    size: mapFontSize(style.fontScale),
                    weight: style.isBold ? .bold : .regular
                ))
                .foregroundColor(.white.opacity(
                    style.isSecondary
                    ? FluidTheme.Panel.TEXT_SECONDARY_OPACITY
                    : FluidTheme.Panel.TEXT_PRIMARY_OPACITY
                ))
                
        case .badge(let badge):
            HStack(spacing: FluidTheme.Chrome.WING_STATUS_SPACING) {
                if let colorName = badge.colorName, colorName == "green" {
                    Circle()
                        .fill(FluidTheme.ColorPalette.STATUS_ACTIVE_GREEN)
                        .frame(width: FluidTheme.Chrome.WING_STATUS_DOT_SIZE, height: FluidTheme.Chrome.WING_STATUS_DOT_SIZE)
                }
                Text(badge.text)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
            }
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
            .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
            .clipShape(Capsule())
            
        case .divider:
            Divider()
                .background(Color.white.opacity(FluidTheme.Panel.DIVIDER_OPACITY))
                
        case .spacer(let size):
            Spacer(minLength: mapSpacerSize(size))
            
        case .grid(let rows):
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, item in
                            PluginContentView(content: item, depth: depth + 1, onAction: onAction)
                        }
                    }
                }
            }
            
        case .form(let form):
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                ForEach(Array(form.fields.enumerated()), id: \.offset) { _, field in
                    renderFormField(field)
                }
                Button(form.submitButtonTitle) {
                    onAction?("form_submit")
                }
                .buttonStyle(.plain)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .background(Color.white.opacity(FluidTheme.Panel.ACTION_PROMINENT_BACKGROUND_OPACITY))
                .clipShape(Capsule())
            }
            
        case .list(let list):
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                ForEach(list.items) { item in
                    HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                        if let icon = item.iconSystemName {
                            Image(systemName: icon)
                                .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        }
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                            Text(item.title)
                                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                            if let subtitle = item.subtitle {
                                Text(subtitle)
                                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                            }
                        }
                        Spacer()
                    }
                }
            }
            
        case .action(let action):
            Button {
                onAction?(action.actionID)
            } label: {
                HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                    if let icon = action.iconSystemName {
                        Image(systemName: icon)
                            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                    }
                    Text(action.title)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                }
                .foregroundColor(.white)
                .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }
    
    @ViewBuilder
    private func renderFormField(_ field: PreferenceField) -> some View {
        switch field {
        case .toggle(_, let label, let defaultValue):
            HStack {
                Text(label)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                Spacer()
                Toggle("", isOn: .constant(defaultValue))
                    .labelsHidden()
            }
        case .stepper(_, let label, _, _, _, let defaultValue):
            HStack {
                Text(label)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                Spacer()
                Text("\(Int(defaultValue))")
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
        case .text(_, let label, let placeholder, let defaultValue):
            HStack {
                Text(label)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                Spacer()
                Text(defaultValue.isEmpty ? placeholder : defaultValue)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
        case .secure(_, let label, _):
            HStack {
                Text(label)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                Spacer()
                Text("••••••••")
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, design: .monospaced))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
        case .picker(_, let label, let options, let defaultValue):
            HStack {
                Text(label)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                Spacer()
                Text(options.first(where: { $0.value == defaultValue })?.label ?? defaultValue)
                    .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
        }
    }
    
    private func mapSpacing(_ spacing: PluginSpacing) -> CGFloat {
        switch spacing {
        case .compact: return FluidTheme.Chrome.WING_STATUS_SPACING
        case .regular: return FluidTheme.Panel.CARD_ROW_SPACING
        case .loose: return FluidTheme.Panel.SECTION_GAP
        }
    }
    
    private func mapFontSize(_ size: PluginRelativeSize) -> CGFloat {
        switch size {
        case .small: return FluidTheme.Panel.ROW_HINT_FONT_SIZE
        case .medium: return FluidTheme.Panel.ROW_LABEL_FONT_SIZE
        case .large: return FluidTheme.Panel.PLACEHOLDER_ICON_FONT_SIZE
        }
    }
    
    private func mapSpacerSize(_ size: PluginRelativeSize) -> CGFloat {
        switch size {
        case .small: return FluidTheme.Panel.SECTION_SPACING
        case .medium: return FluidTheme.Panel.SECTION_GAP
        case .large: return FluidTheme.Panel.CARD_PADDING
        }
    }
}
