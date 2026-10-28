import CanopyToolWire
import Foundation

/// 拉起一个工具进程，把它的登记转成内核里的状态、命令、面板和拖放。
@MainActor
public final class ExternalToolPlugin: CanopyPlugin {
    public let id: String
    public let displayName: String
    public let serviceDependencies: [String]
    private let executableName: String
    /// 外部安装直接给出文件地址。为空时仍按可执行文件名在应用旁查找。
    let executableURL: URL?

    /// 文件来自外部仓库安装。应用自带的工具为假。
    public var isRepositoryInstall: Bool { executableURL != nil }
    /// 这个工具会登记状态。进程还没送来第一条时，常驻短指标不改用后面已经先到的状态。
    private let publishesStatus: Bool
    private var session: ToolSession?
    private var kernel: Kernel?
    /// 安装方在等第一帧标识。对上、不符或超时只恢复一次。
    private var identityContinuation: CheckedContinuation<Void, Error>?
    /// 安装时等待第一帧标识的上限。
    private static let IDENTITY_WAIT_NANOSECONDS: UInt64 = 8_000_000_000

    var hasRunningSession: Bool { session != nil }

    public init(
        id: String,
        displayName: String,
        executableName: String,
        executableURL: URL? = nil,
        serviceDependencies: [String] = [],
        publishesStatus: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.executableName = executableName
        self.executableURL = executableURL
        self.serviceDependencies = serviceDependencies
        self.publishesStatus = publishesStatus
    }

    public func activate(_ kernel: Kernel) {
        self.kernel = kernel
        if publishesStatus {
            kernel.setStatusExpected(id, expected: true)
        }
        let resolved = executableURL ?? ToolExecutableLocator.url(named: executableName)
        guard let url = resolved, FileManager.default.isExecutableFile(atPath: url.path) else {
            kernel.setStatusExpected(id, expected: false)
            kernel.log("找不到工具进程 \(executableName)")
            return
        }
        let session = ToolSession(executable: url)
        self.session = session
        // 语言只从仓储偏好推导，禁止读级联后的 AppleLanguages（跟随系统时会误钉死具体 code）。
        let languageEnv = SettingsStore.shared.settings.appLanguage.processEnvironmentValue
        session.start(languageEnvironmentValue: languageEnv) { [weak self] event in
            Task { @MainActor in
                self?.receive(event)
            }
        }
    }

    public func deactivate() {
        session?.stop()
        session = nil
        kernel?.setStatusExpected(id, expected: false)
        kernel?.clearOwner(id)
        kernel = nil
    }

    public func pushPreferences() {
        guard kernel != nil else { return }
        let stored = SettingsStore.shared.pluginPreferences(for: id)
        var values: [String: ToolPref] = [:]
        for (key, value) in stored {
            switch value {
            case .bool(let flag):
                values[key] = .bool(flag)
            case .number(let number):
                values[key] = .number(number)
            case .text(let text), .secure(let text):
                values[key] = .text(text)
            case .selection(let selection):
                values[key] = .selection(selection)
            }
        }
        session?.send(.preferences(values))
    }

    private func receive(_ event: ToolSessionEvent) {
        guard let kernel else { return }
        switch event {
        case .hello(let manifest):
            guard manifest.id == id else {
                kernel.log("\(executableName) 的标识是 \(manifest.id)，与登记不符，已卸下")
                rejectIdentity(.identityMismatch)
                return
            }
            finishIdentity(.success(()))
            kernel.replaceCommands(owner: id, with: manifest.commands.map { spec in
                CommandContribution(
                    id: spec.id,
                    ownerID: id,
                    title: spec.title,
                    systemImage: spec.systemImage,
                    shortcut: spec.shortcut,
                    needsFinderTargets: spec.needsFinderTargets,
                    showsPage: spec.showsPage,
                    finderPathUse: Self.registryPathUse(spec.finderPathUse),
                    listed: spec.listed
                ) { [weak self] context in
                    guard let self, let kernel = self.kernel else { return String(localized: "工具无响应", bundle: .module) }
                    let response = await self.session?.perform(commandID: spec.id, paths: context.paths)
                    if let response {
                        kernel.storeItems(response.items.map(Self.item), for: spec.id)
                        if response.paste, let paste = kernel.hooks.paste, await paste() {
                            return FrontAppPaste.pastedMessage
                        }
                        if response.share {
                            let urls = context.paths.map { URL(fileURLWithPath: $0) }
                            if kernel.hooks.share?(urls) == true {
                                return String(localized: "已打开分享", bundle: .module)
                            }
                            return String(localized: "无法打开分享", bundle: .module)
                        }
                        return response.message
                    }
                    return String(localized: "工具无响应", bundle: .module)
                }
            })
            kernel.replaceDrops(owner: id, with: manifest.drops.map { spec in
                DropContribution(id: spec.id, ownerID: id, title: spec.title) { [weak self] urls in
                    let response = await self?.session?.drop(dropID: spec.id, paths: urls.map(\.path))
                    return response?.message ?? String(localized: "工具无响应", bundle: .module)
                }
            })
            kernel.replacePanels(owner: id, with: manifest.panels.map { spec in
                PanelContribution(
                    id: spec.id,
                    ownerID: id,
                    title: spec.title,
                    systemImage: spec.systemImage,
                    pageURL: spec.pageURL,
                    itemCommandID: spec.itemCommandID,
                    searchable: spec.searchable,
                    categories: spec.categories,
                    pinCommandID: spec.pinCommandID,
                    deleteCommandID: spec.deleteCommandID,
                    toolbarCommandID: spec.toolbarCommandID,
                    openCommandID: spec.openCommandID,
                    shelf: spec.shelf
                )
            })
            kernel.replacePreferenceFields(
                owner: id,
                title: displayName,
                fields: manifest.preferences.map(Self.preferenceField)
            )
            pushPreferences()
        case .status(let line):
            kernel.replaceStatuses(owner: id, with: [
                StatusContribution(
                    id: line.id,
                    ownerID: id,
                    text: line.text,
                    systemImage: line.systemImage,
                    level: Self.registryLevel(line.level),
                    readings: line.readings.map { ($0.label, $0.value) },
                    samples: line.samples,
                    indicator: line.indicator,
                    figures: line.figures.map(Self.registryFigure),
                    alertOnly: line.alertOnly,
                    detail: line.detail,
                    imagePath: line.imagePath
                )
            ])
        case .panelItems(let panelID, let items):
            kernel.storeItems(items.map(Self.item), for: panelID)
        case .log(let line):
            kernel.log(line)
        case .exited:
            if identityContinuation != nil {
                kernel.log("\(displayName) 在登记前退出")
                rejectIdentity(.noHello)
                return
            }
            kernel.log("\(displayName) 已退出")
            kernel.setStatusExpected(id, expected: false)
            kernel.clearOwner(id)
            session = nil
        }
    }

