import Darwin
import Foundation

/// 外部工具安装失败。文案给设置页直接显示。
public enum RemoteToolError: Error, Equatable, LocalizedError {
    case unrecognizedRepository
    case missingManifest
    case missingRelease
    case identifierTaken(String)
    case unsafeName
    case cannotStore
    case tooLarge(Int)
    case identityMismatch
    case noHello
    case updateIdentityMismatch
    case updateNoHello
    case updateKeptPrevious
    case unreadable
    case http(Int)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .unrecognizedRepository:
            return String(localized: "仓库地址要写成 owner/repo，或 GitHub 仓库链接", bundle: .module)
        case .missingManifest:
            return String(localized: "这个提交的根目录没有可用的 canopy.json", bundle: .module)
        case .missingRelease:
            return String(localized: "这个提交没有对应的 Release，或 Release 里没有清单写的可执行文件", bundle: .module)
        case .identifierTaken(let id):
            return String(localized: "标识 \(id) 已经有插件在用", bundle: .module)
        case .unsafeName:
            return String(localized: "清单里的标识或可执行文件名不能包含路径", bundle: .module)
        case .cannotStore:
            return String(localized: "下载下来的程序写不进本机", bundle: .module)
        case .tooLarge(let limit):
            return String(localized: "可执行文件超过 \(limit) 字节", bundle: .module)
        case .identityMismatch:
            return String(localized: "进程标识和清单不一致，已卸下", bundle: .module)
        case .noHello:
            return String(localized: "工具进程没有完成登记，已卸下", bundle: .module)
        case .updateIdentityMismatch:
            return String(localized: "进程标识和清单不一致，原来的版本还在", bundle: .module)
        case .updateNoHello:
            return String(localized: "工具进程没有完成登记，原来的版本还在", bundle: .module)
        case .updateKeptPrevious:
            return String(localized: "更新没有完成，原来的版本还在", bundle: .module)
        case .unreadable:
            return String(localized: "GitHub 的响应无法识别", bundle: .module)
        case .http(let status):
            if status == 403 || status == 429 {
                return String(localized: "GitHub 拒绝了这次请求。未登录的次数有限，过一会儿再试", bundle: .module)
            }
            if status == 404 {
                return String(localized: "找不到这个仓库或文件", bundle: .module)
            }
            return String(localized: "GitHub 返回 \(status)", bundle: .module)
        case .network(let message):
            return String(localized: "连不上 GitHub：\(message)", bundle: .module)
        }
    }
}

/// 搜索结果里的一个仓库。带 topic 不代表能安装，根目录没有清单时安装会失败。
public struct RemoteToolListing: Identifiable, Equatable, Sendable {
    public var owner: String
    public var name: String
    public var summary: String
    public var stars: Int

    public var repository: String { "\(owner)/\(name)" }
    public var id: String { repository }
}

/// 同一仓库更新前抄下的目录。安装改过记录或文件之后失败时，用这份抄本放回原来的版本。
@MainActor
private struct KeptExternalTools {
    let repository: String
    let root: URL
    let items: [Item]

    struct Item {
        let tool: InstalledExternalTool
        let copy: URL
        let disabled: Bool
    }

    func discard() {
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try? FileManager.default.removeItem(at: root)
    }

