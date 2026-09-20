import SwiftUI

/// 地基验证用内置 Demo 插件
@MainActor
public final class BuiltinDemoPlugin: CanopyPlugin {
    public static let shared = BuiltinDemoPlugin()
    
    public let manifest = PluginManifest(
        id: "com.canopydeck.demo",
        name: "Canopy Deck",
        description: "灵动甲板核心宿主",
        iconSystemName: "sparkles",
        priority: .contextualMedia
    )
    
    /// 展开态期望尺寸（按 Demo 插件内容实测适配）
    private static let PREFERRED_EXPANDED_SIZE = CGSize(width: 360, height: 108)
    
    public var preferredExpandedSize: CGSize {
        return Self.PREFERRED_EXPANDED_SIZE
    }
    
    public func compactLeadingView() -> AnyView? {
        AnyView(
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.yellow)
        )
    }
    
    public func compactTrailingView() -> AnyView? {
        AnyView(
            HStack(spacing: 3) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 5, height: 5)
                Text("Ready")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
        )
    }
    
    public func expandedView() -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "sparkles")
                        .foregroundColor(.yellow)
                    Text("CanopyDeck Foundation")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Text("120Hz Native")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(4)
                        .foregroundColor(.white.opacity(0.9))
                }
                
                Divider()
                    .background(Color.white.opacity(0.15))
                
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("屏幕之上的模块化灵动甲板")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.85))
                        Text("纯原生 Swift 驱动 · 零 CGS 黑魔法 · 硬件穿透")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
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
