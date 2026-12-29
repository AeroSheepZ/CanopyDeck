import AppKit
import Observation
import SwiftUI

/// 一条提示。操作结果和刚发生变化的内容进入同一条队列，到点消失。
struct ShellMessage: Identifiable, Equatable {
    var id: String
    var title: String
    var body: String
    var systemImage: String
    var isFailure: Bool
    var imagePath: String?
    var items: [ResultItem]
}

/// 提示的停留队列。菜单栏面板打开时不重复弹底部提示。
@MainActor
@Observable
public final class MessageCenter {
    public static let shared = MessageCenter()

    private(set) var prompts: [ShellMessage] = []
    /// 菜单栏面板是否正在显示。打开时不另画底部一行提示。
    public var popoverVisible = false {
        didSet {
            if oldValue != popoverVisible {
                onPresentationChange?()
            }
        }
    }
    /// 队列或面板开合变了。菜单栏外壳据此显隐底部轻提示。
    public var onPresentationChange: (() -> Void)?
    public var hasPrompts: Bool { !prompts.isEmpty }

    private var generation: [String: Int] = [:]

    /// 屏幕底部一行的宽度。按当前这条提示的内容来，不超过传入的上限。
    public func hudWidth(maxWidth: CGFloat) -> CGFloat {
        guard let message = prompts.first else { return 0 }
        let content = MessageMeasure.hudLineWidth(message)
        let padded = content + FluidTheme.Panel.CARD_PADDING * 2
        return min(max(padded, 0), maxWidth)
    }

    func presentPrompt(
        title: String,
        body: String,
        systemImage: String,
        isFailure: Bool,
        imagePath: String? = nil,
        items: [ResultItem]
    ) {
        let id = UUID().uuidString
        prompts.insert(
            ShellMessage(
                id: id,
                title: title,
                body: body,
                systemImage: systemImage,
                isFailure: isFailure,
                imagePath: imagePath,
                items: items
            ),
            at: 0
        )
        if prompts.count > FluidTheme.Dimension.MESSAGE_MAX_COUNT {
            prompts.removeLast(prompts.count - FluidTheme.Dimension.MESSAGE_MAX_COUNT)
        }
        let token = (generation[id] ?? 0) + 1
        generation[id] = token
        onPresentationChange?()
        let duration = FluidTheme.Timing.TOAST_DISPLAY_DURATION
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard self.generation[id] == token else { return }
            self.prompts.removeAll { $0.id == id }
            self.generation[id] = nil
            self.onPresentationChange?()
        }
    }
}

/// 提示队列入口。记录命令结果并观察只提醒的状态。
@MainActor
public enum ShellMessageRoute {
    /// 把一次命令的结果放进队列。条目和图标用这一次结果自己的，不沿用上一条。
    public static func record(kernel: Kernel, title: String, message: String, isFailure: Bool) {
        let items = kernel.lastResultItems
        guard !message.isEmpty || !items.isEmpty else { return }
        MessageCenter.shared.presentPrompt(
            title: title,
            body: message,
            systemImage: kernel.lastResultSystemImage,
            isFailure: isFailure,
            items: items
        )
    }

    /// 开始观察只提醒的状态。启动时已有的内容只记账，不弹提示。
    public static func install(kernel: Kernel) {
        guard !installed else { return }
        installed = true
        absorb(kernel)
        observe(kernel)
    }

    private static var installed = false
    private static var seenAlertOnly: [String: String] = [:]

    private static func observe(_ kernel: Kernel) {
        withObservationTracking {
            _ = kernel.statuses
        } onChange: {
            Task { @MainActor in
                absorb(kernel)
                observe(kernel)
            }
        }
    }

    private static func absorb(_ kernel: Kernel) {
        var live: Set<String> = []
        for status in kernel.statuses where StatusRole.isPrompt(status) {
            live.insert(status.id)
            let token = "\(status.imagePath ?? "")\n\(status.detail)"
            let previous = seenAlertOnly[status.id]
            seenAlertOnly[status.id] = token
            guard let previous, previous != token, status.level.raisesAlert else { continue }
            let body = status.detail.isEmpty ? status.indicator : status.detail
            guard !body.isEmpty || status.imagePath != nil else { continue }
            MessageCenter.shared.presentPrompt(
                title: status.text,
                body: body == status.text ? "" : body,
                systemImage: status.systemImage,
                isFailure: status.level.usesAccent,
                imagePath: status.imagePath,
                items: []
            )
        }
        seenAlertOnly = seenAlertOnly.filter { live.contains($0.key) }
    }
}

enum MessageMeasure {
    static func inlineWidth(_ message: ShellMessage) -> CGFloat {
        let spacing = FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING
        var width = symbolWidth(message.systemImage)
        width += spacing + textWidth(message.title, size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold)
        if !message.body.isEmpty {
            width += spacing + textWidth(message.body, size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .regular)
        }
        return width.rounded(.up)
    }

    static func hudLineWidth(_ message: ShellMessage) -> CGFloat {
        var line = message
        line.body = message.body.replacingOccurrences(of: "\n", with: " ")
        return inlineWidth(line)
    }

    private static func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func symbolWidth(_ name: String) -> CGFloat {
        let size = FluidTheme.Panel.ROW_HINT_FONT_SIZE
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        return image?.size.width ?? size
    }
}

/// 菜单栏面板未打开时，在屏幕底部正中短暂显示一行轻提示。
public struct MessageHUDView: View {
    public init() {}

    public var body: some View {
        if let message = MessageCenter.shared.prompts.first {
            let shape = Capsule()
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: message.systemImage)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT_STRONG : FluidTheme.ColorPalette.RUNNING_STRONG)
                Text(message.title)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .lineLimit(1)
                if !message.body.isEmpty {
                    Text(message.body.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                        .lineLimit(1)
                        .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                }
            }
            .foregroundStyle(FluidTheme.Ink.primary)
            .padding(.horizontal, FluidTheme.Panel.CARD_PADDING + 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    shape.fill(FluidTheme.Surface.card)
                    PaperGrainOverlay().clipShape(shape)
                }
            }
            .overlay { shape.strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1) }
            .clipShape(shape)
        }
    }
}
