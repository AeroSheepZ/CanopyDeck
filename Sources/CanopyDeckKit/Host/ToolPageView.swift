import SwiftUI

/// 一个工具的页：状态、命令、列表或网页、暂存架。不画插件轨，也不画设置和退出。
public struct ToolPageView: View {
    var kernel: Kernel
    var ownerID: String

    public init(kernel: Kernel = .shared, ownerID: String) {
        self.kernel = kernel
        self.ownerID = ownerID
    }

    public var body: some View {
        DeckContentView(kernel: kernel, pinnedOwnerID: ownerID)
    }
}
