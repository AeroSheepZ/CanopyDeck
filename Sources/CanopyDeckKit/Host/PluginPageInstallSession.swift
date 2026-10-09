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
        case failedDirectoryUnchanged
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
                operationID: record.id,
                isSideload: false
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
            await self.performAccept(bundle: staged, expectedID: nil, operationID: "", isSideload: true)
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
                operationID: "",
                isSideload: true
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
        operationID: String,
        isSideload: Bool
    ) async {
        guard PluginURLPolicy.isHTTPS(url) else {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        guard let trace = await download(url) else {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        guard !trace.hops.isEmpty, trace.hops.allSatisfy(PluginURLPolicy.isHTTPS) else {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        if let expectedSHA256, !PluginIndex.digestMatches(trace.data, hex: expectedSHA256) {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        let data = trace.data
        guard let bundle = await Task.detached(priority: .userInitiated, operation: {
            PluginPackageArchive.bundle(fromZip: data)
        }).value else {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        await performAccept(
            bundle: bundle,
            expectedID: expectedID,
            operationID: operationID,
            isSideload: isSideload
        )
    }

    private func performAccept(
        bundle: URL,
        expectedID: String?,
        operationID: String,
        isSideload: Bool
    ) async {
        defer { PluginPackageArchive.discardStaging(enclosing: bundle) }
        guard let identity = PluginBundleManifest.identity(at: bundle) else {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        if let expectedID, identity.id != expectedID {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        guard identity.apiVersion == CanopyPluginXPCConstants.currentAPIVersion else {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        guard verifySignature(bundle, identity.id) else {
            fail(operationID: operationID, isSideload: isSideload)
            return
        }

        var replacingURL: URL?
        if let existing = loaded.first(where: { $0.id == identity.id }) {
            switch existing.origin {
            case .bundled, .development, nil:
                fail(operationID: operationID, isSideload: isSideload)
                return
            case .user:
                if let bundleURL = existing.bundleURL, !isInsideUserDirectory(bundleURL) {
                    fail(operationID: operationID, isSideload: isSideload)
                    return
                }
                replacingURL = existing.bundleURL
                let ended = await stopPlugin(identity.id)
                guard ended else {
                    fail(operationID: operationID, isSideload: isSideload)
                    return
                }
            }
        }
        let destination: URL
        do {
            destination = try writePackage(bundle)
        } catch {
            NSLog("CanopyDeck: 未能把插件包放进用户插件目录 %@", error.localizedDescription)
            fail(operationID: operationID, isSideload: isSideload)
            return
        }
        do {
            guard PluginQuarantine.clear(at: destination) else {
                throw CocoaError(.fileWriteUnknown)
            }
            if let replacingURL, replacingURL.standardizedFileURL != destination.standardizedFileURL {
                try FileManager.default.removeItem(at: replacingURL)
            }
            await beginLoad(destination)
            succeed(operationID: operationID, isSideload: isSideload)
        } catch {
            NSLog("CanopyDeck: 未能接受插件包 %@", error.localizedDescription)
            if replacingURL?.standardizedFileURL != destination.standardizedFileURL {
                try? FileManager.default.removeItem(at: destination)
            }
            fail(operationID: operationID, isSideload: isSideload)
            if let replacingURL, FileManager.default.fileExists(atPath: replacingURL.path) {
                await beginLoad(replacingURL)
            }
        }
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

    private func writePackage(_ bundle: URL) throws -> URL {
        let directory = userPluginDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(bundle.lastPathComponent, isDirectory: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: bundle)
        } else {
            try FileManager.default.copyItem(at: bundle, to: destination)
        }
        return destination
    }

    private func fail(operationID: String, isSideload: Bool) {
        if isSideload {
            sideloadOperation = .failedDirectoryUnchanged
        } else {
            operations[operationID] = .failedDirectoryUnchanged
            publishIndex()
        }
    }

    private func succeed(operationID: String, isSideload: Bool) {
        if isSideload {
            sideloadOperation = .idle
        } else {
            operations[operationID] = .idle
            publishIndex()
        }
    }

    private func action(for record: PluginIndex.Record) -> RowAction {
        if operations[record.id] == .inProgress, let pinned = pinnedActions[record.id] {
            return pinned
        }
        let https = PluginURLPolicy.isHTTPS(record.url)
        let apiMatches = record.apiVersion == CanopyPluginXPCConstants.currentAPIVersion
        guard https, apiMatches else { return .none }
        guard let match = loaded.first(where: { $0.id == record.id }) else { return .install }
        if match.origin == .user { return .replace }
        return .none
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
