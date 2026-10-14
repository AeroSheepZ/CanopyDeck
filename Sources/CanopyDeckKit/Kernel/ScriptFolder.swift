import CanopyToolWire
import Foundation

/// Raycast 脚本命令的标题。没有 `@raycast.title` 就不是这种脚本。
public enum RaycastScriptHeader {
    public static func title(in source: String) -> String? {
        for line in source.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            let prefix = "# @raycast.title"
            guard text.hasPrefix(prefix) else { continue }
            let value = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        return nil
    }
}

/// SwiftBar / xbar 的标准输出。第一行是状态，`---` 之后是菜单。
public enum SwiftBarOutput {
    public struct MenuItem: Equatable, Sendable {
        public var title: String
        public var shell: String?
        public var parameters: [String]
    }

    public static func parse(_ text: String) -> (status: String, items: [MenuItem]) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let status = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let separator = lines.firstIndex(of: "---") else {
            return (status, [])
        }
        let items = lines.suffix(from: lines.index(after: separator)).compactMap { line -> MenuItem? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("---") else { return nil }
            let parts = trimmed.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let title = parts[0].trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return nil }
            var shell: String?
            var parameters: [String] = []
            if parts.count > 1 {
                for token in parts[1].split(separator: " ") {
                    let pair = token.split(separator: "=", maxSplits: 1).map(String.init)
                    guard pair.count == 2 else { continue }
                    if pair[0] == "bash" || pair[0] == "shell" {
                        shell = pair[1]
                    } else if pair[0].hasPrefix("param") {
                        parameters.append(pair[1])
                    }
                }
            }
            return MenuItem(title: title, shell: shell, parameters: parameters)
        }
        return (status, items)
    }
}

/// 扫描插件文件夹。每个脚本在自己的进程里跑。
@MainActor
public final class ScriptFolderPlugin: CanopyPlugin {
    public static let PLUGIN_ID = "com.canopydeck.plugin.scripts"
    public static let SCRIPT_FILE_MODE: NSNumber = 0o755
    private nonisolated static let DEFAULT_REFRESH_SECONDS: TimeInterval = 5

    public let id = PLUGIN_ID
    public let displayName = "脚本"
    private let directories: [URL]
    private var kernel: Kernel?
    private var sources: [DispatchSourceFileSystemObject] = []
    private var timers: [String: Timer] = [:]
    private var generation = 0

    public init(directories: [URL]? = nil) {
        self.directories = directories ?? [CanopySupportPaths.pluginsDirectory()]
    }

    public func activate(_ kernel: Kernel) {
        self.kernel = kernel
        kernel.setStatusExpected(id, expected: true)
        for directory in directories {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            watch(directory)
        }
        reload()
    }

    public func deactivate() {
        generation += 1
        for source in sources {
            source.cancel()
        }
        sources.removeAll()
        for timer in timers.values {
            timer.invalidate()
        }
        timers.removeAll()
        kernel?.setStatusExpected(id, expected: false)
        kernel?.clearOwner(id)
        kernel = nil
    }

    public func reload() {
        generation += 1
        let token = generation
        Task { await rescan(token: token) }
    }

    public nonisolated static func templateSource() -> String {
        """
        #!/bin/bash
        # @raycast.title 示例命令
        # @raycast.mode silent
        echo 完成
        """
    }

