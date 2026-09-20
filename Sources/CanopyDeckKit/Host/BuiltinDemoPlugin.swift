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
                .padding(.horizontal, 4)
        )
    }
    
    public func compactTrailingView() -> AnyView? {
        AnyView(
            HStack(spacing: 3) {
                Circle()
                    .fill(Color(red: 0.2, green: 0.85, blue: 0.4))
                    .frame(width: 5, height: 5)
                Text("Deck")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
            }
            .padding(.horizontal, 4)
        )
    }
    
    public func expandedView() -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                // 顶部品牌与实况标识
                HStack(spacing: 8) {
                    CanopyLogoView(size: 26, cornerRadius: 6)
                    
                    VStack(alignment: .leading, spacing: 1) {
                        Text("CanopyDeck")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Text("灵动甲板 · 常驻就绪")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    
                    Spacer()
                    
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(red: 0.2, green: 0.85, blue: 0.4))
                            .frame(width: 5, height: 5)
                        Text("活跃")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                }
                
                Divider()
                    .background(Color.white.opacity(0.12))
                
                // 状态卡片网格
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
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(7)
                    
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
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(7)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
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
