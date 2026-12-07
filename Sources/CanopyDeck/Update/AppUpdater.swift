import AppKit
import CryptoKit
import Darwin
import Foundation
import CanopyDeckKit

/// 正式包询问更新的间隔。
enum AppUpdateSchedule {
    static let CHECK_INTERVAL: TimeInterval = 6 * 60 * 60
}

/// 下载中途断开时的重试次数。
enum AppUpdateDownload {
    static let MAX_ATTEMPTS = 3
}

/// 按顺序询问最新一版。先源码仓库，再安装包仓库。
/// 第一份比本机新的清单即采用。更旧的清单不代表已经最新，继续问下一处。
enum AppUpdateFeed {
    static let LATEST_URLS: [URL] = [
        URL(string: "https://github.com/AeroSheepZ/CanopyDeck/releases/latest/download/appcast.json")!,
        URL(string: "https://github.com/AeroSheepZ/CanopyDeckReleases/releases/latest/download/appcast.json")!,
    ]
}

/// 发布脚本用来签名 zip 的公钥。私钥不在仓库里。
enum AppUpdateSignature {
    static let PUBLIC_KEY_BASE64 = "vJPcfIQuZ0bBnajTLE7uRgJWi4IkyGFTIVktMZXpFOM="
}

enum AppLaunchArgument {
    static let finishInstall = "--finish-install"
    static let trashSource = "--trash-source"
    static let reopenSettings = "--reopen-settings"
}

/// 正式包检查 feed、下载 zip、校验后替换自己并重新打开。
@MainActor
final class AppUpdater {
    static let shared = AppUpdater()

    private var timer: Timer?
    private var installTask: Task<Void, Never>?
    private var checking = false
    private var pending: Appcast?

