import CanopyToolWire
import Foundation

/// 拉起一个工具进程，把它的登记转成内核里的状态、命令、面板和拖放。
@MainActor
public final class ExternalToolPlugin: CanopyPlugin {
    public let id: String
    public let displayName: String
    public let serviceDependencies: [String]
    public let defaultOpenShortcut: String?
    private let executableName: String
    /// 这个工具会登记状态。进程还没送来第一条时，常驻短指标不改用后面已经先到的状态。
    private let publishesStatus: Bool
    /// 是否向该工具同步用户配置的项目扫描目录与自定义开发服务。
    private let receivesScanDirectories: Bool
    private var session: ToolSession?
    private var kernel: Kernel?
    private var appliedPortsVersion: UInt64 = 0
    private var appliedServicesVersion: UInt64 = 0
    private var appliedStatusVersion: UInt64 = 0
    private var lastSentScanDirectories: [String]?
    private var lastSentCustomServices: [CustomServiceSpec]?
    private var lastFailedCustomServices: [CustomServiceSpec]?

    var hasRunningSession: Bool { session != nil }

    public init(
        id: String,
        displayName: String,
        executableName: String,
        serviceDependencies: [String] = [],
        publishesStatus: Bool = false,
        receivesScanDirectories: Bool = false,
        defaultOpenShortcut: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.executableName = executableName
        self.serviceDependencies = serviceDependencies
        self.publishesStatus = publishesStatus
        self.receivesScanDirectories = receivesScanDirectories
        self.defaultOpenShortcut = defaultOpenShortcut
    }

    public func activate(_ kernel: Kernel) {
        self.kernel = kernel
        appliedPortsVersion = 0
        appliedServicesVersion = 0
        appliedStatusVersion = 0
        lastSentScanDirectories = nil
        lastSentCustomServices = nil
        lastFailedCustomServices = nil
        if publishesStatus {
            kernel.setStatusExpected(id, expected: true)
        }
        guard let url = ToolExecutableLocator.url(named: executableName),
              FileManager.default.isExecutableFile(atPath: url.path) else {
            kernel.setStatusExpected(id, expected: false)
            kernel.log("找不到工具进程 \(executableName)")
            return
        }
        let session = ToolSession(executable: url)
        self.session = session
        // 语言只从仓储偏好推导，禁止读级联后的 AppleLanguages（跟随系统时会误钉死具体 code）。
        let languageEnv = SettingsStore.shared.settings.appLanguage.processEnvironmentValue
        session.start(languageEnvironmentValue: languageEnv) { [weak self, weak session] event in
            Task { @MainActor in
                guard let self, let session else { return }
                self.receive(event, from: session)
            }
        }
    }

    public func deactivate() {
        session?.stop()
        session = nil
        appliedPortsVersion = 0
        appliedServicesVersion = 0
        appliedStatusVersion = 0
        lastSentScanDirectories = nil
        lastSentCustomServices = nil
        lastFailedCustomServices = nil
        kernel?.setStatusExpected(id, expected: false)
        kernel?.clearOwner(id)
        kernel = nil
    }

    public func pushPreferences() {
        guard kernel != nil, let session else { return }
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
        session.send(.preferences(values))
        if receivesScanDirectories {
            let dirs = SettingsStore.shared.settings.serviceScanDirectories
            if lastSentScanDirectories != dirs, session.send(.scanDirectories(dirs)) {
                lastSentScanDirectories = dirs
            }
            let custom = SettingsStore.shared.settings.customServices
            if lastSentCustomServices != custom && lastFailedCustomServices != custom {
                if session.send(.customServices(custom)) {
                    lastSentCustomServices = custom
                    lastFailedCustomServices = nil
                } else {
                    lastFailedCustomServices = custom
                    kernel?.log("\(displayName) 自定义服务配置超出传输上限或通道异常，未同步")
                }
            }
        }
    }

    func queryPanel(panelID: String, query: String, category: String?, limit: Int) async -> ToolCallResult {
        guard let originSession = session, kernel != nil else {
            return ToolCallResult(
                message: String(localized: "工具无响应", bundle: .module),
                items: [],
                isFailure: true
            )
        }
        let response = await originSession.queryPanel(
            panelID: panelID,
            query: query,
            category: category,
            limit: limit
        )
        // 挂起期间若会话已停用或重建，丢弃旧会话返回以免混入过期结果。
        guard session === originSession, kernel != nil else {
            return ToolCallResult(
                message: String(localized: "工具已退出", bundle: .module),
                items: [],
                isFailure: true
            )
        }
        return response
    }

