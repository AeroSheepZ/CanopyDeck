import Testing
@testable import CanopyDeckKit

@Suite("命令搜索")
struct CommandSearchTests {
    private func entry(
        id: String,
        ownerID: String,
        ownerName: String,
        title: String,
        showsPage: Bool = false,
        listed: Bool = true
    ) -> CommandSearchEntry {
        CommandSearchEntry(
            id: id,
            ownerID: ownerID,
            ownerName: ownerName,
            title: title,
            systemImage: "circle",
            shortcut: nil,
            showsPage: showsPage,
            listed: listed
        )
    }

    @Test("未列出的命令不进搜索，空查询按插件顺序再按标题")
    func listsOrderedCommands() {
        let hits = CommandSearch.hits(
            entries: [
                entry(id: "b.zeta", ownerID: "b", ownerName: "Bee", title: "Zeta"),
                entry(id: "a.beta", ownerID: "a", ownerName: "Aye", title: "Beta"),
                entry(id: "a.alpha", ownerID: "a", ownerName: "Aye", title: "Alpha"),
                entry(id: "hidden", ownerID: "a", ownerName: "Aye", title: "Hidden", listed: false),
                entry(id: "c.mid", ownerID: "c", ownerName: "Cee", title: "Mid")
            ],
            pluginOrder: ["b", "a"],
            query: "   "
        )
        #expect(hits.map(\.id) == ["b.zeta", "a.alpha", "a.beta", "c.mid"])
    }

    @Test("查询匹配标题或工具名，并保留是否只打开页面")
    func filtersAndKeepsShowsPage() {
        let hits = CommandSearch.hits(
            entries: [
                entry(id: "clip", ownerID: "clip", ownerName: "Clipboard", title: "History", showsPage: true),
                entry(id: "term", ownerID: "term", ownerName: "Terminal", title: "Open")
            ],
            pluginOrder: [],
            query: "clip"
        )
        #expect(hits.map(\.id) == ["clip"])
        #expect(hits.first?.showsPage == true)

        let byTitle = CommandSearch.hits(
            entries: [
                entry(id: "clip", ownerID: "clip", ownerName: "Clipboard", title: "History", showsPage: true),
                entry(id: "term", ownerID: "term", ownerName: "Terminal", title: "Open")
            ],
            pluginOrder: [],
            query: "OPEN"
        )
        #expect(byTitle.map(\.id) == ["term"])
        #expect(byTitle.first?.showsPage == false)
    }

    @Test("只有指标、没有打开页面的命令时，搜索用工具名打开这一页")
    func addsStatusPageWhenNothingOpensIt() {
        let pulse = StatusPagePlugin(
            id: "syspulse",
            name: "系统监控",
            isViewport: false,
            isService: false,
            enabled: true,
            hasIndicator: true,
            hasPanel: false,
            symbol: "cpu"
        )
        let clipboard = StatusPagePlugin(
            id: "clip",
            name: "剪贴板",
            isViewport: false,
            isService: false,
            enabled: true,
            hasIndicator: true,
            hasPanel: false,
            symbol: "doc.on.clipboard"
        )
        let commands = [
            entry(id: "clip.history", ownerID: "clip", ownerName: "剪贴板", title: "剪贴板历史", showsPage: true)
        ]
        let hits = CommandSearch.hits(
            entries: commands + CommandSearch.statusPageEntries(plugins: [pulse, clipboard], commands: commands),
            pluginOrder: ["clip", "syspulse"],
            query: ""
        )
        #expect(hits.map(\.id) == ["clip.history", "syspulse.page"])
        #expect(hits.first { $0.id == "syspulse.page" }?.showsPage == true)
        #expect(hits.first { $0.id == "syspulse.page" }?.title == "系统监控")
    }

    @Test("视窗、服务、停用，以及既没有指标也没有面板，不补页；未列出的打开命令仍要补")
    func skipsStatusPageWhenUnavailable() {
        let commands = [
            entry(id: "hidden.page", ownerID: "hidden", ownerName: "Hidden", title: "Page", showsPage: true, listed: false)
        ]
        let plugins = [
            StatusPagePlugin(id: "notch", name: "刘海", isViewport: true, isService: false, enabled: true, hasIndicator: true, hasPanel: false, symbol: "circle"),
            StatusPagePlugin(id: "finder", name: "访达", isViewport: false, isService: true, enabled: true, hasIndicator: true, hasPanel: false, symbol: "circle"),
            StatusPagePlugin(id: "off", name: "停用", isViewport: false, isService: false, enabled: false, hasIndicator: true, hasPanel: true, symbol: "circle"),
            StatusPagePlugin(id: "bare", name: "无指标", isViewport: false, isService: false, enabled: true, hasIndicator: false, hasPanel: false, symbol: ""),
            StatusPagePlugin(id: "hidden", name: "未列出", isViewport: false, isService: false, enabled: true, hasIndicator: true, hasPanel: false, symbol: "gauge")
        ]
        let added = CommandSearch.statusPageEntries(plugins: plugins, commands: commands)
        #expect(added.map(\.id) == ["hidden.page"])
        #expect(added.first?.showsPage == true)
    }

    @Test("只有面板、没有会打开页面的命令时，搜索用工具名打开这一页")
    func addsPageForPanelWithoutIndicator() {
        let shelf = StatusPagePlugin(
            id: "shelf",
            name: "暂存架",
            isViewport: false,
            isService: false,
            enabled: true,
            hasIndicator: false,
            hasPanel: true,
            symbol: "tray.and.arrow.down"
        )
        let clipboard = StatusPagePlugin(
            id: "clip",
            name: "剪贴板",
            isViewport: false,
            isService: false,
            enabled: true,
            hasIndicator: false,
            hasPanel: true,
            symbol: "doc.on.clipboard"
        )
        let commands = [
            entry(id: "clip.history", ownerID: "clip", ownerName: "剪贴板", title: "剪贴板历史", showsPage: true)
        ]
        let hits = CommandSearch.hits(
            entries: commands + CommandSearch.statusPageEntries(
                plugins: [shelf, clipboard],
                commands: commands
            ),
            pluginOrder: ["shelf", "clip"],
            query: "暂存"
        )
        #expect(hits.map(\.id) == ["shelf.page"])
        #expect(hits.first?.showsPage == true)
        #expect(hits.first?.title == "暂存架")
        #expect(hits.first?.systemImage == "tray.and.arrow.down")
    }
}
