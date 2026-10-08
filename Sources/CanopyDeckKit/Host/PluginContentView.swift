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
            .frame(maxWidth: .infinity, alignment: .leading)
            
        case .text(let text, let style):
            Text(text)
                .font(.system(
                    size: mapFontSize(style.fontScale),
                    weight: style.isBold ? .bold : .regular
                ))
                .monospacedDigit()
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
                    HStack(alignment: .top, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, item in
                            PluginContentView(content: item, depth: depth + 1, onAction: onAction)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
            
        case .wave(let wave):
            WaveChart(samples: wave.samples, capacity: wave.capacity, tone: wave.tone)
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
        case .readout: return FluidTheme.Panel.READOUT_VALUE_FONT_SIZE
        }
    }
    
    private func mapSpacerSize(_ size: PluginRelativeSize) -> CGFloat {
        switch size {
        case .small, .readout: return FluidTheme.Panel.SECTION_SPACING
        case .medium: return FluidTheme.Panel.SECTION_GAP
        case .large: return FluidTheme.Panel.CARD_PADDING
        }
    }
}

/// 波形统计图：样本靠右排进固定槽位，新点从右侧进入，旧点向左移出。
private struct WaveChart: View {
    let samples: [Double]
    let capacity: Int
    let tone: PluginWaveTone
    
    var body: some View {
        let tint = fillColor
        ZStack {
            VStack {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(Color.white.opacity(FluidTheme.Panel.DIVIDER_OPACITY))
                    .frame(height: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
            }
            WaveFillShape(samples: samples, capacity: capacity)
                .fill(LinearGradient(
                    colors: [
                        tint.opacity(FluidTheme.Panel.WAVE_FILL_PEAK_OPACITY),
                        tint.opacity(FluidTheme.Panel.WAVE_FILL_FLOOR_OPACITY)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ))
            WaveLineShape(samples: samples, capacity: capacity)
                .stroke(
                    tint,
                    style: StrokeStyle(
                        lineWidth: FluidTheme.Panel.WAVE_STROKE_WIDTH,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
        }
        .frame(height: FluidTheme.Panel.WAVE_CHART_HEIGHT)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    private var fillColor: Color {
        switch tone {
        case .neutral:
            return FluidTheme.ColorPalette.STATUS_INTERACTION_BLUE
        case .warning:
            return FluidTheme.Panel.STATUS_WARNING_COLOR
        }
    }
}

private struct WaveLineShape: Shape {
    let samples: [Double]
    let capacity: Int
    
    func path(in rect: CGRect) -> Path {
        WaveGeometry.linePath(samples: samples, capacity: capacity, in: rect)
    }
}

private struct WaveFillShape: Shape {
    let samples: [Double]
    let capacity: Int
    
    func path(in rect: CGRect) -> Path {
        WaveGeometry.fillPath(samples: samples, capacity: capacity, in: rect)
    }
}

private enum WaveGeometry {
    static func linePath(samples: [Double], capacity: Int, in rect: CGRect) -> Path {
        let points = plotPoints(samples: samples, capacity: capacity, in: rect)
        guard let first = points.first else { return Path() }
        var path = Path()
        path.move(to: first)
        guard points.count > 1 else { return path }
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let midX = (previous.x + current.x) / 2
            path.addCurve(
                to: current,
                control1: CGPoint(x: midX, y: previous.y),
                control2: CGPoint(x: midX, y: current.y)
            )
        }
        return path
    }
    
    static func fillPath(samples: [Double], capacity: Int, in rect: CGRect) -> Path {
        let points = plotPoints(samples: samples, capacity: capacity, in: rect)
        guard let first = points.first, let last = points.last else { return Path() }
        var path = linePath(samples: samples, capacity: capacity, in: rect)
        path.addLine(to: CGPoint(x: last.x, y: rect.maxY))
        path.addLine(to: CGPoint(x: first.x, y: rect.maxY))
        path.closeSubpath()
        return path
    }
    
    private static func plotPoints(samples: [Double], capacity: Int, in rect: CGRect) -> [CGPoint] {
        guard samples.allSatisfy({ $0.isFinite && (0...1).contains($0) }), capacity > 0 else { return [] }
        guard !samples.isEmpty, rect.width > 0, rect.height > 0 else { return [] }
        let plotted = samples.count == 1 ? [samples[0], samples[0]] : samples
        let window = max(capacity, plotted.count, 2)
        let step = rect.width / CGFloat(window - 1)
        let start = window - plotted.count
        let inset = FluidTheme.Panel.WAVE_STROKE_WIDTH / 2
        let plotHeight = max(0, rect.height - inset * 2)
        return plotted.enumerated().map { index, value in
            CGPoint(
                x: rect.minX + CGFloat(start + index) * step,
                y: rect.minY + inset + plotHeight * (1 - CGFloat(value))
            )
        }
    }
}