    /// 记录或可执行文件已经和抄本不一致时才放回。安装在下载阶段失败时不重启正在运行的进程。
    func restoreIfReplaced() -> Bool {
        let current = SettingsStore.shared.settings.installedExternalTools.filter { tool in
            tool.repository.compare(repository, options: .caseInsensitive) == .orderedSame
        }
        let previous = items.map(\.tool)
        let filesMissing = items.contains { item in
            !FileManager.default.fileExists(
                atPath: RemoteToolInstaller.localExecutable(id: item.tool.id, executable: item.tool.executable).path
            )
        }
        guard current != previous || filesMissing else { return false }
        let stale = current.filter { tool in !items.contains { $0.tool.id == tool.id } }
        for tool in stale where RemoteToolInstaller.isSafeComponent(tool.id) {
            Kernel.shared.retireExternal(id: tool.id)
            try? FileManager.default.removeItem(at: RemoteToolInstaller.directory(id: tool.id))
        }
        for item in items {
            let destination = RemoteToolInstaller.directory(id: item.tool.id)
            let staging = destination
                .deletingLastPathComponent()
                .appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(
                    at: staging.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if FileManager.default.fileExists(atPath: staging.path) {
                    try FileManager.default.removeItem(at: staging)
                }
                try FileManager.default.copyItem(at: item.copy, to: staging)
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
                } else {
                    try FileManager.default.moveItem(at: staging, to: destination)
                }
            } catch {
                try? FileManager.default.removeItem(at: staging)
                Kernel.shared.log("更新失败后没能放回 \(item.tool.name)")
                return false
            }
        }
        SettingsStore.shared.update { settings in
            settings.installedExternalTools.removeAll { tool in
                tool.repository.compare(repository, options: .caseInsensitive) == .orderedSame
            }
            for item in items {
                settings.installedExternalTools.append(item.tool)
                if item.disabled {
                    settings.disabledPluginIDs.insert(item.tool.id)
                } else {
                    settings.disabledPluginIDs.remove(item.tool.id)
                }
            }
        }
        for item in items {
            Kernel.shared.installExternal(item.tool)
        }
        Kernel.shared.log("更新没有完成，已留在原来的版本")
        return true
    }
}

/// 按设计文档第 7 节下载外部工具：topic 只用于发现，安装钉住默认分支当前提交，可执行文件只取指向该提交的 Release。
@MainActor
public final class RemoteToolInstaller {
    public static let shared = RemoteToolInstaller()

    /// GitHub topic。搜索用这个名字发现仓库，不靠它判断能不能装。
    public static let TOPIC = "canopydeck-plugin"
    static let SEARCH_PAGE_SIZE = 30
    static let SEARCH_REFRESH_INTERVAL: TimeInterval = 10 * 60
    static let TAG_PAGE_SIZE = 100
    static let TAG_PEEL_LIMIT = 20
    static let EXECUTABLE_MODE = 0o755
    /// 下载进宿主进程的可执行文件上限。超过就中止，避免整包进内存。
    static let MAX_EXECUTABLE_BYTES = 64 * 1024 * 1024
    static let USER_AGENT = "CanopyDeck"
    static let GITHUB_API_VERSION = "2022-11-28"
    static let EXTERNAL_DIRECTORY = "ExternalTools"
    static let QUARANTINE_ATTRIBUTE = "com.apple.quarantine"
    static let MANIFEST_FILE = "canopy.json"