    /// 进程已经拉起时，等第一帧标识和清单一致再把安装算成功。
    func confirmIdentity() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            identityContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.IDENTITY_WAIT_NANOSECONDS)
                self?.failPendingIdentity(.noHello)
            }
        }
    }

    private func finishIdentity(_ result: Result<Void, Error>) {
        guard let continuation = identityContinuation else { return }
        identityContinuation = nil
        continuation.resume(with: result)
    }

    /// 第一帧还没到。只在安装方还在等的时候卸下。
    private func failPendingIdentity(_ error: RemoteToolError) {
        guard identityContinuation != nil, let kernel else { return }
        kernel.log("\(executableName) 没有在时限内完成登记，已卸下")
        rejectIdentity(error)
    }

    /// 停掉进程。外部安装同时删掉记录和文件，并让还在等的安装失败。
    private func rejectIdentity(_ error: RemoteToolError) {
        let retainedKernel = kernel
        let discard = executableURL != nil
        deactivate()
        if discard, let retainedKernel {
            retainedKernel.discardMismatchedExternalTool(id)
        }
        finishIdentity(.failure(error))
    }

    private static func preferenceField(_ field: ToolPreferenceField) -> PluginPreferenceField {
        switch field {
        case .toggle(let id, let label, let defaultValue):
            return .toggle(id: id, label: label, defaultValue: defaultValue)
        case .stepper(let id, let label, let min, let max, let step, let defaultValue):
            return .stepper(id: id, label: label, min: min, max: max, step: step, defaultValue: defaultValue)
        case .text(let id, let label, let placeholder, let defaultValue):
            return .text(id: id, label: label, placeholder: placeholder, defaultValue: defaultValue)
        case .secure(let id, let label, let placeholder):
            return .secure(id: id, label: label, placeholder: placeholder)
        case .picker(let id, let label, let options, let defaultValue):
            return .picker(
                id: id,
                label: label,
                options: options.map { PluginPreferenceOption(value: $0.value, label: $0.label) },
                defaultValue: defaultValue
            )
        }
    }

    private static func registryLevel(_ level: CanopyToolWire.StatusLevel) -> CanopyDeckKit.StatusLevel {
        switch level {
        case .quiet: return .quiet
        case .notice: return .notice
        case .warning: return .warning
        case .critical: return .critical
        }
    }

    private static func registryPathUse(_ use: CanopyToolWire.FinderPathUse?) -> CanopyDeckKit.FinderPathUse? {
        switch use {
        case .item: return .item
        case .parent: return .parent
        case .all: return .all
        case nil: return nil
        }
    }

    private static func registryFigure(_ figure: CanopyToolWire.StatusFigure) -> CanopyDeckKit.StatusFigure {
        switch figure {
        case .cores(let label, let fractions, let detail, let history, let accent):
            return .cores(label: label, fractions: fractions, detail: detail, history: history, accent: accent)
        case .stacked(let label, let segments, let detail, let accent):
            return .stacked(
                label: label,
                segments: segments.map { CanopyDeckKit.StatusMeter(label: $0.label, fraction: $0.fraction) },
                detail: detail,
                accent: accent
            )
        case .meter(let label, let fraction, let detail, let accent):
            return .meter(label: label, fraction: fraction, detail: detail, accent: accent)
        case .rates(let label, let detail, let history):
            return .rates(label: label, detail: detail, history: history)
        case .ranks(let label, let rows):
            return .ranks(
                label: label,
                rows: rows.map { CanopyDeckKit.StatusRank(name: $0.name, fraction: $0.fraction, value: $0.value) }
            )
        }
    }

    private static func item(_ raw: ToolListItem) -> ResultItem {
        ResultItem(
            id: raw.id,
            title: raw.title,
            subtitle: raw.subtitle,
            imagePath: raw.imagePath,
            category: raw.category,
            pinned: raw.pinned,
            opens: raw.opens
        )
    }
}

