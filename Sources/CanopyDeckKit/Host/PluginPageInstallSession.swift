import Foundation
import CanopyPluginSPI

/// 插件页安装会话。页面只把它的结果画出来。
/// 扫目录、拉起进程、激活仲裁、热键与生命周期仍由注册表承担。
@Observable
@MainActor
public final class PluginPageInstallSession {
    public enum Block: Hashable, Sendable {
        case loaded
        case index
        case sideload
    }

    public enum Operation: Equatable, Sendable {
        case idle
        case inProgress
        /// 核对或放置失败，用户插件目录已恢复原样。
        case failedDirectoryUnchanged
        /// 目录已经改过，又没能放回去。页面不得再说目录没有改动。
        case failed
    }

    private enum ProgressSlot: Equatable {
        case indexRow(String)
        case sideload
    }

    private enum DirectoryFit: Equatable {
        case install
        case replace(URL?)
        case blocked
    }

    private struct PlacedPackage {
        var destination: URL
        var backupURL: URL?
    }

    public enum RowAction: Equatable, Sendable {
        case install
        case replace
        case none
    }

    public struct IndexRow: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var description: String
        public var version: String
        public var action: RowAction
        public var operation: Operation
    }

    public enum IndexBlock: Equatable, Sendable {
        case unread
        case loading
        case failed
        case records([IndexRow])
    }

    public struct LoadedPackage: Identifiable, Sendable {
        public let id: String
        public var name: String
        public var description: String
        public var offersUninstall: Bool
        var origin: PluginBundleOrigin?
        var bundleURL: URL?

        init(
            id: String,
            name: String,
            description: String,
            origin: PluginBundleOrigin?,
            bundleURL: URL?
        ) {
            self.id = id
            self.name = name
            self.description = description
            self.origin = origin
            self.bundleURL = bundleURL
            self.offersUninstall = origin == .user
        }
    }

    public struct Detail: Equatable, Sendable {
        public var offersUninstall: Bool
        public var operation: Operation
    }

    public private(set) var loaded: [LoadedPackage] = []
    public private(set) var indexBlock: IndexBlock = .unread
    public private(set) var sideloadOperation: Operation = .idle
    public var sideloadAddress: String = ""

    public var blockOrder: [Block] { [.loaded, .index, .sideload] }
    public var sideloadAcceptsInput: Bool { sideloadOperation != .inProgress }

    private let settingsStore: SettingsStore
    private let userPluginDirectory: URL
    private let fetchIndex: () async -> Data?
    private let download: (URL) async -> PluginDownloadTrace?
    private let verifySignature: (URL, String) -> Bool
    private let stopPlugin: (String) async -> Bool
    private let beginLoad: (URL) async -> Void

    private var indexRecords: [PluginIndex.Record] = []
    private var operations: [String: Operation] = [:]
    private var pinnedActions: [String: RowAction] = [:]
    private var uninstallOperations: [String: Operation] = [:]
    private var directoryChangeTail: Task<Void, Never>?

    private static let REPLACEMENT_BACKUP_EXTENSION = "canopydeck-backup"

    public static func live(registry: PluginRegistry, settingsStore: SettingsStore) -> PluginPageInstallSession {
        guard let directory = PluginRegistry.userPluginsDirectory() else {
            preconditionFailure("CanopyDeck: 无法定位用户插件目录")
        }
        return PluginPageInstallSession(
            settingsStore: settingsStore,
            userPluginDirectory: directory,
            fetchIndex: {
                await PluginHTTPSClient().fetch(from: PluginIndex.DOCUMENT_URL)?.data
            },
            download: { url in
                await PluginHTTPSClient().fetch(from: url)
            },
            verifySignature: { url, pluginID in
                PluginBundleGate.verify(at: url, origin: .user, pluginID: pluginID)
            },
            stopPlugin: { pluginID in
                await registry.endProcessBeforeDirectoryChange(pluginID: pluginID)
            },
            beginLoad: { _ in
                registry.scanAndLoadPlugins(searchURLs: [directory])
            }
        )
    }

    init(
        settingsStore: SettingsStore,
        userPluginDirectory: URL,
        fetchIndex: @escaping () async -> Data?,
        download: @escaping (URL) async -> PluginDownloadTrace?,
        verifySignature: @escaping (URL, String) -> Bool,
        stopPlugin: @escaping (String) async -> Bool,
        beginLoad: @escaping (URL) async -> Void
    ) {
        self.settingsStore = settingsStore
        self.userPluginDirectory = userPluginDirectory
        self.fetchIndex = fetchIndex
        self.download = download
        self.verifySignature = verifySignature
        self.stopPlugin = stopPlugin
        self.beginLoad = beginLoad
    }

    public func noteLoaded(_ packages: [LoadedPackage]) {
        guard !sameLoaded(packages, loaded) else { return }
        loaded = packages
        publishIndex()
    }

    public func detail(for pluginID: String) -> Detail? {
        guard let package = loaded.first(where: { $0.id == pluginID }) else { return nil }
        return Detail(
            offersUninstall: package.offersUninstall,
            operation: uninstallOperations[pluginID] ?? .idle
        )
    }

    /// 打开插件页或手动重读时调用。启动路径不会走到这里。
    public func reloadIndex() async {
        indexBlock = .loading
        let data = await fetchIndex()
        if Task.isCancelled { return }
        guard let data, let records = PluginIndex.records(from: data) else {
            indexRecords = []
            indexBlock = .failed
            return
        }
        indexRecords = records
        indexBlock = .records(makeRows())
    }

    public func install(recordID: String) async {
        guard let record = indexRecords.first(where: { $0.id == recordID }) else { return }
        let action = action(for: record)
        guard action == .install || action == .replace else { return }
        guard (operations[recordID] ?? .idle) != .inProgress else { return }
        pinnedActions[recordID] = action
        operations[recordID] = .inProgress
        publishIndex()
        await runDirectoryChange {
            await self.performDownload(
                from: record.url,
                expectedSHA256: record.sha256,
                expectedID: record.id,
                slot: .indexRow(record.id)
            )
            self.pinnedActions[recordID] = nil
            self.publishIndex()
        }
    }

    public func sideloadFile(at url: URL) async {
        guard sideloadOperation != .inProgress else { return }
        sideloadOperation = .inProgress
        await runDirectoryChange {
            guard let staged = PluginPackageArchive.stageCopy(of: url) else {
                self.sideloadOperation = .failedDirectoryUnchanged
                return
            }
            await self.performAccept(bundle: staged, expectedID: nil, slot: .sideload)
        }
    }

    public func sideloadAddress() async {
        guard sideloadOperation != .inProgress else { return }
        let raw = sideloadAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), PluginURLPolicy.isHTTPS(url) else {
            sideloadOperation = .failedDirectoryUnchanged
            return
        }
        sideloadOperation = .inProgress
        await runDirectoryChange {
            await self.performDownload(
                from: url,
                expectedSHA256: nil,
                expectedID: nil,
                slot: .sideload
            )
        }
    }

    public func uninstall(pluginID: String) async {
        guard let package = loaded.first(where: { $0.id == pluginID }), package.offersUninstall else { return }
        guard (uninstallOperations[pluginID] ?? .idle) != .inProgress else { return }
        uninstallOperations[pluginID] = .inProgress
        await runDirectoryChange {
            await self.performUninstall(pluginID)
        }
    }

    private func performDownload(
        from url: URL,
        expectedSHA256: String?,
        expectedID: String?,
        slot: ProgressSlot
    ) async {
        guard PluginURLPolicy.isHTTPS(url) else {
            fail(slot)
            return
        }
        guard let trace = await download(url) else {
            fail(slot)
            return
        }
        guard !trace.hops.isEmpty, trace.hops.allSatisfy(PluginURLPolicy.isHTTPS) else {
            fail(slot)
            return
        }
        if let expectedSHA256, !PluginIndex.digestMatches(trace.data, hex: expectedSHA256) {
            fail(slot)
            return
        }
        let data = trace.data
        guard let bundle = await Task.detached(priority: .userInitiated, operation: {
            PluginPackageArchive.bundle(fromZip: data)
        }).value else {
            fail(slot)
            return
        }
        await performAccept(bundle: bundle, expectedID: expectedID, slot: slot)
    }

    private func performAccept(bundle: URL, expectedID: String?, slot: ProgressSlot) async {
        defer { PluginPackageArchive.discardStaging(enclosing: bundle) }
        guard let identity = PluginBundleManifest.identity(at: bundle) else {
            fail(slot)
            return
        }
        if let expectedID, identity.id != expectedID {
            fail(slot)
            return
        }
        guard identity.apiVersion == CanopyPluginXPCConstants.currentAPIVersion else {
            fail(slot)
            return
        }
        guard verifySignature(bundle, identity.id) else {
            fail(slot)
            return
        }

        let replacingURL: URL?
        switch directoryFit(for: identity.id) {
        case .blocked:
            fail(slot)
            return
        case .install:
            replacingURL = nil
        case .replace(let url):
            let ended = await stopPlugin(identity.id)
            guard ended else {
                fail(slot)
                return
            }
            replacingURL = url
        }

        let placed: PlacedPackage
        do {
            placed = try writePackage(bundle)
        } catch {
            NSLog("CanopyDeck: 未能把插件包放进用户插件目录 %@", error.localizedDescription)
            fail(slot)
            return
        }
        guard PluginQuarantine.clear(at: placed.destination) else {
            await rollback(placed, replacingURL: replacingURL, slot: slot)
            return
        }
        var droppedBackup = false
        do {
            if let backupURL = placed.backupURL {
                try FileManager.default.removeItem(at: backupURL)
                droppedBackup = true
            }
            if let replacingURL,
               replacingURL.standardizedFileURL != placed.destination.standardizedFileURL {
                try FileManager.default.removeItem(at: replacingURL)
            }
        } catch {
            NSLog("CanopyDeck: 未能接受插件包 %@", error.localizedDescription)
            if droppedBackup {
                do {
                    if FileManager.default.fileExists(atPath: placed.destination.path) {
                        try FileManager.default.removeItem(at: placed.destination)
                    }
                } catch {
                    NSLog("CanopyDeck: 未能把用户插件目录放回去 %@", error.localizedDescription)
                }
                markUnrestored(slot)
                return
            }
            await rollback(placed, replacingURL: replacingURL, slot: slot)
            return
        }
        await beginLoad(placed.destination)
        succeed(slot)
    }

    private func performUninstall(_ pluginID: String) async {
        guard let package = loaded.first(where: { $0.id == pluginID }),
              package.origin == .user,
              let bundleURL = package.bundleURL,
              isInsideUserDirectory(bundleURL) else {
            uninstallOperations[pluginID] = .failedDirectoryUnchanged
            return
        }
        let ended = await stopPlugin(pluginID)
        guard ended else {
            uninstallOperations[pluginID] = .failedDirectoryUnchanged
            return
        }
        do {
            try FileManager.default.removeItem(at: bundleURL)
            settingsStore.update { settings in
                settings.disabledPluginIDs.remove(pluginID)
            }
            loaded.removeAll { $0.id == pluginID }
            uninstallOperations[pluginID] = .idle
            publishIndex()
        } catch {
            NSLog("CanopyDeck: 未能把插件包移出用户插件目录 %@", error.localizedDescription)
            uninstallOperations[pluginID] = .failedDirectoryUnchanged
            await beginLoad(bundleURL)
        }
    }

    private func writePackage(_ bundle: URL) throws -> PlacedPackage {
        let directory = userPluginDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(bundle.lastPathComponent, isDirectory: true)
        guard FileManager.default.fileExists(atPath: destination.path) else {
            try FileManager.default.copyItem(at: bundle, to: destination)
            return PlacedPackage(destination: destination, backupURL: nil)
        }
        let backupName = "\(UUID().uuidString).\(Self.REPLACEMENT_BACKUP_EXTENSION)"
        let backupURL = directory.appendingPathComponent(backupName, isDirectory: false)
        let placed = try FileManager.default.replaceItemAt(
            destination,
            withItemAt: bundle,
            backupItemName: backupName,
            options: []
        )
        return PlacedPackage(destination: placed ?? destination, backupURL: backupURL)
    }

    /// 把这次放置撤回。撤得回时目录与放置前一致。
    private func rollback(_ placed: PlacedPackage, replacingURL: URL?, slot: ProgressSlot) async {
        guard restore(placed) else {
            markUnrestored(slot)
            return
        }
        fail(slot)
        if let replacingURL, FileManager.default.fileExists(atPath: replacingURL.path) {
            await beginLoad(replacingURL)
        }
    }

    private func restore(_ placed: PlacedPackage) -> Bool {
        if let backupURL = placed.backupURL, FileManager.default.fileExists(atPath: backupURL.path) {
            do {
                if FileManager.default.fileExists(atPath: placed.destination.path) {
                    try FileManager.default.removeItem(at: placed.destination)
                }
                try FileManager.default.moveItem(at: backupURL, to: placed.destination)
                return true
            } catch {
                NSLog("CanopyDeck: 未能把用户插件目录放回去 %@", error.localizedDescription)
                return false
            }
        }
        do {
            if FileManager.default.fileExists(atPath: placed.destination.path) {
                try FileManager.default.removeItem(at: placed.destination)
            }
            return true
        } catch {
            NSLog("CanopyDeck: 未能把用户插件目录放回去 %@", error.localizedDescription)
            return false
        }
    }

    private func fail(_ slot: ProgressSlot) {
        set(slot, .failedDirectoryUnchanged)
    }

    private func markUnrestored(_ slot: ProgressSlot) {
        set(slot, .failed)
    }

    private func succeed(_ slot: ProgressSlot) {
        set(slot, .idle)
    }

    private func set(_ slot: ProgressSlot, _ operation: Operation) {
        switch slot {
        case .sideload:
            sideloadOperation = operation
        case .indexRow(let id):
            operations[id] = operation
            publishIndex()
        }
    }

    /// 这一行能不能进用户插件目录。索引按钮和接受走同一处。
    private func directoryFit(for pluginID: String) -> DirectoryFit {
        guard let existing = loaded.first(where: { $0.id == pluginID }) else { return .install }
        guard existing.origin == .user else { return .blocked }
        if let bundleURL = existing.bundleURL, !isInsideUserDirectory(bundleURL) {
            return .blocked
        }
        return .replace(existing.bundleURL)
    }

    private func action(for record: PluginIndex.Record) -> RowAction {
        if operations[record.id] == .inProgress, let pinned = pinnedActions[record.id] {
            return pinned
        }
        guard PluginURLPolicy.isHTTPS(record.url),
              record.apiVersion == CanopyPluginXPCConstants.currentAPIVersion else {
            return .none
        }
        switch directoryFit(for: record.id) {
        case .install:
            return .install
        case .replace:
            return .replace
        case .blocked:
            return .none
        }
    }

    private func makeRows() -> [IndexRow] {
        indexRecords.map { record in
            IndexRow(
                id: record.id,
                name: record.name,
                description: record.description,
                version: record.version,
                action: action(for: record),
                operation: operations[record.id] ?? .idle
            )
        }
    }

    private func publishIndex() {
        guard case .records = indexBlock else { return }
        indexBlock = .records(makeRows())
    }

    private func isInsideUserDirectory(_ url: URL) -> Bool {
        let directory = userPluginDirectory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        return path == directory || path.hasPrefix(prefix)
    }

    private func sameLoaded(_ lhs: [LoadedPackage], _ rhs: [LoadedPackage]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (left, right) in zip(lhs, rhs) {
            if left.id != right.id
                || left.name != right.name
                || left.description != right.description
                || left.origin != right.origin
                || left.bundleURL != right.bundleURL {
                return false
            }
        }
        return true
    }

    private func runDirectoryChange(_ body: @escaping @MainActor () async -> Void) async {
        let previous = directoryChangeTail
        let next = Task { @MainActor in
            await previous?.value
            await body()
        }
        directoryChangeTail = next
        await next.value
        if directoryChangeTail == next {
            directoryChangeTail = nil
        }
    }
}
