import Foundation
import Darwin
import Testing
import CanopyPluginSPI
@testable import CanopyDeckKit

@Suite("插件页安装会话")
struct PluginPageInstallSessionTests {
    private let api = CanopyPluginXPCConstants.currentAPIVersion

    @Test("会话建好之后还没有读索引")
    @MainActor
    func doesNotReadUntilReload() async {
        let fixture = Fixture()
        let box = FetchBox(items: [Data("[]".utf8)])
        let session = fixture.session(fetch: { box.next() })
        #expect(session.indexBlock == .unread)
        #expect(box.reads == 0)
        #expect(session.blockOrder == [.loaded, .index, .sideload])
        await session.reloadIndex()
        #expect(box.reads == 1)
    }

    @Test("索引按文档顺序显示名称、描述和版本")
    @MainActor
    func showsIndexInDocumentOrder() async throws {
        let fixture = Fixture()
        let document = Data("""
        [
          {"id":"a","name":"甲","description":"先","url":"https://example.com/a.zip","version":"1.0","sha256":"aa","apiVersion":\(api)},
          {"id":"b","name":"乙","description":"后","url":"https://example.com/b.zip","version":"2.0","sha256":"bb","apiVersion":\(api),"homepage":"https://example.com"}
        ]
        """.utf8)
        let session = fixture.session(fetch: { document })
        await session.reloadIndex()
        guard case .records(let rows) = session.indexBlock else {
            Issue.record("索引应当是记录")
            return
        }
        #expect(rows.map(\.name) == ["甲", "乙"])
        #expect(rows.map(\.description) == ["先", "后"])
        #expect(rows.map(\.version) == ["1.0", "2.0"])
        #expect(rows.map(\.action) == [.install, .install])
    }

    @Test("空索引没有记录，已装载和侧载仍在")
    @MainActor
    func emptyIndexKeepsOtherBlocks() async {
        let fixture = Fixture()
        let session = fixture.session(
            fetch: { Data("[]".utf8) },
            loaded: [fixture.package(id: "kept", origin: .user)]
        )
        await session.reloadIndex()
        #expect(session.loaded.map(\.id) == ["kept"])
        #expect(session.indexBlock == .records([]))
        #expect(session.sideloadOperation == .idle)
        #expect(session.sideloadAcceptsInput)
    }

    @Test("索引读失败时不保留上一份记录，侧载仍可进行")
    @MainActor
    func indexFailureDropsPreviousRecords() async throws {
        let fixture = Fixture()
        let bundle = try fixture.writeBundle(id: "side.one", api: api, marker: "side", name: "Sample.canopyplugin")
        let good = Data("""
        [{"id":"a","name":"甲","description":"先","url":"https://example.com/a.zip","version":"1.0","sha256":"aa","apiVersion":\(api)}]
        """.utf8)
        let box = FetchBox(items: [good, nil])
        let session = fixture.session(fetch: { box.next() })
        await session.reloadIndex()
        #expect(session.indexBlock != .failed)
        await session.reloadIndex()
        #expect(session.indexBlock == .failed)
        await session.sideloadFile(at: bundle)
        #expect(fixture.marker(name: "Sample.canopyplugin") == "side")
        #expect(session.sideloadOperation == .idle)
        #expect(session.indexBlock == .failed)
    }

