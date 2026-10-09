import Foundation
import Darwin

/// 包内身份。装载前能读到的是 Info.plist 里的插件 ID 与 `PluginAPIVersion`。
struct PluginBundleIdentity: Equatable, Sendable {
    var id: String
    var apiVersion: Int
}

enum PluginBundleManifest {
    static func identity(at bundle: URL) -> PluginBundleIdentity? {
        let plistURL = bundle.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: plistURL) else { return nil }
        guard let id = plist["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        guard let apiVersion = plist["PluginAPIVersion"] as? NSNumber else { return nil }
        return PluginBundleIdentity(id: id, apiVersion: apiVersion.intValue)
    }
}

/// 下载得到的是一份 zip。摘要对着这包字节。解开后里面要有一个 `.canopyplugin`。
enum PluginPackageArchive {
    static func bundle(fromZip data: Data) -> URL? {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopydeck-zip-\(UUID().uuidString)", isDirectory: true)
        let zipURL = root.appendingPathComponent("package.zip")
        let unpacked = root.appendingPathComponent("unpacked", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: zipURL)
            try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        } catch {
            NSLog("CanopyDeck: 无法准备插件包临时目录 %@", error.localizedDescription)
            return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-xk", zipURL.path, unpacked.path]
        do {
            try process.run()
        } catch {
            NSLog("CanopyDeck: 无法解压插件包 %@", error.localizedDescription)
            try? FileManager.default.removeItem(at: root)
            return nil
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            NSLog("CanopyDeck: 插件包解压失败 %d", process.terminationStatus)
            try? FileManager.default.removeItem(at: root)
            return nil
        }
        guard let bundle = findBundle(in: unpacked) else {
            NSLog("CanopyDeck: 插件包里没有 .canopyplugin")
            try? FileManager.default.removeItem(at: root)
            return nil
        }
        return bundle
    }

    /// 核对用的副本放在临时目录，不改用户插件目录里的原件。
    static func stageCopy(of source: URL) -> URL? {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopydeck-stage-\(UUID().uuidString)", isDirectory: true)
        let destination = root.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
            return destination
        } catch {
            NSLog("CanopyDeck: 无法复制待核对的插件包 %@", error.localizedDescription)
            return nil
        }
    }

    /// 删掉包在临时目录里的那一层核对目录（`canopydeck-zip-` 或 `canopydeck-stage-`）。
    /// 不碰临时目录本身，也不碰用户插件目录。
    static func discardStaging(enclosing bundle: URL) {
        let temporary = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let prefix = temporary.hasSuffix("/") ? temporary : temporary + "/"
        var current = bundle.deletingLastPathComponent()
        while current.standardizedFileURL.path.hasPrefix(prefix) {
            let name = current.lastPathComponent
            if name.hasPrefix("canopydeck-zip-") || name.hasPrefix("canopydeck-stage-") {
                try? FileManager.default.removeItem(at: current)
                return
            }
            let parent = current.deletingLastPathComponent()
            if parent.standardizedFileURL.path == current.standardizedFileURL.path { return }
            current = parent
        }
    }

    private static func findBundle(in directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        for case let url as URL in enumerator {
            guard url.pathExtension == "canopyplugin" else { continue }
            guard let isDirectory = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory else {
                continue
            }
            if isDirectory { return url }
        }
        return nil
    }
}

/// 接受进用户插件目录的那一份副本。隔离属性设为空，不沿用下载或复制带来的值。
enum PluginQuarantine {
    static let ATTRIBUTE = "com.apple.quarantine"

    /// 把隔离属性设为空。设不成时返回 false，调用方不得把包放进用户插件目录。
    static func clear(at url: URL) -> Bool {
        let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return setxattr(path, ATTRIBUTE, "", 0, 0, 0)
        }
        guard result == 0, isEmpty(at: url) else {
            NSLog("CanopyDeck: 无法把插件包隔离属性设为空 %@", url.path)
            return false
        }
        return true
    }

    static func isEmpty(at url: URL) -> Bool {
        let length = url.withUnsafeFileSystemRepresentation { path -> Int in
            guard let path else { return -1 }
            return getxattr(path, ATTRIBUTE, nil, 0, 0, 0)
        }
        return length == 0
    }
}

/// 只接受 HTTPS。跳到非 HTTPS 时不把字节交回去。
final class PluginHTTPSClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var rejected = false
    private var hops: [URL] = []

    func fetch(from url: URL) async -> PluginDownloadTrace? {
        guard PluginURLPolicy.isHTTPS(url) else { return nil }
        lock.withLock {
            rejected = false
            hops = [url]
        }

        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: url)
            let (bad, recorded) = lock.withLock { (rejected, hops) }
            guard !bad,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }
            return PluginDownloadTrace(hops: recorded, data: data)
        } catch {
            return nil
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard let next = request.url, PluginURLPolicy.isHTTPS(next) else {
            rejected = true
            completionHandler(nil)
            return
        }
        hops.append(next)
        completionHandler(request)
    }
}
