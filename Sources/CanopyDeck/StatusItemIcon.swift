import AppKit
import SwiftUI
import CanopyDeckKit

/// 托盘状态项图标点尺寸（紧凑方形，紧跟系统菜单栏图标惯例）
private let STATUS_ICON_POINT_SIZE: CGFloat = 18.0
/// 托盘状态项图标像素倍率（2x 保障 Retina 清晰）
private let STATUS_ICON_PIXEL_SCALE: CGFloat = 2.0
/// 键控采样超采样倍率：在更高分辨率下键控后再降采样，为剪影边缘恢复平滑抗锯齿
private let STATUS_ICON_SUPERSAMPLE: CGFloat = 2.0
/// 镂空判定：亮度低于该值（深色五官 / 腹斑 / 天线头）按镂空处理，露出菜单栏底色
private let STATUS_ICON_HOLLOW_MAX_LUMA: Double = 55.0
/// 背景判定：非镂空像素中，饱和度低于该值（浅薄荷实底及其投影）一律按背景归零
private let STATUS_ICON_BACKGROUND_MAX_SATURATION: Double = 44.0
/// 主体包围盒裁剪后四周保留的最小留白比例（防止贴边裁切削掉轮廓）
private let STATUS_ICON_CROP_MARGIN: CGFloat = 0.05
/// 腹斑底边密封带高度：仅在腹斑（镂空）底边之下补实极小一段，封住镂空开口即止，
/// 其下腿间留空——两腿完全分开、腹斑保持为封闭内孔
private let STATUS_ICON_BELLY_SEAL_RATIO: CGFloat = 0.03
/// 指标符号的点尺寸。18pt 的符号画出来是 22pt，比品牌徽标和旁边的菜单栏图标都大
private let STATUS_METRIC_ICON_POINT_SIZE: CGFloat = 11.0
/// 单行指标符号的点尺寸（仅指标模式）。
private let STATUS_METRIC_SINGLE_LINE_ICON_POINT_SIZE: CGFloat = 12.0
/// 状态项上的多行指标字号。两行叠放后仍低于菜单栏厚度
private let STATUS_METRIC_TEXT_POINT_SIZE: CGFloat = 8.0
/// 单行指标字号（图标 + 指标、仅指标模式共用）。
private let STATUS_METRIC_SINGLE_LINE_TEXT_POINT_SIZE: CGFloat = 11.0
/// 符号和指标之间的间距
private let STATUS_METRIC_ICON_GAP: CGFloat = 2.0
/// 品牌徽标和指标文字之间的间距
private let STATUS_METRIC_BRAND_GAP: CGFloat = 4.0
/// 「图标 + 指标」模式下语义短前缀字号
private let STATUS_METRIC_PREFIX_POINT_SIZE: CGFloat = 10.0
/// 「图标 + 指标」模式下语义短前缀透明度（弱化标签突出数值）
private let STATUS_METRIC_PREFIX_ALPHA: CGFloat = 0.78
/// 语义短前缀与指标数值之间的间距
private let STATUS_METRIC_PREFIX_GAP: CGFloat = 2.5
/// 更新标记相对图标高度的比例，以及最小点尺寸已移除；更新提示由 Sparkle 原生弹窗承担。

/// 托盘状态项图标（单色模板版，自适应深浅色外观）
///
/// 菜单栏图标必须是模板图像（`isTemplate == true`）：macOS 按当前外观自主着色
/// （浅色外观呈黑色、深色外观呈白色），无需自行监听外观切换。
/// 本图标以品牌 Logo（`CanopyLogoView.logoImage`）为唯一资源底，按三态键控：
/// 浅色实底与投影一律透明、琥珀主体构成实体剪影、深色五官/腹斑构成镂空——
/// 并依主体包围盒裁边放大，使徽标占满状态项画幅而非被原图留白缩小。
@MainActor
enum StatusItemIcon {
    /// 最终状态项图标：优先单色模板版；Logo 缺失等异常场景回落到岛内同源的全彩渲染
    static var statusImage: NSImage? {
        templateIcon() ?? coloredFallback()
    }

