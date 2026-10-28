import Foundation

/// 读取当前 Finder 窗口的目标路径。
///
/// 有选中项时返回这些文件或目录；没有选中项时返回窗口正在显示的目录。
/// 没有窗口、当前视图没有目录、或自动化未授权时失败，不回退到桌面。
enum FinderTargetResolver {
    /// 访达无响应时杀掉脚本进程，避免调用方一直等。
    private static let SCRIPT_TIMEOUT: TimeInterval = 3
    private static let UNREADABLE_PREFIX = "UNREADABLE"
    /// 固定脚本。路径只作为输出读回，不拼进脚本文本。
    private static let SCRIPT = """
    tell application "Finder"
        if (count of Finder windows) is 0 then
            return ""
        end if
        try
            set chosen to selection
            if (count of chosen) is 0 then
                return URL of (target of front Finder window)
            end if
            set collected to {}
            repeat with itemRef in chosen
                set end of collected to URL of itemRef
            end repeat
            set AppleScript's text item delimiters to linefeed
            return collected as text
        on error errMsg number errNum
            return "UNREADABLE " & errNum
        end try
    end tell
    """

    struct Failure: Error, Sendable {
        let message: String
    }

    static func resolve() async throws -> [String] {
        // 授权框必须在主线程弹出。脚本本身另走子进程，不占这条路径。
        let probe = await MainActor.run {
            let probe = PermissionManager.ensureFinderAutomation()
            PermissionManager.shared.noteFinderAutomation(probe == .granted)
            return probe
        }
        switch probe {
        case .granted:
            break
        case .denied, .notDetermined, .unavailable:
            throw Failure(message: String(localized: "需要允许 CanopyDeck 控制访达", bundle: .module))
        }
        let output = try await runScript()
        return try parse(output)
    }

    private static func runScript() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", SCRIPT]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            let gate = ResumeGate(continuation)
            process.terminationHandler = { finished in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let text = String(data: data, encoding: .utf8) ?? ""
                if finished.terminationStatus != 0 {
                    NSLog("CanopyDeck: 读取 Finder 失败 %d %@", finished.terminationStatus, text)
                    if text.contains("-1743") {
                        gate.resume(throwing: Failure(message: String(localized: "需要允许 CanopyDeck 控制访达", bundle: .module)))
                    } else {
                        gate.resume(throwing: Failure(message: String(localized: "无法读取 Finder 窗口", bundle: .module)))
                    }
                    return
                }
                gate.resume(returning: text)
            }
            do {
                try process.run()
            } catch {
                NSLog("CanopyDeck: 无法启动访达脚本 %@", error.localizedDescription)
                gate.resume(throwing: Failure(message: String(localized: "无法读取 Finder 窗口", bundle: .module)))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + SCRIPT_TIMEOUT) {
                guard process.isRunning else { return }
                process.terminate()
                gate.resume(throwing: Failure(message: String(localized: "读取 Finder 超时", bundle: .module)))
            }
        }
    }

    private static func parse(_ output: String) throws -> [String] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw Failure(message: String(localized: "没有打开的 Finder 窗口", bundle: .module))
        }
        if trimmed.hasPrefix(UNREADABLE_PREFIX) {
            NSLog("CanopyDeck: Finder 窗口没有可读目录 %@", trimmed)
            throw Failure(message: String(localized: "无法读取 Finder 窗口", bundle: .module))
        }
        let lines = trimmed.split(whereSeparator: \.isNewline).map(String.init)
        var paths: [String] = []
        for line in lines {
            guard let url = URL(string: line), url.isFileURL else {
                NSLog("CanopyDeck: Finder 返回的不是文件 URL %@", line)
                throw Failure(message: String(localized: "无法读取 Finder 窗口", bundle: .module))
            }
            paths.append(url.path)
        }
        if paths.isEmpty {
            throw Failure(message: String(localized: "没有打开的 Finder 窗口", bundle: .module))
        }
        return paths
    }
}

/// 保证 continuation 只被恢复一次。超时和进程结束可能同时到达。
private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?

    init(_ continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: String) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(throwing: error)
    }
}