    @Test("缺字段、类型不对、重复身份或不是数组时整份索引失败")
    @MainActor
    func malformedIndexFails() async {
        let documents = [
            Data("""
            [{"id":"a","name":"甲","description":"先","url":"https://example.com/a.zip","version":"1.0","apiVersion":\(api)}]
            """.utf8),
            Data("""
            [{"id":"a","name":"甲","description":"先","url":"https://example.com/a.zip","version":"1.0","sha256":"aa","apiVersion":"1"}]
            """.utf8),
            Data("""
            [
              {"id":"a","name":"甲","description":"先","url":"https://example.com/a.zip","version":"1.0","sha256":"aa","apiVersion":\(api)},
              {"id":"a","name":"乙","description":"后","url":"https://example.com/b.zip","version":"2.0","sha256":"bb","apiVersion":\(api)}
            ]
            """.utf8),
            Data(#"{"id":"a"}"#.utf8)
        ]
        for document in documents {
            let fixture = Fixture()
            let session = fixture.session(fetch: { document })
            await session.reloadIndex()
            #expect(session.indexBlock == .failed)
        }
    }

    @Test("未装载且地址和 API 版本相符时这一行是安装")
    @MainActor
    func offersInstallWhenUnloaded() async throws {
        let fixture = Fixture()
        let session = try await fixture.sessionShowing(records: [
            record(id: "fresh", version: "9.9.9")
        ])
        #expect(rows(session).map(\.action) == [.install])
        #expect(rows(session).map(\.version) == ["9.9.9"])
    }

    @Test("已在用户插件目录时这一行是替换，版本字符串不拦住")
    @MainActor
    func offersReplaceForUserPackage() async throws {
        let fixture = Fixture()
        let session = try await fixture.sessionShowing(
            records: [record(id: "pkg.one", version: "0.0.1")],
            loaded: [fixture.package(id: "pkg.one", origin: .user)]
        )
        #expect(rows(session).map(\.action) == [.replace])
        #expect(rows(session).map(\.version) == ["0.0.1"])
    }

    @Test("内置、开发目录、API 版本或地址不符时这一行没有安装或替换")
    @MainActor
    func hidesActionWhenUnavailable() async throws {
        let cases: [(String, PluginBundleOrigin?, Int, String)] = [
            ("bundled.one", .bundled, api, "https://example.com/a.zip"),
            ("dev.one", .development, api, "https://example.com/a.zip"),
            ("old.api", nil, api + 1, "https://example.com/a.zip"),
            ("plain.http", nil, api, "http://example.com/a.zip")
        ]
        for item in cases {
            let fixture = Fixture()
            var loaded: [PluginPageInstallSession.LoadedPackage] = []
            if let origin = item.1 {
                loaded = [fixture.package(id: item.0, origin: origin)]
            }
            let session = try await fixture.sessionShowing(
                records: [record(id: item.0, version: "1", api: item.2, url: item.3)],
                loaded: loaded
            )
            #expect(rows(session).map(\.name) == [item.0])
            #expect(rows(session).map(\.action) == [.none])
            await session.install(recordID: item.0)
            #expect(fixture.marker() == nil)
            #expect(rows(session).first?.operation == .idle)
        }
    }

    @Test("从索引安装把核对通过的包放进用户插件目录，并清空隔离属性")
    @MainActor
    func installsMatchingPackage() async throws {
        let fixture = Fixture()
        let zip = try fixture.zip(id: "pkg.one", api: api, marker: "new")
        let digest = try fixture.digest(zip).uppercased()
        let document = try indexData([record(id: "pkg.one", version: "3", sha: digest)])
        let loadedBox = URLBox()
        let session = fixture.session(
            fetch: { document },
            download: { url in
                PluginDownloadTrace(hops: [url, URL(string: "https://cdn.example/pkg.zip")!], data: zip)
            },
            beginLoad: { loadedBox.url = $0 }
        )
        await session.reloadIndex()
        await session.install(recordID: "pkg.one")
        #expect(fixture.marker() == "new")
        #expect(fixture.quarantineLength() == 0)
        #expect(loadedBox.url == fixture.directory.appendingPathComponent("Sample.canopyplugin"))
        #expect(rows(session).first?.operation == .idle)
        #expect(fixture.stopped.isEmpty)
    }

    @Test("下载中断、摘要不符、签名拒绝、身份或 API 版本不符时旧包还在")
    @MainActor
    func failedInstallKeepsExistingPackage() async throws {
        let zip = try Fixture().zip(id: "pkg.one", api: api, marker: "new")
        let wrongID = try Fixture().zip(id: "other.one", api: api, marker: "new")
        let wrongAPI = try Fixture().zip(id: "pkg.one", api: api + 1, marker: "new")
        let digest = try Fixture().digest(zip)
        let cases: [(String, PluginDownloadTrace?)] = [
            ("interrupt", nil),
            ("sha", PluginDownloadTrace(hops: [URL(string: "https://example.com/a.zip")!], data: zip)),
            ("sign", PluginDownloadTrace(hops: [URL(string: "https://example.com/a.zip")!], data: zip)),
            ("id", PluginDownloadTrace(hops: [URL(string: "https://example.com/a.zip")!], data: wrongID)),
            ("api", PluginDownloadTrace(hops: [URL(string: "https://example.com/a.zip")!], data: wrongAPI)),
            ("redirect", PluginDownloadTrace(
                hops: [URL(string: "https://example.com/a.zip")!, URL(string: "http://example.com/a.zip")!],
                data: zip
            ))
        ]
        for item in cases {
            let fixture = Fixture()
            try fixture.writeBundle(id: "pkg.one", api: api, marker: "old", name: "Sample.canopyplugin", in: fixture.directory)
            let sha = item.0 == "sha" ? "00" : digest
            let document = try indexData([record(id: "pkg.one", version: "1", sha: sha)])
            let session = fixture.session(
                fetch: { document },
                download: { _ in item.1 },
                verify: { _, _ in item.0 != "sign" },
                loaded: [fixture.package(id: "pkg.one", origin: .user)]
            )
            await session.reloadIndex()
            await session.install(recordID: "pkg.one")
            #expect(fixture.marker() == "old")
            #expect(rows(session).first?.operation == .failedDirectoryUnchanged)
            #expect(fixture.stopped.isEmpty)
        }
    }

    @Test("同一行在完成前不再接受另一次安装")
    @MainActor
    func ignoresSecondInstallWhileInProgress() async throws {
        let fixture = Fixture()
        let first = try fixture.zip(id: "pkg.one", api: api, marker: "first")
        let second = try fixture.zip(id: "pkg.one", api: api, marker: "second")
        let digest = try fixture.digest(first)
        let document = try indexData([record(id: "pkg.one", version: "1", sha: digest)])
        let door = Door()
        let box = AttemptBox()
        let session = fixture.session(
            fetch: { document },
            download: { url in
                let attempt = box.claim()
                if attempt == 1 {
                    await door.wait()
                    return PluginDownloadTrace(hops: [url], data: first)
                }
                return PluginDownloadTrace(hops: [url], data: second)
            }
        )
        await session.reloadIndex()
        let task = Task { await session.install(recordID: "pkg.one") }
        await waitUntil { rows(session).first?.operation == .inProgress }
        await session.install(recordID: "pkg.one")
        door.open()
        await task.value
        #expect(fixture.marker() == "first")
        #expect(box.count == 1)
    }

    @Test("重读索引不取消已经开始的下载")
    @MainActor
    func reloadDoesNotCancelDownload() async throws {
        let fixture = Fixture()
        let zip = try fixture.zip(id: "pkg.one", api: api, marker: "kept")
        let digest = try fixture.digest(zip)
        let first = try indexData([record(id: "pkg.one", version: "1", sha: digest)])
        let second = try indexData([record(id: "other", version: "8", sha: "bb", url: "https://example.com/other.zip")])
        let box = FetchBox(items: [first, second])
        let door = Door()
        let session = fixture.session(
            fetch: { box.next() },
            download: { url in
                await door.wait()
                return PluginDownloadTrace(hops: [url], data: zip)
            }
        )
        await session.reloadIndex()
        let task = Task { await session.install(recordID: "pkg.one") }
        await waitUntil { rows(session).first?.operation == .inProgress }
        await session.reloadIndex()
        door.open()
        await task.value
        #expect(fixture.marker() == "kept")
        #expect(rows(session).map(\.id) == ["other"])
    }

    @Test("替换先结束后再换上新包，失败时旧包还在")
    @MainActor
    func replaceSwapsPackageAfterStop() async throws {
        let fixture = Fixture()
        try fixture.writeBundle(id: "pkg.one", api: api, marker: "old", name: "Old.canopyplugin", in: fixture.directory)
        let zip = try fixture.zip(id: "pkg.one", api: api, marker: "new", name: "Sample.canopyplugin")
        let digest = try fixture.digest(zip)
        let document = try indexData([record(id: "pkg.one", version: "0.0.1", sha: digest)])
        let session = fixture.session(
            fetch: { document },
            download: { url in PluginDownloadTrace(hops: [url], data: zip) },
            loaded: [fixture.package(id: "pkg.one", origin: .user, name: "Old.canopyplugin")]
        )
        await session.reloadIndex()
        await session.install(recordID: "pkg.one")
        #expect(fixture.stopped == ["pkg.one"])
        #expect(fixture.marker(name: "Sample.canopyplugin") == "new")
        #expect(fixture.marker(name: "Old.canopyplugin") == nil)
    }

    @Test("进程没有结束时不改用户插件目录")
    @MainActor
    func doesNotChangeDirectoryWhenProcessStays() async throws {
        let fixture = Fixture()
        try fixture.writeBundle(id: "pkg.one", api: api, marker: "old", name: "Old.canopyplugin", in: fixture.directory)
        let zip = try fixture.zip(id: "pkg.one", api: api, marker: "new", name: "Sample.canopyplugin")
        let digest = try fixture.digest(zip)
        let document = try indexData([record(id: "pkg.one", version: "1", sha: digest)])
        let session = fixture.session(
            fetch: { document },
            download: { url in PluginDownloadTrace(hops: [url], data: zip) },
            loaded: [fixture.package(id: "pkg.one", origin: .user, name: "Old.canopyplugin")],
            endsProcess: false
        )
        await session.reloadIndex()
        await session.install(recordID: "pkg.one")
        #expect(fixture.marker(name: "Old.canopyplugin") == "old")
        #expect(fixture.marker(name: "Sample.canopyplugin") == nil)
        #expect(rows(session).first?.operation == .failedDirectoryUnchanged)
    }

    @Test("用户插件目录的详情可以卸载，并去掉停用、留下偏好")
    @MainActor
    func uninstallsUserPackageOnly() async throws {
        let fixture = Fixture()
        try fixture.writeBundle(id: "pkg.one", api: api, marker: "gone", name: "Sample.canopyplugin", in: fixture.directory)
        try fixture.writeBundle(id: "other.one", api: api, marker: "stay", name: "Other.canopyplugin", in: fixture.directory)
        fixture.store.update { $0.disabledPluginIDs.insert("pkg.one") }
        fixture.store.setPluginPreference(value: .text("keep"), forPluginID: "pkg.one", fieldID: "city")
        let session = fixture.session(loaded: [fixture.package(id: "pkg.one", origin: .user)])
        #expect(session.detail(for: "pkg.one")?.offersUninstall == true)
        await session.uninstall(pluginID: "pkg.one")
        #expect(fixture.marker(name: "Sample.canopyplugin") == nil)
        #expect(fixture.marker(name: "Other.canopyplugin") == "stay")
        #expect(fixture.stopped == ["pkg.one"])
        #expect(!fixture.store.settings.disabledPluginIDs.contains("pkg.one"))
        #expect(fixture.store.pluginPreferences(for: "pkg.one")["city"] == .text("keep"))
        #expect(session.detail(for: "pkg.one") == nil)
    }

    @Test("内置和开发目录的详情没有卸载")
    @MainActor
    func doesNotUninstallBundledOrDevelopment() async throws {
        for origin in [PluginBundleOrigin.bundled, .development] {
            let fixture = Fixture()
            let outside = fixture.makeDirectory(named: "outside")
            try fixture.writeBundle(id: "pkg.one", api: api, marker: "stay", name: "Sample.canopyplugin", in: outside)
            fixture.store.update { $0.disabledPluginIDs.insert("pkg.one") }
            fixture.store.setPluginPreference(value: .text("keep"), forPluginID: "pkg.one", fieldID: "city")
            let session = fixture.session(loaded: [
                fixture.package(id: "pkg.one", origin: origin, directory: outside)
            ])
            #expect(session.detail(for: "pkg.one")?.offersUninstall == false)
            await session.uninstall(pluginID: "pkg.one")
            #expect(fixture.marker(name: "Sample.canopyplugin", in: outside) == "stay")
            #expect(fixture.stopped.isEmpty)
            #expect(fixture.store.settings.disabledPluginIDs.contains("pkg.one"))
            #expect(fixture.store.pluginPreferences(for: "pkg.one")["city"] == .text("keep"))
        }
    }

    @Test("侧载文件可以安装，身份已在用户目录时改为替换")
    @MainActor
    func sideloadsFileAsInstallOrReplace() async throws {
        let installFixture = Fixture()
        let bundle = try installFixture.writeBundle(id: "side.one", api: api, marker: "file", name: "Sample.canopyplugin")
        let session = installFixture.session()
        await session.sideloadFile(at: bundle)
        #expect(installFixture.marker() == "file")
        #expect(installFixture.stopped.isEmpty)
        #expect(session.sideloadOperation == .idle)

        let replaceFixture = Fixture()
        try replaceFixture.writeBundle(id: "side.one", api: api, marker: "old", name: "Old.canopyplugin", in: replaceFixture.directory)
        let incoming = try replaceFixture.writeBundle(id: "side.one", api: api, marker: "file", name: "Sample.canopyplugin")
        let replacing = replaceFixture.session(loaded: [
            replaceFixture.package(id: "side.one", origin: .user, name: "Old.canopyplugin")
        ])
        await replacing.sideloadFile(at: incoming)
        #expect(replaceFixture.marker(name: "Sample.canopyplugin") == "file")
        #expect(replaceFixture.marker(name: "Old.canopyplugin") == nil)
        #expect(replaceFixture.stopped == ["side.one"])
    }

    @Test("侧载的身份若已从内置或开发目录装载则不安装")
    @MainActor
    func sideloadRefusesLoadedFromOtherDirectories() async throws {
        for origin in [PluginBundleOrigin.bundled, .development] {
            let fixture = Fixture()
            let bundle = try fixture.writeBundle(id: "pkg.one", api: api, marker: "incoming", name: "Sample.canopyplugin")
            let session = fixture.session(loaded: [fixture.package(id: "pkg.one", origin: origin, directory: fixture.makeDirectory(named: "origin"))])
            await session.sideloadFile(at: bundle)
            #expect(fixture.marker() == nil)
            #expect(session.sideloadOperation == .failedDirectoryUnchanged)
            #expect(fixture.stopped.isEmpty)
        }
    }

    @Test("粘贴的地址不是 HTTPS，或跳到非 HTTPS 时，用户插件目录不变")
    @MainActor
    func pastedAddressRejectsNonHTTPS() async throws {
        let refused = Fixture()
        let zip = try refused.zip(id: "side.one", api: api, marker: "nope")
        let session = refused.session(download: { url in
            PluginDownloadTrace(hops: [url], data: zip)
        })
        session.sideloadAddress = "http://example.com/plugin.zip"
        await session.sideloadAddress()
        #expect(refused.marker() == nil)
        #expect(session.sideloadOperation == .failedDirectoryUnchanged)

        let redirected = Fixture()
        let redirectedZip = try redirected.zip(id: "side.one", api: api, marker: "nope")
        let redirectedSession = redirected.session(download: { _ in
            PluginDownloadTrace(
                hops: [URL(string: "https://example.com/plugin.zip")!, URL(string: "http://example.com/plugin.zip")!],
                data: redirectedZip
            )
        })
        redirectedSession.sideloadAddress = " https://example.com/plugin.zip\n"
        await redirectedSession.sideloadAddress()
        #expect(redirected.marker() == nil)
        #expect(redirectedSession.sideloadOperation == .failedDirectoryUnchanged)
    }

    @Test("粘贴的 HTTPS 地址可以跳到另一个 HTTPS 再安装")
    @MainActor
    func pastedAddressFollowsHTTPSRedirect() async throws {
        let fixture = Fixture()
        let zip = try fixture.zip(id: "side.one", api: api, marker: "pasted")
        let session = fixture.session(download: { _ in
            PluginDownloadTrace(
                hops: [URL(string: "https://example.com/plugin.zip")!, URL(string: "https://cdn.example/plugin.zip")!],
                data: zip
            )
        })
        session.sideloadAddress = "https://example.com/plugin.zip"
        await session.sideloadAddress()
        #expect(fixture.marker() == "pasted")
        #expect(session.sideloadOperation == .idle)
    }

    @Test("装载没有把已经接受的包再搬出去")
    @MainActor
    func loadFailureLeavesAcceptedPackage() async throws {
        let fixture = Fixture()
        let zip = try fixture.zip(id: "pkg.one", api: api, marker: "stays")
        let digest = try fixture.digest(zip)
        let document = try indexData([record(id: "pkg.one", version: "1", sha: digest)])
        let session = fixture.session(
            fetch: { document },
            download: { url in PluginDownloadTrace(hops: [url], data: zip) },
            beginLoad: { _ in }
        )
        await session.reloadIndex()
        await session.install(recordID: "pkg.one")
        #expect(fixture.marker() == "stays")
    }

    @MainActor
    private func rows(_ session: PluginPageInstallSession) -> [PluginPageInstallSession.IndexRow] {
        if case .records(let rows) = session.indexBlock { return rows }
        return []
    }

    private func record(
        id: String,
        version: String,
        sha: String = "aa",
        api: Int? = nil,
        url: String = "https://example.com/a.zip"
    ) -> [String: Any] {
        [
            "id": id,
            "name": id,
            "description": id,
            "url": url,
            "version": version,
            "sha256": sha,
            "apiVersion": api ?? self.api
        ]
    }

    private func indexData(_ records: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: records)
    }