enum ToolSessionEvent {
    case hello(ToolManifest)
    case status(ToolStatusLine)
    case panelItems(panelID: String, items: [ToolListItem])
    case log(String)
    case exited
}

/// 阻塞读写放在后台，完成回调回到调用方指定的队列。
final class ToolSession: @unchecked Sendable {
    private let executable: URL
    private let process = Process()
    private let inputPipe = Pipe()
    private let outputPipe = Pipe()
    private let writeLock = NSLock()
    private let waiterLock = NSLock()
    private var waiters: [String: (ToolCallResult) -> Void] = [:]
    private var started = false

    init(executable: URL) {
        self.executable = executable
    }

    func start(
        languageEnvironmentValue: String,
        onEvent: @escaping @Sendable (ToolSessionEvent) -> Void
    ) {
        guard !started else { return }
        started = true
        process.executableURL = executable
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        // 宿主已按偏好写入环境键；工具启动时只读这一键，不碰主线程仓储。
        environment[ProcessLocalization.environmentKey] = languageEnvironmentValue
        process.environment = environment
        process.terminationHandler = { [weak self] _ in
            self?.failWaiters()
            onEvent(.exited)
        }
        do {
            try process.run()
        } catch {
            onEvent(.exited)
            return
        }
        let handle = outputPipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while let envelope = try? ToolFraming.read(from: handle) {
                switch envelope {
                case .hello(let manifest):
                    onEvent(.hello(manifest))
                case .status(let line):
                    onEvent(.status(line))
                case .panelItems(let panelID, let items):
                    onEvent(.panelItems(panelID: panelID, items: items))
                case .log(let line):
                    onEvent(.log(line))
                case .result(let requestID, let message, let items, let paste, let share):
                    self?.finish(requestID: requestID, result: ToolCallResult(message: message, items: items, paste: paste, share: share))
                case .perform, .dropFiles, .preferences, .shutdown:
                    break
                }
            }
            self?.failWaiters()
            onEvent(.exited)
        }
    }

    func send(_ message: ToolEnvelope) {
        try? ToolFraming.write(message, to: inputPipe.fileHandleForWriting, lock: writeLock)
    }

    func perform(commandID: String, paths: [String]) async -> ToolCallResult {
        await request { id in .perform(requestID: id, commandID: commandID, paths: paths) }
    }

    func drop(dropID: String, paths: [String]) async -> ToolCallResult {
        await request { id in .dropFiles(requestID: id, dropID: dropID, paths: paths) }
    }

    func stop() {
        send(.shutdown)
        process.terminate()
    }

    private static let RESPONSE_TIMEOUT_NANOSECONDS: UInt64 = 8_000_000_000

    private func request(_ make: (String) -> ToolEnvelope) async -> ToolCallResult {
        let requestID = UUID().uuidString
        return await withCheckedContinuation { continuation in
            waiterLock.lock()
            waiters[requestID] = { result in
                continuation.resume(returning: result)
            }
            waiterLock.unlock()
            send(make(requestID))
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.RESPONSE_TIMEOUT_NANOSECONDS)
                self?.finish(requestID: requestID, result: ToolCallResult(message: String(localized: "工具无响应", bundle: .module), items: []))
            }
        }
    }

    private func finish(requestID: String, result: ToolCallResult) {
        waiterLock.lock()
        let waiter = waiters.removeValue(forKey: requestID)
        waiterLock.unlock()
        waiter?(result)
    }

    private func failWaiters() {
        waiterLock.lock()
        let pending = waiters
        waiters.removeAll()
        waiterLock.unlock()
        for waiter in pending.values {
            waiter(ToolCallResult(message: String(localized: "工具已退出", bundle: .module), items: []))
        }
    }
}

struct ToolCallResult: Sendable {
    var message: String
    var items: [ToolListItem]
    var paste: Bool = false
    var share: Bool = false
}

enum ToolExecutableLocator {
    static func url(named name: String) -> URL? {
        let fileManager = FileManager.default
        var candidates: [URL] = []
        if let executable = Bundle.main.executableURL {
            candidates.append(executable.deletingLastPathComponent().appendingPathComponent(name))
        }
        candidates.append(URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent(name))
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("Tools/\(name)"))
        }
        return candidates.first { fileManager.isExecutableFile(atPath: $0.path) }
    }
}
