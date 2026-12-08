import AppKit
import Observation
import SwiftUI

/// 一条提示。操作结果和刚发生变化的内容都进同一条队列，到点消失。
struct ShellMessage: Identifiable, Equatable {
    var id: String
    var title: String
    var body: String
    var systemImage: String
    var isFailure: Bool
    var imagePath: String?
    var items: [ResultItem]
}

/// 提示的停留队列。每一条到点就拿走，没有常驻的一条。
@MainActor
@Observable
public final class MessageCenter {
    public static let shared = MessageCenter()

    private(set) var prompts: [ShellMessage] = []
    /// 甲板正开着。开着时紧凑胶囊和屏幕底部那一行都让开，页面上也不再加提示。
    public var deckVisible = false {
        didSet {
            if oldValue != deckVisible {
                onPresentationChange?()
            }
        }
    }
    /// 命令面板正开着。开着时不另画一行提示。
    public var paletteVisible = false {
        didSet {
            if oldValue != paletteVisible {
                onPresentationChange?()
            }
        }
    }
    /// 命令面板在屏幕上的框。没开时为 nil。岛用它把盖住的命中让出去。
    public var paletteFrame: NSRect?

    /// 甲板或命令面板开着时，紧凑胶囊和屏幕底部那一行都让开。
    public var hidesLoosePrompts: Bool { deckVisible || paletteVisible }
    /// 队列或面板开合变了。菜单栏外壳用来显隐屏幕底部那一行。
    public var onPresentationChange: (() -> Void)?
    public var hasPrompts: Bool { !prompts.isEmpty }

    private var generation: [String: Int] = [:]

    /// 刘海外壳启停后通知一次，好让另一面接上或让开。
    public func notePresentationChanged() {
        onPresentationChange?()
    }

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

/// 谁来画这一行提示。刘海开着且有物理刘海屏时由刘海画，否则由菜单栏画。两个外壳都关着时不画。
@MainActor
public enum ShellMessageRoute {
    public static func notchPresents(kernel: Kernel) -> Bool {
        kernel.isEnabled(ShellID.notch) && NotchShell.shared.hasNotchScreen
    }

    /// 把一次命令或拖放的结果放进队列。条目和图标用这一次结果自己的，不沿用上一条。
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

    /// 开始盯只提醒的状态。第一次见到的内容只记账，不弹卡片，避免启动时把已有记录摊开。之后内容变了才提示。
    public static func install(kernel: Kernel) {
        guard !installed else { return }
        installed = true
        absorb(kernel)
        observe(kernel)
    }

    private static var installed = false
    /// 已经见过的只提醒内容。用来区分「启动时就有」和「刚刚变了」。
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
        let showing = kernel.isEnabled(ShellID.notch) || kernel.isEnabled(ShellID.menuBar)
        var live: Set<String> = []
        for status in kernel.statuses where StatusRole.isPrompt(status) {
            live.insert(status.id)
            let token = "\(status.imagePath ?? "")\n\(status.detail)"
            let previous = seenAlertOnly[status.id]
            seenAlertOnly[status.id] = token
            guard showing, let previous, previous != token, status.level.raisesAlert else { continue }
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

/// 紧凑刘海把提示收成右耳翼一行。岛展开或命令面板开着时不撑胶囊。
@MainActor
enum MessageSneak {
    struct Input {
        var shows: Bool
        var showsOnWing: Bool
        var trailingSpan: CGFloat
        var extraHeight: CGFloat
        var message: ShellMessage?
    }

    static func input(
        isExpanded: Bool,
        isAwakened: Bool,
        geometry: NotchGeometry,
        showsLeadingWingContent: Bool,
        showsTrailingWingContent: Bool
    ) -> Input {
        guard isAwakened, !isExpanded, !MessageCenter.shared.hidesLoosePrompts,
              let message = MessageCenter.shared.prompts.first else {
            return Input(shows: false, showsOnWing: false, trailingSpan: 0, extraHeight: 0, message: nil)
        }
        var line = message
        line.body = message.body.replacingOccurrences(of: "\n", with: " ")
        let span = IslandLayoutEngine.promptTrailingSpan(
            geometry: geometry,
            showsLeadingWingContent: showsLeadingWingContent,
            showsTrailingWingContent: showsTrailingWingContent,
            contentWidth: MessageMeasure.inlineWidth(line),
            fillsCapsule: false
        )
        return Input(shows: true, showsOnWing: true, trailingSpan: span, extraHeight: 0, message: message)
    }
}

/// 提示这一行的宽度。右耳翼和屏幕底部那一行共用这一处量法。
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

/// 紧凑提示的整行。图标、名称和正文靠在右耳翼外侧，左耳翼继续留给指标。
struct SneakPromptWing: View {
    let message: ShellMessage

    var body: some View {
        HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
            Image(systemName: message.systemImage)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.primary)
            Text(message.title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                .foregroundStyle(FluidTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
                .layoutPriority(1)
            if !message.body.isEmpty {
                Text(message.body.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE)
            }
        }
    }
}

/// 没有刘海、甲板也没打开时，屏幕底部正中的一行。
public struct MessageHUDView: View {
    public init() {}

    public var body: some View {
        if let message = MessageCenter.shared.prompts.first {
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: message.systemImage)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : FluidTheme.Ink.primary)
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
            .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .workbenchBackdrop(
                .panel,
                in: RoundedRectangle(cornerRadius: FluidTheme.CornerRadius.EXTENDED_BOTTOM, style: .continuous)
            )
            // 与甲板相同：玻璃不写 alpha，不透明底留在后面，点击才不会穿到下层窗口。
            .background {
                RoundedRectangle(cornerRadius: FluidTheme.CornerRadius.EXTENDED_BOTTOM, style: .continuous)
                    .fill(FluidTheme.ColorPalette.BACKGROUND)
            }
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.CornerRadius.EXTENDED_BOTTOM, style: .continuous))
        }
    }
}
