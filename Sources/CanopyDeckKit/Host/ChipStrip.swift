import AppKit
import SwiftUI

/// 限宽的横向芯片条。滚轮和触控板照旧；按住拖过 `FluidTheme.Dimension.CHIP_STRIP_DRAG_SLOP` 才滚动。
/// 没拖过这段距离的按下仍交给芯片按钮。拖动时手势认下来，岛体的收起点击不会把这一下当成收起。
struct ChipStrip<Content: View>: View {
    private var content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ChipStripRepresentable(content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ChipContentWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ChipStripRepresentable<Content: View>: NSViewRepresentable {
    var content: Content

    func makeNSView(context: Context) -> ChipStripScrollView {
        let scroll = ChipStripScrollView()
        scroll.updateContent(measuredContent(scroll))
        return scroll
    }

    func updateNSView(_ scroll: ChipStripScrollView, context: Context) {
        scroll.updateContent(measuredContent(scroll))
    }

    /// 按芯片自己的宽度量，不跟视口走。视口更窄时才能滚到后面的芯片。
    private func measuredContent(_ scroll: ChipStripScrollView) -> AnyView {
        AnyView(
            content
                .fixedSize(horizontal: true, vertical: true)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ChipContentWidthKey.self, value: proxy.size.width)
                    }
                }
                .onPreferenceChange(ChipContentWidthKey.self) { [weak scroll] width in
                    scroll?.noteContentWidth(width)
                }
        )
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView scroll: ChipStripScrollView,
        context: Context
    ) -> CGSize? {
        let fitted = scroll.fittedContentSize()
        let width = proposal.width ?? fitted.width
        let height = fitted.height > 0 ? fitted.height : proposal.height ?? 0
        return CGSize(width: width, height: height)
    }
}

/// 按下先看移动距离。没超过阈值就把点击交给文档里的按钮；超过了才改剪裁原点。
private final class ChipStripPanRecognizer: NSPanGestureRecognizer {
    private var start: NSPoint?

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y
        guard hypot(dx, dy) >= FluidTheme.Dimension.CHIP_STRIP_DRAG_SLOP else { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        start = nil
    }

    /// 按钮自己的手势不能把滚动挤掉。一旦拖过阈值，反过来取消按钮那一下，避免松手又切了芯片。
    override func canBePrevented(by preventingGestureRecognizer: NSGestureRecognizer) -> Bool {
        false
    }

    override func canPrevent(_ preventedGestureRecognizer: NSGestureRecognizer) -> Bool {
        true
    }
}

private final class ChipStripScrollView: NSScrollView {
    private let host = NSHostingView(rootView: AnyView(EmptyView()))
    private var dragAnchor: CGFloat?
    /// 芯片排开后的固有宽度。视口更窄时，文档按这个宽度排，才能滚到后面。
    private var reportedContentWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        backgroundColor = .clear
        borderType = .noBorder
        hasHorizontalScroller = false
        hasVerticalScroller = false
        autohidesScrollers = true
        scrollerStyle = .overlay
        horizontalScrollElasticity = .allowed
        verticalScrollElasticity = .none
        automaticallyAdjustsContentInsets = false
        contentView.drawsBackground = false
        host.sizingOptions = .intrinsicContentSize
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = []
        documentView = host
        let pan = ChipStripPanRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delaysPrimaryMouseButtonEvents = true
        addGestureRecognizer(pan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
    }

    /// 第一下也要能滚、能点。这里不把窗口变成键窗。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 宽度跟视口走，不把芯片排开后的总宽报成自己的固有宽度，否则父视图会被撑开，裁掉之后也无滚动。
    override var intrinsicContentSize: NSSize {
        let height = fittedContentSize().height
        return NSSize(
            width: NSView.noIntrinsicMetric,
            height: height > 0 ? height : NSView.noIntrinsicMetric
        )
    }

    func updateContent(_ content: AnyView) {
        host.rootView = content
        layoutDocument()
    }

    func noteContentWidth(_ width: CGFloat) {
        guard width > 0, width != reportedContentWidth else { return }
        reportedContentWidth = width
        layoutDocument()
    }

    func fittedContentSize() -> NSSize {
        let size = host.intrinsicContentSize
        if size.width > 0, size.height > 0 { return size }
        return host.fittingSize
    }

    override func layout() {
        super.layout()
        layoutDocument()
    }

    private func layoutDocument() {
        let fitted = fittedContentSize()
        let contentWidth = reportedContentWidth > 0 ? reportedContentWidth : fitted.width
        guard contentWidth.isFinite, fitted.height.isFinite, contentWidth > 0, fitted.height > 0 else { return }
        let width = max(contentWidth, bounds.width)
        let height = max(fitted.height, bounds.height)
        let size = NSSize(width: width, height: height)
        if host.frame.size != size {
            host.setFrameSize(size)
        }
        clampOffset()
    }

    private func clampOffset() {
        let clip = contentView
        let maxOffset = max(0, host.frame.width - clip.bounds.width)
        let x = min(max(0, clip.bounds.origin.x), maxOffset)
        guard x != clip.bounds.origin.x else { return }
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
        reflectScrolledClipView(clip)
    }

    @objc private func handlePan(_ pan: NSPanGestureRecognizer) {
        switch pan.state {
        case .began:
            dragAnchor = contentView.bounds.origin.x
            scroll(by: pan.translation(in: self).x)
        case .changed:
            scroll(by: pan.translation(in: self).x)
        case .ended, .cancelled, .failed:
            dragAnchor = nil
        default:
            break
        }
    }

    private func scroll(by dx: CGFloat) {
        let clip = contentView
        let anchor = dragAnchor ?? clip.bounds.origin.x
        let maxOffset = max(0, host.frame.width - clip.bounds.width)
        let x = min(max(0, anchor - dx), maxOffset)
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
        reflectScrolledClipView(clip)
    }
}