    /// 正在显示「图标 + 指标」时，把左侧品牌模板图标、可选语义短前缀与指标文字合成一张模板图。
    /// 品牌图缺失时回退为无符号的纯文字指标图；文本为空时回到品牌徽标。
    static func brandedMetricImage(prefix: String = "", text: String) -> NSImage? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !lines.isEmpty, lines.contains(where: { !$0.isEmpty }) else { return statusImage }
        let cleanPrefix = prefix
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let brand = templateIcon() else {
            return metricImage(systemName: nil, text: cleanPrefix.isEmpty ? text : "\(cleanPrefix) \(text)")
        }
        let isSingleLine = lines.count == 1
        let showsPrefix = isSingleLine && !cleanPrefix.isEmpty
        let font = isSingleLine
            ? NSFont.monospacedDigitSystemFont(ofSize: STATUS_METRIC_SINGLE_LINE_TEXT_POINT_SIZE, weight: .medium)
            : NSFont.monospacedSystemFont(ofSize: STATUS_METRIC_TEXT_POINT_SIZE, weight: .medium)
        let prefixFont = NSFont.systemFont(ofSize: STATUS_METRIC_PREFIX_POINT_SIZE, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let prefixAttributes: [NSAttributedString.Key: Any] = [
            .font: prefixFont,
            .foregroundColor: NSColor.black.withAlphaComponent(STATUS_METRIC_PREFIX_ALPHA)
        ]
        let prefixWidth = showsPrefix ? ceil((cleanPrefix as NSString).size(withAttributes: prefixAttributes).width) : 0
        let prefixGap = showsPrefix ? STATUS_METRIC_PREFIX_GAP : 0
        let textWidth = lines
            .map { ceil(($0 as NSString).size(withAttributes: attributes).width) }
            .max() ?? 0
        let brandWidth = STATUS_ICON_POINT_SIZE
        let lineStep = ceil(font.ascender - font.descender)
        let textBlock = lineStep * CGFloat(lines.count)
        let size = NSSize(
            width: max(1, ceil(brandWidth + STATUS_METRIC_BRAND_GAP + prefixWidth + prefixGap + textWidth)),
            height: max(STATUS_ICON_POINT_SIZE, ceil(textBlock))
        )
        let image = NSImage(size: size, flipped: false) { bounds in
            let brandRect = NSRect(
                x: 0,
                y: (bounds.height - STATUS_ICON_POINT_SIZE) / 2,
                width: STATUS_ICON_POINT_SIZE,
                height: STATUS_ICON_POINT_SIZE
            )
            brand.draw(in: brandRect)
            // AppKit flipped: false 中 NSString.draw(at:) 的 y 为行框底边而非基线。
            let topEdge = (bounds.height + textBlock) / 2
            let textStartX = brandWidth + STATUS_METRIC_BRAND_GAP
            if showsPrefix {
                let valueOriginY = topEdge - lineStep
                let prefixOriginY = valueOriginY - font.descender + prefixFont.descender
                (cleanPrefix as NSString).draw(
                    at: NSPoint(x: textStartX, y: prefixOriginY),
                    withAttributes: prefixAttributes
                )
            }
            for (index, line) in lines.enumerated() {
                let originY = topEdge - CGFloat(index + 1) * lineStep
                (line as NSString).draw(
                    at: NSPoint(x: textStartX + prefixWidth + prefixGap, y: originY),
                    withAttributes: attributes
                )
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// 正在显示「仅指标」时，把该指标的符号和文字画成一张模板图。换行的指标上下排列。
    /// 符号缺失时仍画出文字；什么都没有时回到品牌徽标。
    static func metricImage(systemName: String?, text: String) -> NSImage? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !lines.isEmpty, lines.contains(where: { !$0.isEmpty }) else { return statusImage }
        let isSingleLine = lines.count == 1
        let font = isSingleLine
            ? NSFont.monospacedDigitSystemFont(ofSize: STATUS_METRIC_SINGLE_LINE_TEXT_POINT_SIZE, weight: .medium)
            : NSFont.monospacedSystemFont(ofSize: STATUS_METRIC_TEXT_POINT_SIZE, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let iconPointSize = isSingleLine ? STATUS_METRIC_SINGLE_LINE_ICON_POINT_SIZE : STATUS_METRIC_ICON_POINT_SIZE
        let configuration = NSImage.SymbolConfiguration(pointSize: iconPointSize, weight: .medium)
        let symbol = systemName.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        }
        let textWidth = lines
            .map { ceil(($0 as NSString).size(withAttributes: attributes).width) }
            .max() ?? 0
        let iconWidth = symbol?.size.width ?? 0
        let iconHeight = symbol?.size.height ?? 0
        let gap = iconWidth > 0 && textWidth > 0 ? STATUS_METRIC_ICON_GAP : 0
        let lineStep = ceil(font.ascender - font.descender)
        let textBlock = lineStep * CGFloat(lines.count)
        let size = NSSize(
            width: max(1, ceil(iconWidth + gap + textWidth)),
            height: max(STATUS_ICON_POINT_SIZE, max(ceil(iconHeight), ceil(textBlock)))
        )
        let image = NSImage(size: size, flipped: false) { bounds in
            if let symbol, iconWidth > 0 {
                let iconRect = NSRect(
                    x: 0,
                    y: (bounds.height - symbol.size.height) / 2,
                    width: symbol.size.width,
                    height: symbol.size.height
                )
                symbol.draw(in: iconRect)
                NSColor.black.setFill()
                iconRect.fill(using: .sourceAtop)
            }
            // AppKit flipped: false 中 NSString.draw(at:) 的 y 为行框底边而非基线。
            let topEdge = (bounds.height + textBlock) / 2
            for (index, line) in lines.enumerated() {
                let originY = topEdge - CGFloat(index + 1) * lineStep
                (line as NSString).draw(
                    at: NSPoint(x: iconWidth + gap, y: originY),
                    withAttributes: attributes
                )
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static var didBuildTemplate = false
    private static var cachedTemplate: NSImage?
    
    /// 单色模板图标（构建仅执行一次；Logo 缺失时返回 nil）
    private static func templateIcon() -> NSImage? {
        if !didBuildTemplate {
            didBuildTemplate = true
            cachedTemplate = Self.makeTemplateIcon()
        }
        return cachedTemplate
    }
    
    private static func makeTemplateIcon() -> NSImage? {
        guard let source = CanopyLogoView.logoImage,
              let sourceCG = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        
        let sampleSize = Int(STATUS_ICON_POINT_SIZE * STATUS_ICON_PIXEL_SCALE * STATUS_ICON_SUPERSAMPLE)
        let finalSize = Int(STATUS_ICON_POINT_SIZE * STATUS_ICON_PIXEL_SCALE)
        
        // 把源图统一绘制到超采样 RGBA8 位图，获得逐像素采样能力
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        guard let drawCtx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        drawCtx.draw(sourceCG, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
        
        // 逐像素三态键控并记录类别：2=镂空（深色五官/腹斑）、0=背景/投影、1=主体（琥珀）
        var classOf = [UInt8](repeating: 0, count: sampleSize * sampleSize)
        for i in 0..<(sampleSize * sampleSize) {
            let idx = i * 4
            let r = Double(pixels[idx])
            let g = Double(pixels[idx + 1])
            let b = Double(pixels[idx + 2])
            let luma = 0.299 * r + 0.587 * g + 0.114 * b
            let saturation = max(r, g, b) - min(r, g, b)
            let cls: UInt8
            if luma < STATUS_ICON_HOLLOW_MAX_LUMA {
                cls = 2
            } else if saturation < STATUS_ICON_BACKGROUND_MAX_SATURATION {
                cls = 0
            } else {
                cls = 1
            }
            classOf[i] = cls
            // 模板图标只消费 alpha 通道，RGB 一律置黑交由系统重新着色
            pixels[idx] = 0
            pixels[idx + 1] = 0
            pixels[idx + 2] = 0
            pixels[idx + 3] = cls == 1 ? 255 : 0
        }
        
        // 腹斑底边最小密封带：行号自视觉顶部向下递增，腿底基线 = 最大实体行。腹部镂空下方的
        // 底部空缺（原图投影被键控为背景所致）若全留空，镂空会一路开口到两腿之间并外露到
        // 边缘，与彩色原图「琥珀主体上的腹部」不符。取基线（脚底行）上实体的水平跨度，
        // 逐列从基线向上找到最近的实体/镂空边界（胯部或腹斑底边），仅在该边界之下补实极小
        // 一段密封带封住镂空即止——其下腿间全部留空，两腿完全分开。
        let minVisibleAlpha: UInt8 = 24
        var baseLine = -1
        for y in 0..<sampleSize {
            for x in 0..<sampleSize where pixels[(y * sampleSize + x) * 4 + 3] > minVisibleAlpha {
                baseLine = max(baseLine, y)
            }
        }
        guard baseLine >= 0 else { return nil }
        let sealHeight = max(1, Int(CGFloat(sampleSize) * STATUS_ICON_BELLY_SEAL_RATIO))
        var baselineFirst = -1, baselineLast = -1
        for x in 0..<sampleSize where pixels[(baseLine * sampleSize + x) * 4 + 3] > minVisibleAlpha {
            if baselineFirst == -1 { baselineFirst = x }
            baselineLast = x
        }
        if baselineFirst >= 0 && baselineLast > baselineFirst {
            for x in (baselineFirst + 1)..<baselineLast
                where pixels[(baseLine * sampleSize + x) * 4 + 3] <= minVisibleAlpha {
                // 自基线向上找最近的实体/镂空边界（胯部或腹斑底边），密封带只补该边界之下数行
                var boundary = baseLine
                var y = baseLine
                while y >= 0 {
                    let cls = classOf[y * sampleSize + x]
                    if cls == 1 || cls == 2 { boundary = y; break }
                    y -= 1
                }
                let sealBottom = boundary + sealHeight
                if sealBottom <= sampleSize - 1 {
                    var fy = boundary + 1
                    while fy <= sealBottom {
                        pixels[(fy * sampleSize + x) * 4 + 3] = 255
                        fy += 1
                    }
                }
            }
        }
        
        guard let maskCG = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage() else {
            return nil
        }
        
        // 求主体的包围盒，剔除原图留白——徽标因此占满状态项画幅而不再偏小
        var minX = sampleSize, maxX = -1, minY = sampleSize, maxY = -1
        for y in 0..<sampleSize {
            for x in 0..<sampleSize where pixels[(y * sampleSize + x) * 4 + 3] > minVisibleAlpha {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let marginX = max(1, Int(CGFloat(maxX - minX + 1) * STATUS_ICON_CROP_MARGIN))
        let marginY = max(1, Int(CGFloat(maxY - minY + 1) * STATUS_ICON_CROP_MARGIN))
        let cropRect = CGRect(
            x: max(0, minX - marginX),
            y: max(0, minY - marginY),
            width: min(sampleSize, maxX + marginX + 1) - max(0, minX - marginX),
            height: min(sampleSize, maxY + marginY + 1) - max(0, minY - marginY)
        ).integral
        guard let cropped = maskCG.cropping(to: cropRect) else { return nil }
        
        // 裁剪后的主体拉升铺满最终像素密度：插值让剪影边缘恢复平滑抗锯齿
        var finalPixels = [UInt8](repeating: 0, count: finalSize * finalSize * 4)
        guard let finalCtx = CGContext(
            data: &finalPixels,
            width: finalSize,
            height: finalSize,
            bitsPerComponent: 8,
            bytesPerRow: finalSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        finalCtx.interpolationQuality = .high
        finalCtx.draw(cropped, in: CGRect(x: 0, y: 0, width: finalSize, height: finalSize))
        guard let finalCG = finalCtx.makeImage() else { return nil }
        
        let image = NSImage(cgImage: finalCG, size: NSSize(width: STATUS_ICON_POINT_SIZE, height: STATUS_ICON_POINT_SIZE))
        image.isTemplate = true
        return image
    }
    
    /// 异常回落：岛内旗帜视图的同源全彩渲染（Logo 缺失时视图内部自有资源回落，观感依旧闭环）
    private static func coloredFallback() -> NSImage? {
        let renderer = ImageRenderer(content: CanopyLogoView(
            size: STATUS_ICON_POINT_SIZE,
            cornerRadius: FluidTheme.Chrome.FACE_COMPACT_LOGO_CORNER_RADIUS
        ))
        renderer.proposedSize = ProposedViewSize(width: STATUS_ICON_POINT_SIZE, height: STATUS_ICON_POINT_SIZE)
        return renderer.nsImage
    }
}