    private var cachedListings: [RemoteToolListing] = []
    private var cachedAt: Date?
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    /// 按 topic 列出公开仓库。间隔内复用上次结果，避免未登录搜索很快被拒绝。
    public func listings(force: Bool) async throws -> [RemoteToolListing] {
        if !force, let cachedAt, Date().timeIntervalSince(cachedAt) < Self.SEARCH_REFRESH_INTERVAL {
            return cachedListings
        }
        let query = "topic:\(Self.TOPIC) fork:false archived:false"
        let url = try api("/search/repositories", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "per_page", value: String(Self.SEARCH_PAGE_SIZE)),
            URLQueryItem(name: "sort", value: "stars")
        ])
        let page: GitHubSearch = try await get(url)
        let listings = page.items.compactMap(Self.listing)
        cachedListings = listings
        cachedAt = Date()
        return listings
    }

    /// 解析地址，下载该提交的 Release，写入支持目录，并装进内核。已拒绝的权限不再打开系统设置。
    @discardableResult
    public func install(repository raw: String) async throws -> InstalledExternalTool {
        let parsed = try Self.repositoryParts(raw)
        let repo: GitHubRepository = try await get(try api("/repos/\(parsed.owner)/\(parsed.name)"))
        let branch = repo.defaultBranch
        let tip: GitHubCommit = try await get(try api("/repos/\(parsed.owner)/\(parsed.name)/commits/\(Self.escape(branch))"))
        let manifest = try await manifest(owner: parsed.owner, name: parsed.name, commit: tip.sha)
        guard Self.isSafeComponent(manifest.id), Self.isSafeComponent(manifest.executable) else {
            throw RemoteToolError.unsafeName
        }
        try refuseTakenIdentifier(manifest.id)
        let tag = try await matchingTag(owner: parsed.owner, name: parsed.name, commit: tip.sha)
        let asset = try await assetURL(owner: parsed.owner, name: parsed.name, tag: tag, executable: manifest.executable)
        let downloaded = try await downloadAsset(from: asset)
        defer { try? FileManager.default.removeItem(at: downloaded) }
        let tool = InstalledExternalTool(
            repository: repo.fullName,
            commit: tip.sha,
            id: manifest.id,
            name: manifest.name,
            executable: manifest.executable,
            permissions: manifest.permissions ?? [],
            serviceDependencies: manifest.serviceDependencies ?? [],
            publishesStatus: manifest.publishesStatus ?? false
        )
        try store(downloadedFile: downloaded, tool: tool)
        let displaced = SettingsStore.shared.settings.installedExternalTools.filter {
            $0.repository.compare(tool.repository, options: .caseInsensitive) == .orderedSame && $0.id != tool.id
        }
        SettingsStore.shared.update { settings in
            settings.installedExternalTools.removeAll {
                $0.id == tool.id || $0.repository.compare(tool.repository, options: .caseInsensitive) == .orderedSame
            }
            settings.installedExternalTools.append(tool)
        }
        for old in displaced where Self.isSafeComponent(old.id) {
            Kernel.shared.retireExternal(id: old.id)
            try? FileManager.default.removeItem(at: Self.directory(id: old.id))
        }
        Kernel.shared.installExternal(tool)
        if let plugin = Kernel.shared.plugins.first(where: { $0.id == tool.id }) as? ExternalToolPlugin,
           plugin.executableURL != nil,
           plugin.hasRunningSession {
            try await plugin.confirmIdentity()
        }
        requestDeclaredPermissions(tool.permissions)
        return tool
    }

    /// 地址指向已经装过的仓库时，返回那条记录。解析不了就当没有。
    public func installedTool(matching raw: String) -> InstalledExternalTool? {
        guard let parts = try? Self.repositoryParts(raw) else { return nil }
        let full = "\(parts.owner)/\(parts.name)"
        return SettingsStore.shared.settings.installedExternalTools.first {
            $0.repository.compare(full, options: .caseInsensitive) == .orderedSame
        }
    }

    /// 默认分支还停在已安装的提交时不下载。有新提交时走和安装相同的替换。
    /// 替换碰过原来的文件之后又失败时，把原来的版本放回去。
    public func update(repository raw: String) async throws -> InstalledExternalTool? {
        let parsed = try Self.repositoryParts(raw)
        let repo: GitHubRepository = try await get(try api("/repos/\(parsed.owner)/\(parsed.name)"))
        let tip: GitHubCommit = try await get(try api("/repos/\(parsed.owner)/\(parsed.name)/commits/\(Self.escape(repo.defaultBranch))"))
        let current = SettingsStore.shared.settings.installedExternalTools.contains { tool in
            tool.repository.compare(repo.fullName, options: .caseInsensitive) == .orderedSame && tool.commit == tip.sha
        }
        if current { return nil }
        let kept = try keepInstalledCopies(repository: repo.fullName)
        defer { kept.discard() }
        do {
            return try await install(repository: repo.fullName)
        } catch {
            if kept.restoreIfReplaced() {
                throw Self.keptPreviousVersion(error)
            }
            throw error
        }
    }

    /// 更新前抄下同一仓库已经装上的目录。安装还没改这些文件时，失败不用动正在运行的进程。
    private func keepInstalledCopies(repository: String) throws -> KeptExternalTools {
        let tools = SettingsStore.shared.settings.installedExternalTools.filter { tool in
            tool.repository.compare(repository, options: .caseInsensitive) == .orderedSame
                && Self.isSafeComponent(tool.id)
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CanopyDeck-\(UUID().uuidString)", isDirectory: true)
        guard !tools.isEmpty else {
            return KeptExternalTools(repository: repository, root: root, items: [])
        }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let disabled = SettingsStore.shared.settings.disabledPluginIDs
            var items: [KeptExternalTools.Item] = []
            for tool in tools {
                let source = Self.directory(id: tool.id)
                guard FileManager.default.fileExists(atPath: source.path) else { continue }
                let copy = root.appendingPathComponent(tool.id, isDirectory: true)
                try FileManager.default.copyItem(at: source, to: copy)
                items.append(KeptExternalTools.Item(
                    tool: tool,
                    copy: copy,
                    disabled: disabled.contains(tool.id)
                ))
            }
            return KeptExternalTools(repository: repository, root: root, items: items)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw RemoteToolError.cannotStore
        }
    }

    private static func keptPreviousVersion(_ error: Error) -> RemoteToolError {
        switch error as? RemoteToolError {
        case .identityMismatch:
            return .updateIdentityMismatch
        case .noHello:
            return .updateNoHello
        default:
            return .updateKeptPrevious
        }
    }

    public static func localExecutable(id: String, executable: String) -> URL {
        directory(id: id).appendingPathComponent(executable)
    }

    public static func isSafeComponent(_ value: String) -> Bool {
        guard !value.isEmpty, value != ".", value != ".." else { return false }
        return value.allSatisfy { character in
            character.isLetter || character.isNumber || character == "-" || character == "_" || character == "."
        }
    }

    static func repositoryParts(_ raw: String) throws -> (owner: String, name: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: String
        if let url = URL(string: trimmed), let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" {
            body = url.path
        } else if trimmed.lowercased().hasPrefix("github.com/") {
            body = String(trimmed.dropFirst("github.com/".count))
        } else {
            body = trimmed
        }
        let parts = body.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard parts.count >= 2 else { throw RemoteToolError.unrecognizedRepository }
        var name = parts[1]
        if name.hasSuffix(".git") {
            name.removeLast(".git".count)
        }
        let owner = parts[0]
        guard isSafeComponent(owner), isSafeComponent(name) else {
            throw RemoteToolError.unrecognizedRepository
        }
        return (owner, name)
    }

    static func directory(id: String) -> URL {
        HostPaths.root()
            .appendingPathComponent(EXTERNAL_DIRECTORY, isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    private static func listing(_ item: GitHubRepo) -> RemoteToolListing? {
        guard let parts = try? repositoryParts(item.fullName) else { return nil }
        return RemoteToolListing(
            owner: parts.owner,
            name: parts.name,
            summary: item.description ?? "",
            stars: item.stargazersCount
        )
    }

    private func refuseTakenIdentifier(_ id: String) throws {
        guard let existing = Kernel.shared.plugins.first(where: { $0.id == id }) else { return }
        guard (existing as? ExternalToolPlugin)?.executableURL != nil else {
            throw RemoteToolError.identifierTaken(id)
        }
    }

    private func requestDeclaredPermissions(_ names: [String]) {
        for name in names {
            guard let type = PermissionType(rawValue: name), type.isConsumedByCurrentBuild else { continue }
            switch type {
            case .accessibility:
                if !PermissionManager.shared.isAccessibilityGranted {
                    PermissionManager.shared.requestAccessibility()
                }
            case .finderAutomation:
                if PermissionManager.probeFinderAutomation() == .notDetermined {
                    PermissionManager.shared.requestFinderAutomation()
                }
            case .screenCapture:
                break
            }
        }
    }

    private func manifest(owner: String, name: String, commit: String) async throws -> CanopyManifest {
        let url = try api("/repos/\(owner)/\(name)/contents/\(Self.MANIFEST_FILE)", query: [
            URLQueryItem(name: "ref", value: commit)
        ])
        let file: GitHubContent
        do {
            file = try await get(url)
        } catch RemoteToolError.http(404) {
            throw RemoteToolError.missingManifest
        }
        guard file.encoding == "base64",
              let data = Data(base64Encoded: file.content, options: .ignoreUnknownCharacters) else {
            throw RemoteToolError.missingManifest
        }
        guard let manifest = try? JSONDecoder().decode(CanopyManifest.self, from: data),
              !manifest.id.isEmpty, !manifest.name.isEmpty, !manifest.executable.isEmpty else {
            throw RemoteToolError.missingManifest
        }
        return manifest
    }

    private func matchingTag(owner: String, name: String, commit: String) async throws -> String {
        let tags: [GitHubTag] = try await get(try api("/repos/\(owner)/\(name)/tags", query: [
            URLQueryItem(name: "per_page", value: String(Self.TAG_PAGE_SIZE))
        ]))
        if let direct = tags.first(where: { $0.commit.sha == commit }) {
            return direct.name
        }
        var peeled = 0
        var seen: Set<String> = []
        if let latest = try await latestRelease(owner: owner, name: name) {
            seen.insert(latest.tagName)
            peeled += 1
            if try await commitSHA(owner: owner, name: name, ref: latest.tagName) == commit {
                return latest.tagName
            }
        }
        for tag in tags {
            if peeled >= Self.TAG_PEEL_LIMIT { break }
            if seen.contains(tag.name) { continue }
            peeled += 1
            if try await commitSHA(owner: owner, name: name, ref: tag.name) == commit {
                return tag.name
            }
        }
        throw RemoteToolError.missingRelease
    }

    private func latestRelease(owner: String, name: String) async throws -> GitHubRelease? {
        do {
            return try await get(try api("/repos/\(owner)/\(name)/releases/latest"))
        } catch RemoteToolError.http(404) {
            return nil
        }
    }

    private func commitSHA(owner: String, name: String, ref: String) async throws -> String {
        let commit: GitHubCommit = try await get(try api("/repos/\(owner)/\(name)/commits/\(Self.escape(ref))"))
        return commit.sha
    }

    private func assetURL(owner: String, name: String, tag: String, executable: String) async throws -> URL {
        let release: GitHubRelease = try await get(
            try api("/repos/\(owner)/\(name)/releases/tags/\(Self.escape(tag))")
        )
        guard let asset = release.assets.first(where: { $0.name == executable }) else {
            throw RemoteToolError.missingRelease
        }
        return asset.browserDownloadUrl
    }

    /// 先把下载文件准备好，再换上原来的可执行文件。换上失败时旧文件还在。
    private func store(downloadedFile: URL, tool: InstalledExternalTool) throws {
        let destination = Self.localExecutable(id: tool.id, executable: tool.executable)
        let folder = destination.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.setAttributes(
                [.posixPermissions: Self.EXECUTABLE_MODE],
                ofItemAtPath: downloadedFile.path
            )
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: downloadedFile)
            } else {
                try FileManager.default.moveItem(at: downloadedFile, to: destination)
            }
        } catch {
            throw RemoteToolError.cannotStore
        }
        Self.clearQuarantine(at: destination)
    }

    private func downloadAsset(from url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.setValue(Self.USER_AGENT, forHTTPHeaderField: "User-Agent")
        return try await BoundedAssetDownload.fetch(request, limit: Int64(Self.MAX_EXECUTABLE_BYTES))
    }

    private static func clearQuarantine(at url: URL) {
        url.path.withCString { path in
            QUARANTINE_ATTRIBUTE.withCString { name in
                _ = removexattr(path, name, 0)
            }
        }
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        let payload = try await data(from: url, acceptJSON: true)
        do {
            return try decoder.decode(T.self, from: payload)
        } catch {
            throw RemoteToolError.unreadable
        }
    }

    private func data(from url: URL, acceptJSON: Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(Self.USER_AGENT, forHTTPHeaderField: "User-Agent")
        if acceptJSON {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue(Self.GITHUB_API_VERSION, forHTTPHeaderField: "X-GitHub-Api-Version")
        }
        do {
            let (payload, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                throw RemoteToolError.http(status)
            }
            return payload
        } catch let error as RemoteToolError {
            throw error
        } catch {
            throw RemoteToolError.network(error.localizedDescription)
        }
    }

    private func api(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = path.hasPrefix("/") ? path : "/" + path
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else { throw RemoteToolError.unrecognizedRepository }
        return url
    }

    private static func escape(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// 仓库根上的安装清单。字段解释在设计文档第 7 节，缺省数组按空处理。
private struct CanopyManifest: Decodable {
    var id: String
    var name: String
    var executable: String
    var permissions: [String]?
    var serviceDependencies: [String]?
    var publishesStatus: Bool?
}

private struct GitHubSearch: Decodable {
    var items: [GitHubRepo]
}

private struct GitHubRepo: Decodable {
    var fullName: String
    var description: String?
    var stargazersCount: Int
}

private struct GitHubRepository: Decodable {
    var fullName: String
    var defaultBranch: String
}

private struct GitHubCommit: Decodable {
    var sha: String
}

private struct GitHubTag: Decodable {
    var name: String
    var commit: GitHubCommit
}

private struct GitHubRelease: Decodable {
    var tagName: String
    var assets: [GitHubAsset]
}

private struct GitHubAsset: Decodable {
    var name: String
    var browserDownloadUrl: URL
}

private struct GitHubContent: Decodable {
    var content: String
    var encoding: String
}

/// 把 Release 资源下到临时文件。写出的字节或响应头里的长度超过上限就取消。
private final class BoundedAssetDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let limit: Int64
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var keptFile: URL?
    private var rejectedForSize = false
    private var didResume = false

    private init(limit: Int64) {
        self.limit = limit
    }

    static func fetch(_ request: URLRequest, limit: Int64) async throws -> URL {
        let downloader = BoundedAssetDownload(limit: limit)
        let session = URLSession(configuration: .ephemeral, delegate: downloader, delegateQueue: nil)
        return try await withCheckedThrowingContinuation { continuation in
            downloader.lock.lock()
            downloader.continuation = continuation
            downloader.session = session
            downloader.lock.unlock()
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let expectedTooBig = totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite > limit
        guard totalBytesWritten > limit || expectedTooBig else { return }
        lock.lock()
        rejectedForSize = true
        lock.unlock()
        downloadTask.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { return }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: kept)
        } catch {
            finish(.failure(RemoteToolError.cannotStore))
            return
        }
        lock.lock()
        keptFile = kept
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let rejected = rejectedForSize
        let kept = keptFile
        lock.unlock()
        if rejected {
            if let kept {
                try? FileManager.default.removeItem(at: kept)
            }
            finish(.failure(RemoteToolError.tooLarge(Int(limit))))
            return
        }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        if let error {
            if let kept {
                try? FileManager.default.removeItem(at: kept)
            }
            if status != 0, !(200..<300).contains(status) {
                finish(.failure(RemoteToolError.http(status)))
            } else {
                finish(.failure(RemoteToolError.network(error.localizedDescription)))
            }
            return
        }
        guard (200..<300).contains(status), let kept else {
            finish(.failure(status == 0 ? RemoteToolError.network(String(localized: "下载没有完成", bundle: .module)) : RemoteToolError.http(status)))
            return
        }
        guard let size = Self.fileSize(at: kept) else {
            try? FileManager.default.removeItem(at: kept)
            finish(.failure(RemoteToolError.cannotStore))
            return
        }
        if size > limit {
            try? FileManager.default.removeItem(at: kept)
            finish(.failure(RemoteToolError.tooLarge(Int(limit))))
            return
        }
        finish(.success(kept))
    }

    private static func fileSize(at url: URL) -> Int64? {
        guard let raw = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] else { return nil }
        if let number = raw as? NSNumber {
            return number.int64Value
        }
        if let int = raw as? Int {
            return Int64(int)
        }
        return nil
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        guard !didResume else {
            lock.unlock()
            return
        }
        didResume = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.finishTasksAndInvalidate()
        continuation?.resume(with: result)
    }
}