    func startSchedule() {
        guard AppVersion.isRelease else { return }
        check(manual: false)
        let timer = Timer(timeInterval: AppUpdateSchedule.CHECK_INTERVAL, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.check(manual: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check(manual: Bool) {
        guard AppVersion.isRelease else { return }
        Task { await self.fetch(manual: manual) }
    }

    func begin() {
        guard installTask == nil else { return }
        installTask = Task {
            await self.install()
            self.installTask = nil
        }
    }

    private func fetch(manual: Bool) async {
        guard !checking, installTask == nil else { return }
        checking = true
        defer { checking = false }
        if manual {
            ShellUpdateCenter.shared.beginManualCheck()
        }
        var selected: Appcast?
        var sawEqual = false
        for url in AppUpdateFeed.LATEST_URLS {
            do {
                let cast = try await Appcast.load(from: url)
                guard let remote = AppVersionTriple.parse(cast.version),
                      let local = AppVersionTriple.parse(AppVersion.short) else {
                    continue
                }
                if remote.isNewer(than: local) {
                    selected = cast
                    break
                }
                if remote.parts == local.parts {
                    sawEqual = true
                }
            } catch {
                continue
            }
        }
        if let selected {
            pending = selected
            ShellUpdateCenter.shared.noteAvailable(selected.version)
            return
        }
        guard installTask == nil else {
            if case .checking = ShellUpdateCenter.shared.phase {
                ShellUpdateCenter.shared.finishManualCheck(.none)
            }
            return
        }
        if case .downloading = ShellUpdateCenter.shared.phase { return }
        // 至少有一处清单与本机版本相同，才算没有更新。只看到更旧的清单不算。
        if sawEqual {
            if manual {
                ShellUpdateCenter.shared.finishManualCheck(.current)
            } else {
                ShellUpdateCenter.shared.noteIdle()
            }
            pending = nil
            return
        }
        if manual {
            ShellUpdateCenter.shared.finishManualCheck(.unavailable)
        }
    }

    private func install() async {
        let center = ShellUpdateCenter.shared
        guard AppVersion.isRelease else { return }
        guard DiskImageInstaller.isInstalled(Bundle.main.bundleURL) else {
            center.noteFailed(String(localized: "请先安装到应用程序文件夹", bundle: .module))
            return
        }
        guard let cast = pending else {
            center.noteFailed(String(localized: "没有可安装的更新", bundle: .module))
            return
        }
        center.noteProgress(-1)
        do {
            let zip = try await download(cast)
            let staged = try unpack(zip)
            try replace(stagedApp: staged)
            let reopen = MenuBarShell.settingsVisible
            try AppRelaunch.spawn(
                app: Bundle.main.bundleURL,
                arguments: reopen ? [AppLaunchArgument.reopenSettings] : []
            )
            NSApp.terminate(nil)
        } catch let failure as AppUpdateFailure {
            center.noteFailed(failure.errorDescription ?? String(localized: "下载失败", bundle: .module))
        } catch {
            center.noteFailed(String(localized: "下载失败", bundle: .module))
        }
    }

    private func download(_ cast: Appcast) async throws -> URL {
        let directory = try stageDirectory()
        let zip = directory.appendingPathComponent("CanopyDeck-macos.zip")
        var lastError: Error = AppUpdateFailure(String(localized: "下载失败", bundle: .module))
        for attempt in 0..<AppUpdateDownload.MAX_ATTEMPTS {
            if attempt > 0 {
                try await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
            }
            do {
                try await AppUpdateTransfer.download(cast.zipURL, to: zip) { fraction in
                    ShellUpdateCenter.shared.noteProgress(fraction)
                }
                let data = try Data(contentsOf: zip)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard digest.caseInsensitiveCompare(cast.zipSHA256) == .orderedSame else {
                    throw AppUpdateFailure(String(localized: "校验失败", bundle: .module))
                }
                guard let signature = Data(base64Encoded: cast.zipSignature),
                      let keyData = Data(base64Encoded: AppUpdateSignature.PUBLIC_KEY_BASE64),
                      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
                      key.isValidSignature(signature, for: data) else {
                    throw AppUpdateFailure(String(localized: "校验失败", bundle: .module))
                }
                return zip
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: zip)
            }
        }
        throw lastError
    }

    private func unpack(_ zip: URL) throws -> URL {
        let directory = try stageDirectory()
        let unpacked = directory.appendingPathComponent("unpacked")
        try? FileManager.default.removeItem(at: unpacked)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let result = try AppCommand.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        guard result.status == 0 else { throw AppUpdateFailure(String(localized: "无法解压更新", bundle: .module)) }
        let app = unpacked.appendingPathComponent("CanopyDeck.app")
        guard FileManager.default.fileExists(atPath: app.path) else {
            throw AppUpdateFailure(String(localized: "更新包里没有应用", bundle: .module))
        }
        let verify = try AppCommand.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard verify.status == 0 else { throw AppUpdateFailure(String(localized: "签名无效", bundle: .module)) }
        let incoming = try AppCommand.signer(of: app)
        let current = try AppCommand.signer(of: Bundle.main.bundleURL)
        guard incoming == current else { throw AppUpdateFailure(String(localized: "签名不一致", bundle: .module)) }
        return app
    }

    private func replace(stagedApp: URL) throws {
        let bundle = Bundle.main.bundleURL
        guard DiskImageInstaller.replaceBundle(at: bundle, with: stagedApp) else {
            throw AppUpdateFailure(String(localized: "无法替换当前应用", bundle: .module))
        }
        let stageRoot = stagedApp.deletingLastPathComponent().deletingLastPathComponent()
        if stageRoot.lastPathComponent == ".canopydeck-update" || stageRoot.lastPathComponent == "update" {
            try? FileManager.default.removeItem(at: stageRoot)
        }
    }

    private func stageDirectory() throws -> URL {
        let parent = Bundle.main.bundleURL.deletingLastPathComponent()
        if AppCommand.isWritable(parent) {
            let directory = parent.appendingPathComponent(".canopydeck-update")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }
        let caches = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = caches.appendingPathComponent("CanopyDeck/update")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

struct Appcast: Decodable {
    var version: String
    var build: Int
    var notes: String
    var zipURL: URL
    var zipSize: Int
    var zipSHA256: String
    var zipSignature: String

    static func load(from url: URL) async throws -> Appcast {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw AppUpdateFailure(String(localized: "暂时无法检查更新", bundle: .module))
        }
        return try JSONDecoder().decode(Appcast.self, from: data)
    }
}

struct AppVersionTriple {
    var parts: [Int]

    static func parse(_ raw: String) -> AppVersionTriple? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") { text.removeFirst() }
        if let dash = text.firstIndex(of: "-") {
            text = String(text[..<dash])
        }
        let numbers = text.split(separator: ".").map { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 != nil }) else { return nil }
        return AppVersionTriple(parts: numbers.compactMap { $0 })
    }

    func isNewer(than other: AppVersionTriple) -> Bool {
        for (lhs, rhs) in zip(parts, other.parts) where lhs != rhs {
            return lhs > rhs
        }
        return false
    }
}

struct AppUpdateFailure: Error, LocalizedError {
    var errorDescription: String?
    init(_ description: String) { self.errorDescription = description }
}

enum AppCommand {
    struct Signer: Equatable {
        var team: String
        var authority: String
    }