    public func writeScript(named name: String, contents: String) -> String {
        guard Self.isSafeFileName(name) else { return "文件名无效" }
        let directory = directories.first ?? CanopySupportPaths.pluginsDirectory()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        do {
            try contents.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: Self.SCRIPT_FILE_MODE], ofItemAtPath: url.path)
            reload()
            return "已写入 \(name)"
        } catch {
            return "无法写入"
        }
    }

    private func rescan(token: Int) async {
        guard let kernel, token == generation else { return }
        kernel.setStatusExpected(id, expected: true)
        for timer in timers.values {
            timer.invalidate()
        }
        timers.removeAll()
        var commands: [CommandContribution] = []
        var statuses: [StatusContribution] = []
        for directory in directories {
            let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for url in urls where Self.looksLikeScript(url) && token == generation {
                if let title = raycastTitle(at: url) {
                    let commandID = "\(id).raycast.\(url.lastPathComponent)"
                    commands.append(CommandContribution(
                        id: commandID,
                        ownerID: id,
                        title: title,
                        systemImage: "terminal"
                    ) { _ in
                        await Self.runOffMain(url, arguments: [])
                    })
                } else {
                    let captured = await Self.runOffMain(url, arguments: [])
                    guard token == generation else { return }
                    let output = SwiftBarOutput.parse(captured)
                    guard !output.status.isEmpty else { continue }
                    let statusID = "\(id).swiftbar.\(url.lastPathComponent)"
                    statuses.append(StatusContribution(
                        id: statusID,
                        ownerID: id,
                        text: output.status,
                        systemImage: "text.alignleft",
                        level: .notice,
                        indicator: output.status
                    ))
                    for (index, item) in output.items.enumerated() {
                        let commandID = "\(id).swiftbar.\(url.lastPathComponent).\(index)"
                        let shell = item.shell
                        let parameters = item.parameters
                        commands.append(CommandContribution(
                            id: commandID,
                            ownerID: id,
                            title: item.title,
                            systemImage: "text.alignleft"
                        ) { _ in
                            if let shell {
                                return await Self.runOffMain(URL(fileURLWithPath: shell), arguments: parameters)
                            }
                            return await Self.runOffMain(url, arguments: [])
                        })
                    }
                    scheduleRefresh(url, statusID: statusID)
                }
            }
        }
        guard token == generation, let kernel = self.kernel else { return }
        kernel.replaceStatuses(owner: id, with: statuses)
        kernel.replaceCommands(owner: id, with: commands)
        kernel.setStatusExpected(id, expected: false)
    }

    private func raycastTitle(at url: URL) -> String? {
        guard let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return RaycastScriptHeader.title(in: source)
    }

    private func scheduleRefresh(_ url: URL, statusID: String) {
        let interval = Self.refreshInterval(for: url.lastPathComponent)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let kernel = self.kernel else { return }
                let text = await Self.runOffMain(url, arguments: [])
                let status = SwiftBarOutput.parse(text).status
                guard !status.isEmpty else { return }
                var next = kernel.statuses.filter { $0.ownerID == self.id }
                let replacement = StatusContribution(
                    id: statusID,
                    ownerID: self.id,
                    text: status,
                    systemImage: "text.alignleft",
                    level: .notice,
                    indicator: status
                )
                if let index = next.firstIndex(where: { $0.id == statusID }) {
                    next[index] = replacement
                } else {
                    next.append(replacement)
                }
                kernel.replaceStatuses(owner: self.id, with: next)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        timers[statusID] = timer
    }

    private func watch(_ directory: URL) {
        let handle = FileHandle(forReadingAtPath: directory.path)
        guard let handle else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: handle.fileDescriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.reload()
            }
        }
        source.setCancelHandler {
            try? handle.close()
        }
        source.resume()
        sources.append(source)
    }

    public nonisolated static func refreshInterval(for fileName: String) -> TimeInterval {
        let parts = fileName.split(separator: ".")
        for part in parts {
            if part.hasSuffix("s"), let seconds = Double(part.dropLast()), seconds > 0 {
                return seconds
            }
            if part.hasSuffix("m"), let minutes = Double(part.dropLast()), minutes > 0 {
                return minutes * 60
            }
        }
        return DEFAULT_REFRESH_SECONDS
    }

    public nonisolated static func looksLikeScript(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard !name.hasPrefix(".") else { return false }
        let extensions = ["sh", "py", "js", "rb", "pl", "command"]
        if extensions.contains(url.pathExtension.lowercased()) { return true }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }

    public nonisolated static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count < 80, !name.hasPrefix("."), name.contains(".") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func runOffMain(_ url: URL, arguments: [String]) async -> String {
        await Task.detached(priority: .userInitiated) {
            runCapturing(url, arguments: arguments)
        }.value
    }

    nonisolated static func runCapturing(_ url: URL, arguments: [String] = []) -> String {
        let process = Process()
        if FileManager.default.isExecutableFile(atPath: url.path) {
            process.executableURL = url
            process.arguments = arguments
        } else {
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [url.path] + arguments
        }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ""
        }
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : text
    }
}
