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
    /// 甲板正开着。开着时提示只画在页面上，紧凑胶囊和屏幕底部那一行都让开。
    public var deckVisible = false {
        didSet {
            if oldValue != deckVisible {
                onPresentationChange?()
            }
        }
    }
    /// 队列或甲板开合变了。菜单栏外壳用来显隐屏幕底部那一行。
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

/// 谁来画提示卡片。刘海开着且有物理刘海屏时由刘海画，否则由菜单栏画。两个外壳都关着时不画。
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
        for status in kernel.statuses where status.alertOnly {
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

/// 当前要画的提示。只含还没到点的条目，没有从登记表摊开的常驻预览。
@MainActor
public enum ShellMessageList {
    static func current(kernel _: Kernel) -> [ShellMessage] {
        Array(MessageCenter.shared.prompts.prefix(FluidTheme.Dimension.MESSAGE_MAX_COUNT))
    }

}

/// 已经打开的页面上方的提示。短内容收拢，超过高度上限后在这一块里面滚动。
public struct MessageCardStack: View {
    var kernel: Kernel

    public init(kernel: Kernel = .shared) {
        self.kernel = kernel
    }

    public var body: some View {
        let messages = ShellMessageList.current(kernel: kernel)
        if messages.isEmpty {
            EmptyView()
        } else {
            ViewThatFits(in: .vertical) {
                stack(messages)
                ScrollView(.vertical) {
                    stack(messages)
                }
                .frame(height: FluidTheme.Dimension.MESSAGE_MAX_HEIGHT)
            }
            .frame(maxWidth: .infinity, maxHeight: FluidTheme.Dimension.MESSAGE_MAX_HEIGHT, alignment: .top)
            .background(Color.white.opacity(FluidTheme.Chrome.FACE_CARD_BACKGROUND_OPACITY))
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Chrome.FACE_CARD_CORNER_RADIUS, style: .continuous))
        }
    }

    private func stack(_ messages: [ShellMessage]) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                if index > 0 {
                    Divider().overlay(Color.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                }
                MessageCard(message: message)
            }
        }
        .padding(FluidTheme.Panel.CARD_PADDING)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MessageCard: View {
    let message: ShellMessage

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                Image(systemName: message.systemImage)
                    .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                Text(message.title)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                    .lineLimit(1)
            }
            if !message.body.isEmpty {
                Text(message.body)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let path = message.imagePath, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: FluidTheme.Dimension.MESSAGE_MAX_HEIGHT, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
            }
            ForEach(message.items) { item in
                ResultItemRow(item: item)
            }
        }
    }
}

/// 紧凑刘海要不要把胶囊撑开。放得下右耳翼就只画耳翼，放不下就只画主槽位。展开页和甲板开着时不撑。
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
        guard isAwakened, !isExpanded, !MessageCenter.shared.deckVisible,
              let message = MessageCenter.shared.prompts.first else {
            return Input(shows: false, showsOnWing: false, trailingSpan: 0, extraHeight: 0, message: nil)
        }
        let inline = message.imagePath == nil && message.items.isEmpty && !message.body.contains("\n")
        let lineWidth = MessageMeasure.inlineWidth(message)
        let maxWing = IslandLayoutEngine.maxPromptWingContentWidth(geometry: geometry)
        if inline && lineWidth <= maxWing {
            let span = IslandLayoutEngine.promptTrailingSpan(
                geometry: geometry,
                showsLeadingWingContent: showsLeadingWingContent,
                showsTrailingWingContent: showsTrailingWingContent,
                contentWidth: lineWidth,
                fillsCapsule: false
            )
            return Input(shows: true, showsOnWing: true, trailingSpan: span, extraHeight: 0, message: message)
        }
        let span = IslandLayoutEngine.promptTrailingSpan(
            geometry: geometry,
            showsLeadingWingContent: showsLeadingWingContent,
            showsTrailingWingContent: showsTrailingWingContent,
            contentWidth: MessageMeasure.blockWidth(message),
            fillsCapsule: true
        )
        let leadingSpan = showsLeadingWingContent ? FluidTheme.Dimension.EAR_WING_SPAN : 0
        let capsuleWidth = geometry.physicalNotchRect.width + leadingSpan + span
        let innerWidth = max(1, capsuleWidth - FluidTheme.Dimension.EXPANDED_HORIZONTAL_PADDING * 2)
        return Input(
            shows: true,
            showsOnWing: false,
            trailingSpan: span,
            extraHeight: MessageMeasure.mainSlotHeight(message, contentWidth: innerWidth),
            message: message
        )
    }
}