    @MainActor
    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<50 {
            if condition() { return }
            await Task.yield()
        }
    }
}

private final class URLBox: @unchecked Sendable {
    var url: URL?
}

private final class FetchBox: @unchecked Sendable {
    let items: [Data?]
    private(set) var reads = 0
    init(items: [Data?]) { self.items = items }
    func next() -> Data? {
        let value = reads < items.count ? items[reads] : nil
        reads += 1
        return value
    }
}

private final class AttemptBox: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var count = 0
    func claim() -> Int {
        lock.lock()
        count += 1
        let value = count
        lock.unlock()
        return value
    }
}

private final class Door: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if opened {
                lock.unlock()
                continuation.resume()
                return
            }
            self.continuation = continuation
            lock.unlock()
        }
    }

    func open() {
        lock.lock()
        opened = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume()
    }
}

@MainActor
private final class Fixture {
    let directory: URL
    let store: SettingsStore
    private(set) var stopped: [String] = []

    init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopydeck-user-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "test.canopydeck.install.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        store = SettingsStore(userDefaults: defaults)
    }

    func session(
        fetch: @escaping () async -> Data? = { nil },
        download: @escaping (URL) async -> PluginDownloadTrace? = { _ in nil },
        verify: @escaping (URL, String) -> Bool = { _, _ in true },
        loaded: [PluginPageInstallSession.LoadedPackage] = [],
        beginLoad: @escaping (URL) async -> Void = { _ in },
        endsProcess: Bool = true
    ) -> PluginPageInstallSession {
        let session = PluginPageInstallSession(
            settingsStore: store,
            userPluginDirectory: directory,
            fetchIndex: fetch,
            download: download,
            verifySignature: verify,
            stopPlugin: { [weak self] id in
                self?.stopped.append(id)
                return endsProcess
            },
            beginLoad: beginLoad
        )
        session.noteLoaded(loaded)
        return session
    }

    func sessionShowing(
        records: [[String: Any]],
        loaded: [PluginPageInstallSession.LoadedPackage] = []
    ) async throws -> PluginPageInstallSession {
        let data = try JSONSerialization.data(withJSONObject: records)
        let session = session(fetch: { data }, loaded: loaded)
        await session.reloadIndex()
        return session
    }

    func package(
        id: String,
        origin: PluginBundleOrigin,
        name: String = "Sample.canopyplugin",
        directory: URL? = nil
    ) -> PluginPageInstallSession.LoadedPackage {
        let root = directory ?? self.directory
        return PluginPageInstallSession.LoadedPackage(
            id: id,
            name: id,
            description: "",
            origin: origin,
            bundleURL: root.appendingPathComponent(name, isDirectory: true)
        )
    }

    func makeDirectory(named name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopydeck-\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func writeBundle(id: String, api: Int, marker: String, name: String, in directory: URL? = nil) throws -> URL {
        let root = directory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("canopydeck-src-\(UUID().uuidString)", isDirectory: true)
        if directory == nil {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let bundle = root.appendingPathComponent(name, isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>\(id)</string>
        <key>PluginAPIVersion</key><integer>\(api)</integer>
        </dict></plist>
        """
        try plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
        try Data(marker.utf8).write(to: contents.appendingPathComponent("Marker.txt"))
        return bundle
    }

    func zip(id: String, api: Int, marker: String, name: String = "Sample.canopyplugin") throws -> Data {
        let bundle = try writeBundle(id: id, api: api, marker: marker, name: name)
        let zip = bundle.deletingLastPathComponent().appendingPathComponent("package.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", bundle.path, zip.path]
        try process.run()
        process.waitUntilExit()
        return try Data(contentsOf: zip)
    }

    func digest(_ data: Data) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        process.arguments = ["-a", "256", file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return String(output.split(separator: " ").first ?? "")
    }

    func marker(name: String = "Sample.canopyplugin", in directory: URL? = nil) -> String? {
        let root = directory ?? self.directory
        let url = root.appendingPathComponent(name).appendingPathComponent("Contents/Marker.txt")
        return try? String(contentsOf: url, encoding: .utf8)
    }

    func quarantineLength(name: String = "Sample.canopyplugin") -> Int {
        let url = directory.appendingPathComponent(name, isDirectory: true)
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return getxattr(path, PluginQuarantine.ATTRIBUTE, nil, 0, 0, 0)
        }
    }
}
