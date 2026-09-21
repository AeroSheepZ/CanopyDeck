import SwiftUI
import AppKit

/// CanopyDeck 琥珀色官方品牌 Logo 视图
public struct CanopyLogoView: View {
    let size: CGFloat
    let cornerRadius: CGFloat
    
    public init(size: CGFloat = 24, cornerRadius: CGFloat = 6) {
        self.size = size
        self.cornerRadius = cornerRadius
    }
    
    public var body: some View {
        if let image = Self.loadedImage {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                )
                .shadow(color: Color(red: 0.9, green: 0.6, blue: 0.1).opacity(0.25), radius: 3, x: 0, y: 1)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(red: 0.95, green: 0.65, blue: 0.18), Color(red: 0.75, green: 0.45, blue: 0.1)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                Image(systemName: "sparkles")
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundColor(.black.opacity(0.85))
            }
            .frame(width: size, height: size)
        }
    }
    
    private static let loadedImage: NSImage? = {
        if let url = Bundle.module.url(forResource: "AppLogo", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }()
}

/// CanopyDeck 核心内置宿主插件（Apple 原生流体质感）
@MainActor
public final class BuiltinDemoPlugin: CanopyPlugin {
    public static let shared = BuiltinDemoPlugin()
    
    public let manifest = PluginManifest(
        id: "com.canopydeck.core",
        name: "Canopy Deck",
        description: "灵动甲板核心宿主",
        iconSystemName: "sparkles",
        priority: .contextualMedia
    )
    
    public var preferredExpandedSize: CGSize {
        return CGSize(
            width: FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH,
            height: FluidTheme.Dimension.DEFAULT_EXTENDED_HEIGHT
        )
    }
    
    public func compactLeadingView() -> AnyView? {
        AnyView(
            CanopyLogoView(size: 16, cornerRadius: 4)
        )
    }
    
    public func compactTrailingView() -> AnyView? {
        AnyView(
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                Circle()
                    .fill(Color(red: 0.2, green: 0.85, blue: 0.4))
                    .frame(width: FluidTheme.Chrome.WING_STATUS_DOT_SIZE,
                           height: FluidTheme.Chrome.WING_STATUS_DOT_SIZE)
                Text("Deck")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
            }
        )
    }
    
    public func expandedLeadingView() -> AnyView? {
        AnyView(
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                CanopyLogoView(size: 20, cornerRadius: 5)
                VStack(alignment: .leading, spacing: 0) {
                    // 名称唯一事实为 manifest.name，严禁在视图内另写一份字面量
                    Text(manifest.name)
                        .font(.system(size: FluidTheme.Chrome.PLUGIN_NAME_FONT_SIZE, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("常驻就绪")
                        .font(.system(size: FluidTheme.Chrome.WING_STATUS_FONT_SIZE))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            // 刻意不声明槽内对齐、也不撑满宽度：插件只提供**固有尺寸**内容，
            // 「撑满槽位 + 贴可见外沿」由支持层统一施加（见 CanopyPlugin 契约）。
        )
    }
    
    public func expandedTrailingView() -> AnyView? {
        AnyView(
            HStack(spacing: FluidTheme.Chrome.WING_STATUS_SPACING) {
                Circle()
                    .fill(Color(red: 0.2, green: 0.85, blue: 0.4))
                    .frame(width: FluidTheme.Chrome.WING_STATUS_DOT_SIZE,
                           height: FluidTheme.Chrome.WING_STATUS_DOT_SIZE)
                Text("活跃")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
            }
            .padding(.horizontal, FluidTheme.Chrome.WING_STATUS_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Chrome.WING_STATUS_VERTICAL_PADDING)
            .background(Color.white.opacity(FluidTheme.Chrome.WING_STATUS_BACKGROUND_OPACITY))
            .clipShape(Capsule())
            // 刻意不撑满宽度：插件只提供**固有尺寸**内容，
            // 「撑满槽位 + 贴可见外沿（把宿主切换按钮顶到最外端）」由支持层统一施加。
        )
    }
    
    public func expandedView() -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                // 状态卡片网格（刘海下方安全区完整呈现）
                HStack(spacing: 8) {
                    // 屏幕形态卡片
                    HStack(spacing: 6) {
                        Image(systemName: "display")
                            .font(.system(size: 12))
                            .foregroundColor(Color(red: 0.95, green: 0.65, blue: 0.2))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("显示拓扑")
                                .font(.system(size: 9))
                                .foregroundColor(.white.opacity(0.45))
                            Text("硬件物理适配")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.9))
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(8)
                    
                    // 触控交互卡片
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 12))
                            .foregroundColor(Color(red: 0.4, green: 0.8, blue: 1.0))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("流体形变")
                                .font(.system(size: 9))
                                .foregroundColor(.white.opacity(0.45))
                            Text("Apple 物理弹簧")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.9))
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        )
    }
    
    public private(set) var isExpandedState: Bool = false
    
    public func onExpand() {
        isExpandedState = true
    }
    
    public func onCollapse() {
        isExpandedState = false
    }
}
