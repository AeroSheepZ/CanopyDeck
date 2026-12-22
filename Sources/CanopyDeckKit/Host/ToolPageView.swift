import SwiftUI

/// 一个工具的页：状态、命令、列表或网页、暂存架。
public struct ToolPageView: View {
    var kernel: Kernel
    var ownerID: String
    var showsTitle: Bool

    public init(kernel: Kernel = .shared, ownerID: String, showsTitle: Bool = true) {
        self.kernel = kernel
        self.ownerID = ownerID
        self.showsTitle = showsTitle
    }

    public var body: some View {
        DeckContentView(kernel: kernel, pinnedOwnerID: ownerID, showsTitle: showsTitle)
    }
}