/// 提示内容的宽度和高度。耳翼、主槽位和屏幕底部那一行共用这一处量法。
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

    static func blockWidth(_ message: ShellMessage) -> CGFloat {
        let spacing = FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING
        var width = symbolWidth(message.systemImage)
        width += spacing + textWidth(message.title, size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold)
        for line in message.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            width = max(width, textWidth(String(line), size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .regular))
        }
        if let path = message.imagePath, let image = NSImage(contentsOfFile: path) {
            width = max(width, image.size.width)
        }
        for item in message.items {
            var row = textWidth(item.title, size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .regular)
            if !item.subtitle.isEmpty {
                row = max(row, textWidth(item.subtitle, size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .regular))
            }
            if item.imagePath != nil {
                row += FluidTheme.Panel.LIST_THUMB_SIZE + FluidTheme.Panel.CARD_ROW_SPACING
            }
            width = max(width, row)
        }
        return width.rounded(.up)
    }

    /// 主槽位需要的高度，含刘海下方的间距和底部留白。布局再把它和状态栏高度一起钳到上限。
    static func mainSlotHeight(_ message: ShellMessage, contentWidth: CGFloat) -> CGFloat {
        var height = FluidTheme.Dimension.NOTCH_CONTENT_SPACING + FluidTheme.Dimension.EXPANDED_BOTTOM_PADDING
        height += FluidTheme.Panel.ROW_HINT_FONT_SIZE + FluidTheme.Panel.ROW_LABEL_SUB_SPACING
        let lines = lineCount(message.body, width: contentWidth, size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .regular)
        if lines > 0 {
            height += CGFloat(lines) * (FluidTheme.Panel.ROW_LABEL_FONT_SIZE + FluidTheme.Panel.ROW_LABEL_SUB_SPACING)
        }
        if let path = message.imagePath, let image = NSImage(contentsOfFile: path), image.size.width > 0 {
            let fitted = min(image.size.width, contentWidth)
            height += image.size.height * (fitted / image.size.width)
        }
        for item in message.items {
            let row = item.imagePath == nil
                ? FluidTheme.Panel.ROW_LABEL_FONT_SIZE
                    + (item.subtitle.isEmpty ? 0 : FluidTheme.Panel.ROW_HINT_FONT_SIZE + FluidTheme.Panel.ROW_LABEL_SUB_SPACING)
                : FluidTheme.Panel.LIST_THUMB_SIZE
            height += row + FluidTheme.Panel.ROW_LABEL_SUB_SPACING
        }
        let minimum = FluidTheme.Dimension.NOTCH_CONTENT_SPACING
            + FluidTheme.Dimension.EXPANDED_BOTTOM_PADDING
            + FluidTheme.Panel.ROW_HINT_FONT_SIZE
        return min(max(height, minimum), FluidTheme.Dimension.MESSAGE_MAX_HEIGHT)
    }

    private static func lineCount(_ text: String, width: CGFloat, size: CGFloat, weight: NSFont.Weight) -> Int {
        guard !text.isEmpty, width > 0 else { return 0 }
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).reduce(0) { count, line in
            let lineWidth = (String(line) as NSString).size(withAttributes: [.font: font]).width
            return count + max(1, Int(ceil(lineWidth / width)))
        }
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
                .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
            Text(message.title)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .layoutPriority(1)
            if !message.body.isEmpty {
                Text(message.body)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                    .lineLimit(1)
            }
        }
    }
}

/// 紧凑胶囊向下长出来的那一块。正文、图和条目都在岛体里面滚。
struct SneakPromptDetail: View {
    let message: ShellMessage

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                HStack(spacing: FluidTheme.Chrome.PLUGIN_ICON_NAME_SPACING) {
                    Image(systemName: message.systemImage)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                    Text(message.title)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if !message.body.isEmpty {
                    Text(message.body)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                        .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let path = message.imagePath, let image = NSImage(contentsOfFile: path) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
                }
                ForEach(message.items) { item in
                    ResultItemRow(item: item)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
                    .foregroundStyle(message.isFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                Text(message.title)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                    .lineLimit(1)
                if !message.body.isEmpty {
                    Text(message.body)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, FluidTheme.Panel.CARD_PADDING)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FluidTheme.ColorPalette.BACKGROUND)
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.CornerRadius.EXTENDED_BOTTOM, style: .continuous))
        }
    }
}
