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
    case unreadable
    case http(Int)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .unrecognizedRepository:
            return "仓库地址要写成 owner/repo，或 GitHub 仓库链接"
        case .missingManifest:
            return "这个提交的根目录没有可用的 canopy.json"
        case .missingRelease:
            return "这个提交没有对应的 Release，或 Release 里没有清单写的可执行文件"
        case .identifierTaken(let id):
            return "标识 \(id) 已经有插件在用"
        case .unsafeName:
            return "清单里的标识或可执行文件名不能包含路径"
        case .cannotStore:
            return "下载下来的程序写不进本机"
        case .unreadable:
            return "GitHub 的响应无法识别"
        case .http(let status):
            if status == 403 || status == 429 {
                return "GitHub 拒绝了这次请求。未登录的次数有限，过一会儿再试"
            }
            if status == 404 {
                return "找不到这个仓库或文件"
            }
            return "GitHub 返回 \(status)"
        case .network(let message):
            return "连不上 GitHub：\(message)"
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
        let bytes = try await bytes(from: asset)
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
        try store(bytes, tool: tool)
        displaceOtherIdentities(of: tool)
        SettingsStore.shared.update { settings in
            settings.installedExternalTools.removeAll {
                $0.id == tool.id || $0.repository.compare(tool.repository, options: .caseInsensitive) == .orderedSame
            }
            settings.installedExternalTools.append(tool)
        }
        Kernel.shared.installExternal(tool)
        requestDeclaredPermissions(tool.permissions)
        return tool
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

    private static func directory(id: String) -> URL {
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

    private func displaceOtherIdentities(of tool: InstalledExternalTool) {
        let previous = SettingsStore.shared.settings.installedExternalTools.filter {
            $0.repository.compare(tool.repository, options: .caseInsensitive) == .orderedSame && $0.id != tool.id
        }
        for old in previous {
            Kernel.shared.retireExternal(id: old.id)
            try? FileManager.default.removeItem(at: Self.directory(id: old.id))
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

    private func store(_ bytes: Data, tool: InstalledExternalTool) throws {
        let folder = Self.directory(id: tool.id)
        let destination = Self.localExecutable(id: tool.id, executable: tool.executable)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try bytes.write(to: destination, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: Self.EXECUTABLE_MODE],
                ofItemAtPath: destination.path
            )
        } catch {
            throw RemoteToolError.cannotStore
        }
        Self.clearQuarantine(at: destination)
    }

    private static func clearQuarantine(at url: URL) {
        url.path.withCString { path in
            QUARANTINE_ATTRIBUTE.withCString { name in
                _ = removexattr(path, name, 0)
            }
        }
    }

    private func bytes(from url: URL) async throws -> Data {
        try await data(from: url, acceptJSON: false)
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
