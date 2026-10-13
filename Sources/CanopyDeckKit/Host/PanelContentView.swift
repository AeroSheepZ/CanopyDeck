import AppKit
import SwiftUI
import WebKit

/// 插件面板的内容。列表、图片或网页。哪个外壳打开，就画在哪个外壳自己的窗口里。
public struct PanelContentView: View {
    var kernel: Kernel
    let panelID: String
    /// 为真时网页撑满容器。岛内嵌时用固定高度，避免把主槽无限撑开。
    var fillsContainer: Bool

    public init(kernel: Kernel = .shared, panelID: String, fillsContainer: Bool = false) {
        self.kernel = kernel
        self.panelID = panelID
        self.fillsContainer = fillsContainer
    }

    public var body: some View {
        let _ = kernel.resultGeneration
        if let panel = kernel.panels.first(where: { $0.id == panelID }) {
            panelBody(panel)
        } else {
            Text("没有这块面板")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
        }
    }

    @ViewBuilder
    private func panelBody(_ panel: PanelContribution) -> some View {
        if let pageURL = panel.pageURL, let url = URL(string: pageURL) {
            PanelWebView(url: url)
                .frame(maxWidth: .infinity, maxHeight: fillsContainer ? .infinity : nil)
                .frame(height: fillsContainer ? nil : FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT / 2)
        } else {
            let items = kernel.items(for: panel.id)
            if items.isEmpty {
                Text("没有条目")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
            } else {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                    if panel.itemCommandID != nil {
                        Text("点按一条即可用")
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                    }
                    ForEach(items) { item in
                        if let commandID = panel.itemCommandID {
                            Button {
                                Task { await kernel.performCommand(commandID, paths: [item.id]) }
                            } label: {
                                ResultItemRow(item: item)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            ResultItemRow(item: item)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}

public struct ResultItemRow: View {
    let item: ResultItem

    public init(item: ResultItem) {
        self.item = item
    }

    public var body: some View {
        HStack(alignment: .top, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            if let path = item.imagePath, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: FluidTheme.Dimension.LAUNCHER_CARD_MAX_HEIGHT)
            }
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text(item.title)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !item.subtitle.isEmpty, item.subtitle != item.title {
                    Text(item.subtitle)
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        .lineLimit(2)
                }
            }
        }
    }
}

private struct PanelWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        WKWebView()
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard view.url != url else { return }
        view.load(URLRequest(url: url))
    }
}
