import Foundation

/// 搜索用的一条命令。不带执行闭包，测试不用拉起工具进程。
public struct CommandSearchEntry: Equatable, Sendable {
    public var id: String
    public var ownerID: String
    public var ownerName: String
    public var title: String
    public var systemImage: String
    public var shortcut: String?
    public var showsPage: Bool
    public var listed: Bool

    public init(
        id: String,
        ownerID: String,
        ownerName: String,
        title: String,
        systemImage: String,
        shortcut: String?,
        showsPage: Bool,
        listed: Bool
    ) {
        self.id = id
        self.ownerID = ownerID
        self.ownerName = ownerName
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.showsPage = showsPage
        self.listed = listed
    }
}

/// 搜索结果。`showsPage` 为真时只打开工具，不执行。
public struct CommandSearchHit: Equatable, Identifiable, Sendable {
    public var id: String
    public var ownerID: String
    public var title: String
    public var ownerName: String
    public var systemImage: String
    public var shortcut: String?
    public var showsPage: Bool

    public init(
        id: String,
        ownerID: String,
        title: String,
        ownerName: String,
        systemImage: String,
        shortcut: String?,
        showsPage: Bool
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.ownerName = ownerName
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.showsPage = showsPage
    }
}

/// 有指标或面板、但没有一条会打开页面的已列出命令。搜索用工具名补一条只打开页面的结果，不另登记命令。
public struct StatusPagePlugin: Equatable, Sendable {
    public var id: String
    public var name: String
    public var isViewport: Bool
    public var isService: Bool
    public var enabled: Bool
    public var hasIndicator: Bool
    public var hasPanel: Bool
    public var symbol: String

    public init(
        id: String,
        name: String,
        isViewport: Bool,
        isService: Bool,
        enabled: Bool,
        hasIndicator: Bool,
        hasPanel: Bool,
        symbol: String
    ) {
        self.id = id
        self.name = name
        self.isViewport = isViewport
        self.isService = isService
        self.enabled = enabled
        self.hasIndicator = hasIndicator
        self.hasPanel = hasPanel
        self.symbol = symbol
    }
}

/// 已登记命令的搜索。只留 `listed` 的命令。先按插件顺序，再按标题。
public enum CommandSearch {
    public static func statusPageID(ownerID: String) -> String {
        ownerID + ".page"
    }

    public static func statusPageEntries(
        plugins: [StatusPagePlugin],
        commands: [CommandSearchEntry]
    ) -> [CommandSearchEntry] {
        let opened = Set(commands.filter { $0.listed && $0.showsPage }.map(\.ownerID))
        return plugins.compactMap { plugin in
            guard plugin.enabled, !plugin.isViewport, !plugin.isService else { return nil }
            guard plugin.hasIndicator || plugin.hasPanel else { return nil }
            guard !opened.contains(plugin.id) else { return nil }
            return CommandSearchEntry(
                id: statusPageID(ownerID: plugin.id),
                ownerID: plugin.id,
                ownerName: plugin.name,
                title: plugin.name,
                systemImage: plugin.symbol,
                shortcut: nil,
                showsPage: true,
                listed: true
            )
        }
    }

    public static func hits(
        entries: [CommandSearchEntry],
        pluginOrder: [String],
        query: String
    ) -> [CommandSearchHit] {
        let listed = entries.filter(\.listed)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched: [CommandSearchEntry]
        if needle.isEmpty {
            matched = listed
        } else {
            let folded = needle.lowercased()
            matched = listed.filter {
                $0.title.lowercased().contains(folded) || $0.ownerName.lowercased().contains(folded)
            }
        }
        let orderIndex = Dictionary(uniqueKeysWithValues: pluginOrder.enumerated().map { ($1, $0) })
        let sorted = matched.enumerated().sorted { lhs, rhs in
            let leftOrder = orderIndex[lhs.element.ownerID] ?? Int.max
            let rightOrder = orderIndex[rhs.element.ownerID] ?? Int.max
            if leftOrder != rightOrder { return leftOrder < rightOrder }
            let titleOrder = lhs.element.title.localizedStandardCompare(rhs.element.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.offset < rhs.offset
        }
        return sorted.map { _, entry in
            CommandSearchHit(
                id: entry.id,
                ownerID: entry.ownerID,
                title: entry.title,
                ownerName: entry.ownerName,
                systemImage: entry.systemImage,
                shortcut: entry.shortcut,
                showsPage: entry.showsPage
            )
        }
    }
}
