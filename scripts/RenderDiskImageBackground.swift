import AppKit
import Foundation

/// 磁盘映像窗口的底图。窗口里只有应用本身，打开后由应用自己安装。
/// 这个文件单独编译，引不到 `FluidTheme`。
/// 底色、琥珀、主字和辅字与 `ColorPalette.HARDWARE_VOID`、`ColorPalette.ACCENT`、
/// `FluidTheme.Ink.primary`、`FluidTheme.Ink.secondary` 同一套（映像底用恒黑）。
/// 点尺寸等于访达内容区。像素按 `PIXEL_SCALE` 放大，点尺寸仍是内容区，文字在视网膜屏上才清晰。
enum DiskImageArtwork {
    static let PIXEL_SCALE: CGFloat = 2
    // 与 FluidTheme.ColorPalette.HARDWARE_VOID（Color.black）同值；本脚本引不到 Kit。
    static let BACKGROUND_RED: CGFloat = 0
    static let BACKGROUND_GREEN: CGFloat = 0
    static let BACKGROUND_BLUE: CGFloat = 0
    static let ACCENT_RED: CGFloat = 0.95
    static let ACCENT_GREEN: CGFloat = 0.65
    static let ACCENT_BLUE: CGFloat = 0.2
    static let TITLE_ALPHA: CGFloat = 0.9
    static let CAPTION_ALPHA: CGFloat = 0.6

    static let TEXT_LEFT: CGFloat = 48
    static let TITLE_SIZE: CGFloat = 26
    static let CAPTION_SIZE: CGFloat = 14
    static let TITLE_CAPTION_GAP: CGFloat = 10
    static let CAPTION_LINE_GAP: CGFloat = 4
    /// 说明块右沿到箭头起点。再近会贴住字形。
    static let TEXT_ARROW_GAP: CGFloat = 28
    /// 箭头尖到图标外沿。尖钻进图标会像被图标吃掉。
    static let ARROW_ICON_GAP: CGFloat = 28
    static let ARROW_STROKE: CGFloat = 3
    static let ARROW_HEAD_LENGTH: CGFloat = 14
    static let ARROW_HEAD_HALF_WIDTH: CGFloat = 8

    static let TITLE = "双击安装"
    static let CAPTION_LINES = ["装进应用程序", "并收走这份安装包"]
}

let arguments = CommandLine.arguments
guard arguments.count == 7,
      let width = Double(arguments[2]),
      let height = Double(arguments[3]),
      let iconX = Double(arguments[4]),
      let iconY = Double(arguments[5]),
      let iconSize = Double(arguments[6]),
      width > 0, height > 0, iconSize > 0 else {
    fputs("用法: render-disk-image-background <png> <宽> <高> <图标中心x> <图标中心y> <图标边长>\n", stderr)
    exit(1)
}

let output = URL(fileURLWithPath: arguments[1])
let pixelsWide = Int((width * DiskImageArtwork.PIXEL_SCALE).rounded())
let pixelsHigh = Int((height * DiskImageArtwork.PIXEL_SCALE).rounded())
guard pixelsWide > 0, pixelsHigh > 0,
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelsWide,
        pixelsHigh: pixelsHigh,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      ) else {
    fputs("无法建立磁盘映像底图\n", stderr)
    exit(1)
}
bitmap.size = NSSize(width: width, height: height)

guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fputs("无法画出磁盘映像底图\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context

NSColor(
    srgbRed: DiskImageArtwork.BACKGROUND_RED,
    green: DiskImageArtwork.BACKGROUND_GREEN,
    blue: DiskImageArtwork.BACKGROUND_BLUE,
    alpha: 1
).setFill()
NSRect(origin: .zero, size: bitmap.size).fill()

let titleFont = NSFont.systemFont(ofSize: DiskImageArtwork.TITLE_SIZE, weight: .medium)
let captionFont = NSFont.systemFont(ofSize: DiskImageArtwork.CAPTION_SIZE, weight: .medium)
let titleAttributes: [NSAttributedString.Key: Any] = [
    .font: titleFont,
    .foregroundColor: NSColor.white.withAlphaComponent(DiskImageArtwork.TITLE_ALPHA)
]
let captionAttributes: [NSAttributedString.Key: Any] = [
    .font: captionFont,
    .foregroundColor: NSColor.white.withAlphaComponent(DiskImageArtwork.CAPTION_ALPHA)
]

let title = DiskImageArtwork.TITLE as NSString
let titleSize = title.size(withAttributes: titleAttributes)
let captions = DiskImageArtwork.CAPTION_LINES.map { $0 as NSString }
let captionSizes = captions.map { $0.size(withAttributes: captionAttributes) }
let textWidth = max(titleSize.width, captionSizes.map(\.width).max() ?? 0)

/// 访达图标位置的 y 从内容区上沿往下量。底图原点在左下。
func imagePoint(x: CGFloat, yFromTop: CGFloat) -> NSPoint {
    NSPoint(x: x, y: height - yFromTop)
}

let iconCenter = imagePoint(x: iconX, yFromTop: iconY)
let titleBottom = iconCenter.y - titleSize.height / 2
title.draw(
    in: NSRect(x: DiskImageArtwork.TEXT_LEFT, y: titleBottom, width: titleSize.width, height: titleSize.height),
    withAttributes: titleAttributes
)
var cursorY = titleBottom - DiskImageArtwork.TITLE_CAPTION_GAP
for (index, caption) in captions.enumerated() {
    let size = captionSizes[index]
    cursorY -= size.height
    caption.draw(
        in: NSRect(x: DiskImageArtwork.TEXT_LEFT, y: cursorY, width: size.width, height: size.height),
        withAttributes: captionAttributes
    )
    cursorY -= DiskImageArtwork.CAPTION_LINE_GAP
}

let arrowStartX = DiskImageArtwork.TEXT_LEFT + textWidth + DiskImageArtwork.TEXT_ARROW_GAP
let arrowEndX = iconX - iconSize / 2 - DiskImageArtwork.ARROW_ICON_GAP
let headBaseX = arrowEndX - DiskImageArtwork.ARROW_HEAD_LENGTH
guard headBaseX > arrowStartX, cursorY > 0, titleBottom + titleSize.height < height else {
    fputs("引导画到了内容区外面\n", stderr)
    exit(1)
}

let accent = NSColor(
    srgbRed: DiskImageArtwork.ACCENT_RED,
    green: DiskImageArtwork.ACCENT_GREEN,
    blue: DiskImageArtwork.ACCENT_BLUE,
    alpha: 1
)
accent.setStroke()
accent.setFill()

let shaft = NSBezierPath()
shaft.lineWidth = DiskImageArtwork.ARROW_STROKE
shaft.lineCapStyle = .round
shaft.move(to: imagePoint(x: arrowStartX, yFromTop: iconY))
shaft.line(to: imagePoint(x: headBaseX, yFromTop: iconY))
shaft.stroke()

let head = NSBezierPath()
head.move(to: imagePoint(x: arrowEndX, yFromTop: iconY))
head.line(to: imagePoint(x: headBaseX, yFromTop: iconY - DiskImageArtwork.ARROW_HEAD_HALF_WIDTH))
head.line(to: imagePoint(x: headBaseX, yFromTop: iconY + DiskImageArtwork.ARROW_HEAD_HALF_WIDTH))
head.close()
head.fill()

NSGraphicsContext.restoreGraphicsState()

guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fputs("无法写出磁盘映像底图\n", stderr)
    exit(1)
}
do {
    try png.write(to: output)
} catch {
    fputs("无法写出磁盘映像底图\n", stderr)
    exit(1)
}
