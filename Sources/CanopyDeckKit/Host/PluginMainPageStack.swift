import Foundation
import CanopyPluginSPI

/// 主槽返回栈。带快照且属主就是当前页时写回；属主不同或只有说明时压入新页。
struct PluginMainPageStack {
    private(set) var pages: [PluginContent] = []
    /// 栈顶那一页是哪个插件产出的。回到根页后清空。
    private(set) var ownerID: String?

    var isPresentingPushedPage: Bool { !pages.isEmpty }

    var top: PluginContent? { pages.last }

    mutating func pop() {
        guard !pages.isEmpty else { return }
        pages.removeLast()
        if pages.isEmpty {
            ownerID = nil
        }
    }

    mutating func clear() {
        pages.removeAll()
        ownerID = nil
    }

    /// 根页写回时返回那份快照，调用方负责 `applySnapshot`。结果已经进栈时返回 nil。
    mutating func receive(
        result: PluginCommandResult,
        pluginID: String?,
        activePluginID: String?
    ) -> PluginSnapshot? {
        let visibleOwnerID = isPresentingPushedPage ? ownerID : activePluginID
        let sameOwner = pluginID == nil || pluginID == visibleOwnerID
        if let snapshot = result.snapshot, sameOwner {
            if isPresentingPushedPage {
                pages[pages.count - 1] = Self.page(from: result)
                if let pluginID {
                    ownerID = pluginID
                }
                return nil
            }
            return snapshot
        }
        guard result.snapshot != nil || result.message != nil else { return nil }
        pages.append(Self.page(from: result))
        ownerID = pluginID ?? visibleOwnerID
        return nil
    }

    private static func page(from result: PluginCommandResult) -> PluginContent {
        if let snapshot = result.snapshot {
            if let message = result.message {
                return .stack([
                    .text(message, style: PluginTextStyle(fontScale: .small, isSecondary: true)),
                    snapshot.mainContent
                ], spacing: .regular)
            }
            return snapshot.mainContent
        }
        return .text(result.message ?? "", style: PluginTextStyle())
    }
}
