import SwiftUI
import AppKit

/// CanopyDeck 琥珀色官方品牌 Logo 视图
public struct CanopyLogoView: View {
    let size: CGFloat
    let cornerRadius: CGFloat
    
    public init(
        size: CGFloat = FluidTheme.Chrome.BRAND_LOGO_DEFAULT_SIZE,
        cornerRadius: CGFloat = FluidTheme.Chrome.BRAND_LOGO_DEFAULT_CORNER_RADIUS
    ) {
        self.size = size
        self.cornerRadius = cornerRadius
    }
    
    public var body: some View {
        if let image = Self.logoImage {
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
                    .foregroundStyle(Color.black.opacity(0.85))
            }
            .frame(width: size, height: size)
        }
    }
    
    /// 品牌 Logo NSImage 的唯一出处：岛内旗帜视图与托盘状态项图标共用同一资源加载
    /// （托盘模板图标经背景键控抽取剪影，见 `StatusItemIcon`，不另存一份美术资产）
    public static let logoImage: NSImage? = {
        if let url = Bundle.module.url(forResource: "AppLogo", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }()
}