    /// 输出先落到临时文件。管道要等进程退出才读的话，写满之后子进程和这里会互相卡住。
    static func run(_ launchPath: String, _ arguments: [String]) throws -> (status: Int32, output: String, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let errorURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)
        let outputHandle = try FileHandle(forWritingTo: outputURL)
        let errorHandle = try FileHandle(forWritingTo: errorURL)
        process.standardOutput = outputHandle
        process.standardError = errorHandle
        defer {
            try? outputHandle.close()
            try? errorHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
            try? FileManager.default.removeItem(at: errorURL)
        }
        try process.run()
        process.waitUntilExit()
        try outputHandle.close()
        try errorHandle.close()
        let outputText = String(data: (try? Data(contentsOf: outputURL)) ?? Data(), encoding: .utf8) ?? ""
        let errorText = String(data: (try? Data(contentsOf: errorURL)) ?? Data(), encoding: .utf8) ?? ""
        return (process.terminationStatus, outputText, errorText)
    }

    static func signer(of app: URL) throws -> Signer {
        // 单层 -dv 不打印 Authority。本地开发证书的 TeamIdentifier 又是 not set，会被当成没有身份。
        let result = try run("/usr/bin/codesign", ["-dvvv", app.path])
        let text = result.error.isEmpty ? result.output : result.error
        var team = ""
        var authority = ""
        for line in text.split(separator: "\n") {
            if let value = line.drop(prefix: "TeamIdentifier="), value != "not set" {
                team = String(value)
            }
            if authority.isEmpty, let value = line.drop(prefix: "Authority=") {
                authority = String(value)
            }
        }
        guard !team.isEmpty || !authority.isEmpty else {
            throw AppUpdateFailure(String(localized: "无法确认签名身份", bundle: .module))
        }
        return Signer(team: team, authority: authority)
    }

    static func isWritable(_ directory: URL) -> Bool {
        let probe = directory.appendingPathComponent(".canopydeck-write-probe")
        do {
            try Data().write(to: probe)
            try FileManager.default.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }
}

private extension Substring {
    func drop(prefix: String) -> Substring? {
        guard hasPrefix(prefix) else { return nil }
        return dropFirst(prefix.count)
    }
}

enum AppUpdateTransfer {
    static func download(_ url: URL, to destination: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: destination)
        let watcher = DownloadWatcher(destination: destination, progress: progress)
        let session = URLSession(configuration: .default, delegate: watcher, delegateQueue: nil)
        watcher.session = session
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            watcher.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }
}

private final class DownloadWatcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destination: URL
    let progress: @MainActor (Double) -> Void
    var continuation: CheckedContinuation<Void, Error>?
    var session: URLSession?
    private var resumed = false

    init(destination: URL, progress: @escaping @MainActor (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let fraction = totalBytesExpectedToWrite > 0
            ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            : -1
        let report = progress
        Task { @MainActor in report(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            finish(.failure(AppUpdateFailure(String(localized: "下载失败", bundle: .module))))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
            return
        }
        if let http = task.response as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: destination)
            finish(.failure(AppUpdateFailure(String(localized: "下载失败", bundle: .module))))
            return
        }
        guard FileManager.default.fileExists(atPath: destination.path) else {
            finish(.failure(AppUpdateFailure(String(localized: "下载失败", bundle: .module))))
            return
        }
        finish(.success(()))
    }

    private func finish(_ result: Result<Void, Error>) {
        guard !resumed else { return }
        resumed = true
        continuation?.resume(with: result)
        continuation = nil
        session?.finishTasksAndInvalidate()
        session = nil
    }
}

enum AppRelaunch {
    static func spawn(app: URL, arguments: [String]) throws {
        let appQuoted = shellQuote(app.path)
        let open: String
        if arguments.isEmpty {
            open = "open \(appQuoted)"
        } else {
            let args = arguments.map(shellQuote).joined(separator: " ")
            open = "open \(appQuoted) --args \(args)"
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; \(open)"
        var pidOut: pid_t = 0
        let argv0 = strdup("/bin/sh")
        let argv1 = strdup("-c")
        let argv2 = strdup(script)
        defer {
            free(argv0)
            free(argv1)
            free(argv2)
        }
        var argv: [UnsafeMutablePointer<CChar>?] = [argv0, argv1, argv2, nil]
        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else { throw AppUpdateFailure(String(localized: "无法重新打开", bundle: .module)) }
        defer { posix_spawnattr_destroy(&attr) }
        guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID)) == 0 else {
            throw AppUpdateFailure(String(localized: "无法重新打开", bundle: .module))
        }
        let spawned = posix_spawn(&pidOut, "/bin/sh", nil, &attr, &argv, environ)
        guard spawned == 0 else { throw AppUpdateFailure(String(localized: "无法重新打开", bundle: .module)) }
    }

    private static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