    private func receive(_ event: ToolSessionEvent, from source: ToolSession) {
        // 丢弃已停用旧会话的迟到事件，防止重启用后误清当前会话状态。
        guard session === source, let kernel else { return }
        switch event {
        case .hello(let manifest):
            guard manifest.id == id else {
                kernel.log("\(executableName) 的标识是 \(manifest.id)，与登记不符，已卸下")
                deactivate()
                return
            }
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
                    listed: spec.listed,
                    requiresExplicitAssistantOptIn: spec.requiresExplicitAssistantOptIn,
                    requiresParameters: spec.requiresParameters
                ) { [weak self] context in
                    guard let self, let originSession = self.session, self.kernel != nil else {
                        return CommandRunResult(message: String(localized: "工具无响应", bundle: .module), isFailure: true)
                    }
                    let response = await originSession.perform(commandID: spec.id, paths: context.paths)
                    // 挂起期间若已停用或重建会话，丢弃旧会话返回，避免脏写回内核。
                    guard self.session === originSession, let kernel = self.kernel else {
                        return CommandRunResult(message: String(localized: "工具已退出", bundle: .module), isFailure: true)
                    }
                    if let ports = response.ports, response.portsVersion > self.appliedPortsVersion {
                        self.appliedPortsVersion = response.portsVersion
                        kernel.replacePorts(owner: id, with: ports)
                    }
                    if let snapshot = response.servicesSnapshot, response.servicesVersion > self.appliedServicesVersion {
                        self.appliedServicesVersion = response.servicesVersion
                        kernel.replaceServicesSnapshot(owner: id, with: snapshot)
                    }
                    if let statusLine = response.status, response.statusVersion > self.appliedStatusVersion {
                        self.appliedStatusVersion = response.statusVersion
                        self.applyStatus(statusLine, kernel: kernel)
                    }
                    if !response.items.isEmpty {
                        kernel.storeItems(response.items.map(Self.item), for: spec.id)
                    }
                    if response.paste, let paste = kernel.hooks.paste, await paste() {
                        return CommandRunResult(message: FrontAppPaste.pastedMessage, isFailure: false)
                    }
                    if response.share {
                        let urls = context.paths.map { URL(fileURLWithPath: $0) }
                        if kernel.hooks.share?(urls) == true {
                            return CommandRunResult(message: String(localized: "已打开分享", bundle: .module), isFailure: false)
                        }
                        return CommandRunResult(message: String(localized: "无法打开分享", bundle: .module), isFailure: true)
                    }
                    return CommandRunResult(
                        message: response.message,
                        isFailure: response.isFailure,
                        serviceEnsure: response.serviceEnsure,
                        serviceLogs: response.serviceLogs,
                        clipboardItems: response.clipboardItems,
                        clipboardItem: response.clipboardItem
                    )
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
                    shelf: spec.shelf,
                    services: spec.services,
                    emptyHint: spec.emptyHint,
                    deleteIcon: spec.deleteIcon,
                    deleteHelp: spec.deleteHelp,
                    showToolbarWhenEmpty: spec.showToolbarWhenEmpty,
                    confirmsDelete: spec.confirmsDelete,
                    remoteSearch: spec.remoteSearch
                )
            })
            kernel.replacePreferenceFields(
                owner: id,
                title: displayName,
                fields: manifest.preferences.map(Self.preferenceField)
            )
            lastSentScanDirectories = nil
            lastSentCustomServices = nil
            lastFailedCustomServices = nil
            pushPreferences()
        case .status(let line, let version):
            if version > appliedStatusVersion {
                appliedStatusVersion = version
                applyStatus(line, kernel: kernel)
            }
        case .panelItems(let panelID, let items):
            kernel.storeItems(items.map(Self.item), for: panelID)
        case .ports(let ports, let version):
            if version > appliedPortsVersion {
                appliedPortsVersion = version
                kernel.replacePorts(owner: id, with: ports)
            }
        case .servicesSnapshot(let snapshot, let version):
            if version > appliedServicesVersion {
                appliedServicesVersion = version
                kernel.replaceServicesSnapshot(owner: id, with: snapshot)
            }
        case .log(let line):
            kernel.log(line)
        case .exited:
            kernel.log("\(displayName) 已退出")
            kernel.setStatusExpected(id, expected: false)
            kernel.clearOwner(id)
            session = nil
        }
    }

    private func applyStatus(_ line: ToolStatusLine, kernel: Kernel) {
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
                indicatorLabel: line.indicatorLabel,
                figures: line.figures.map(Self.registryFigure),
                alertOnly: line.alertOnly,
                detail: line.detail,
                imagePath: line.imagePath
            )
        ])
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

    static func item(_ raw: ToolListItem) -> ResultItem {
        ResultItem(
            id: raw.id,
            title: raw.title,
            subtitle: raw.subtitle,
            imagePath: raw.imagePath,
            category: raw.category,
            pinned: raw.pinned,
            opens: raw.opens,
            deletable: raw.deletable
        )
    }
}

enum ToolSessionEvent {
    case hello(ToolManifest)
    case status(ToolStatusLine, version: UInt64)
    case panelItems(panelID: String, items: [ToolListItem])
    case ports([ListeningPort], version: UInt64)
    case servicesSnapshot(ServicesSnapshot, version: UInt64)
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
    private var timeoutTasks: [String: Task<Void, Never>] = [:]
    private var eventHandler: (@Sendable (ToolSessionEvent) -> Void)?
    private var started = false
    private var portsVersionCounter: UInt64 = 0
    private var servicesVersionCounter: UInt64 = 0
    private var statusVersionCounter: UInt64 = 0

    init(executable: URL) {
        self.executable = executable
    }

    func start(
        languageEnvironmentValue: String,
        onEvent: @escaping @Sendable (ToolSessionEvent) -> Void
    ) {
        guard !started else { return }
        started = true
        waiterLock.lock()
        eventHandler = onEvent
        waiterLock.unlock()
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
            do {
                while let envelope = try ToolFraming.read(from: handle) {
                    switch envelope {
                    case .hello(let manifest):
                        onEvent(.hello(manifest))
                    case .status(let line):
                        let version = self?.nextStatusVersion() ?? 0
                        onEvent(.status(line, version: version))
                    case .panelItems(let panelID, let items):
                        onEvent(.panelItems(panelID: panelID, items: items))
                    case .ports(let ports):
                        let version = self?.nextPortsVersion() ?? 0
                        onEvent(.ports(ports, version: version))
                    case .servicesSnapshot(let snapshot):
                        let version = self?.nextServicesVersion() ?? 0
                        onEvent(.servicesSnapshot(snapshot, version: version))
                    case .log(let line):
                        onEvent(.log(line))
                    case .result(let requestID, let message, let items, let paste, let share, let isFailure, let ports, let servicesSnapshot, let serviceEnsure, let serviceLogs, let status, let clipboardItems, let clipboardItem):
                        let portsVersion = ports == nil ? 0 : (self?.nextPortsVersion() ?? 0)
                        let servicesVersion = servicesSnapshot == nil ? 0 : (self?.nextServicesVersion() ?? 0)
                        let statusVersion = status == nil ? 0 : (self?.nextStatusVersion() ?? 0)
                        self?.finish(requestID: requestID, result: ToolCallResult(
                            message: message,
                            items: items,
                            paste: paste,
                            share: share,
                            isFailure: isFailure,
                            ports: ports,
                            portsVersion: portsVersion,
                            servicesSnapshot: servicesSnapshot,
                            servicesVersion: servicesVersion,
                            serviceEnsure: serviceEnsure,
                            serviceLogs: serviceLogs,
                            status: status,
                            statusVersion: statusVersion,
                            clipboardItems: clipboardItems,
                            clipboardItem: clipboardItem
                        ))
                    case .perform, .queryPanel, .dropFiles, .preferences, .scanDirectories, .customServices, .shutdown:
                        break
                    }
                }
            } catch {
                onEvent(.log("工具帧解码失败：\(error)"))
                self?.process.terminate()
            }
            self?.failWaiters()
            onEvent(.exited)
        }
    }

    @discardableResult
    func send(_ message: ToolEnvelope) -> Bool {
        do {
            try ToolFraming.write(message, to: inputPipe.fileHandleForWriting, lock: writeLock)
            return true
        } catch {
            return false
        }
    }

    func perform(commandID: String, paths: [String]) async -> ToolCallResult {
        await request { id in .perform(requestID: id, commandID: commandID, paths: paths) }
    }

    func queryPanel(panelID: String, query: String, category: String?, limit: Int) async -> ToolCallResult {
        await request { id in
            .queryPanel(requestID: id, panelID: panelID, query: query, category: category, limit: limit)
        }
    }

    func drop(dropID: String, paths: [String]) async -> ToolCallResult {
        await request { id in .dropFiles(requestID: id, dropID: dropID, paths: paths) }
    }

    private static let GRACEFUL_STOP_POLL_INTERVAL: TimeInterval = 0.02
    private static let GRACEFUL_STOP_MAX_WAIT: TimeInterval = 2.5
    private static let FORCE_STOP_WAIT: TimeInterval = 0.5

    func stop() {
        _ = send(.shutdown)
        let proc = process
        // 后台给予 2.5s 优雅退出窗口（覆盖服务工具 2s 落盘收尾），超时再 terminate，仍未退出则升级 SIGKILL。
        DispatchQueue.global(qos: .utility).async {
            let deadline = Date().addingTimeInterval(Self.GRACEFUL_STOP_MAX_WAIT)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: Self.GRACEFUL_STOP_POLL_INTERVAL)
            }
            guard proc.isRunning else { return }
            proc.terminate()
            let killDeadline = Date().addingTimeInterval(Self.FORCE_STOP_WAIT)
            while proc.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: Self.GRACEFUL_STOP_POLL_INTERVAL)
            }
            if proc.isRunning {
                _ = kill(proc.processIdentifier, SIGKILL)
            }
        }
    }

    private func nextPortsVersion() -> UInt64 {
        waiterLock.lock()
        defer { waiterLock.unlock() }
        portsVersionCounter += 1
        return portsVersionCounter
    }

    private func nextServicesVersion() -> UInt64 {
        waiterLock.lock()
        defer { waiterLock.unlock() }
        servicesVersionCounter += 1
        return servicesVersionCounter
    }

    private func nextStatusVersion() -> UInt64 {
        waiterLock.lock()
        defer { waiterLock.unlock() }
        statusVersionCounter += 1
        return statusVersionCounter
    }

    private static let RESPONSE_TIMEOUT_NANOSECONDS: UInt64 = 20_000_000_000

    private func request(_ make: (String) -> ToolEnvelope) async -> ToolCallResult {
        let requestID = UUID().uuidString
        return await withCheckedContinuation { continuation in
            let timeoutTask = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: Self.RESPONSE_TIMEOUT_NANOSECONDS)
                } catch {
                    return
                }
                self?.finish(
                    requestID: requestID,
                    result: ToolCallResult(
                        message: String(localized: "工具无响应", bundle: .module),
                        items: [],
                        isFailure: true
                    )
                )
            }
            waiterLock.lock()
            waiters[requestID] = { result in
                continuation.resume(returning: result)
            }
            timeoutTasks[requestID] = timeoutTask
            waiterLock.unlock()

            guard send(make(requestID)) else {
                finish(
                    requestID: requestID,
                    result: ToolCallResult(
                        message: String(localized: "工具请求发送失败", bundle: .module),
                        items: [],
                        isFailure: true
                    )
                )
                return
            }
        }
    }

    private func finish(requestID: String, result: ToolCallResult) {
        waiterLock.lock()
        let waiter = waiters.removeValue(forKey: requestID)
        let timeoutTask = timeoutTasks.removeValue(forKey: requestID)
        let handler = eventHandler
        waiterLock.unlock()
        timeoutTask?.cancel()
        if let waiter {
            waiter(result)
            return
        }
        // 请求超时后迟到的快照仍透传给宿主，避免工具端已更新 lastSnapshot 而宿主长期分叉。
        if let ports = result.ports {
            handler?(.ports(ports, version: result.portsVersion))
        }
        if let snapshot = result.servicesSnapshot {
            handler?(.servicesSnapshot(snapshot, version: result.servicesVersion))
        }
        if let status = result.status {
            handler?(.status(status, version: result.statusVersion))
        }
    }

    private func failWaiters() {
        waiterLock.lock()
        let pending = waiters
        let pendingTimeouts = timeoutTasks
        waiters.removeAll()
        timeoutTasks.removeAll()
        waiterLock.unlock()
        for task in pendingTimeouts.values {
            task.cancel()
        }
        for waiter in pending.values {
            waiter(ToolCallResult(message: String(localized: "工具已退出", bundle: .module), items: [], isFailure: true))
        }
    }
}

struct ToolCallResult: Sendable {
    var message: String
    var items: [ToolListItem]
    var paste: Bool = false
    var share: Bool = false
    var isFailure: Bool = false
    var ports: [ListeningPort]? = nil
    var portsVersion: UInt64 = 0
    var servicesSnapshot: ServicesSnapshot? = nil
    var servicesVersion: UInt64 = 0
    var serviceEnsure: ServiceEnsureResult? = nil
    var serviceLogs: ServiceLogTail? = nil
    var status: ToolStatusLine? = nil
    var statusVersion: UInt64 = 0
    var clipboardItems: [ClipboardItemSummary]? = nil
    var clipboardItem: ClipboardItemDetail? = nil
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
