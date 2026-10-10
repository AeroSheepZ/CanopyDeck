import Foundation
import AppKit
import CoreGraphics
import CanopyPluginSPI

/// 正在录制的快捷键。启动器与某条命令共用同一条持键路径
public enum ShortcutCaptureTarget: Equatable, Sendable {
    case launcher
    case command(pluginID: String, commandID: String)
}

/// 插件注册表与激活仲裁中心：多插件注册、优先级仲裁、生命周期派发与 XPC 进程生命周期的唯一事实来源
@Observable
@MainActor
public final class PluginRegistry {
    /// 启动器热键在热键表里的归属。它不是插件
    public static let LAUNCHER_PLUGIN_ID = "com.canopydeck.host"
    public static let LAUNCHER_COMMAND_ID = "launcher"
    public static let shared = PluginRegistry()
    
    /// 全部已注册托管的插件实例（始终按优先级升序排列）
    public private(set) var xpcPlugins: [PluginProcessInstance] = []
    
    /// 当前处于展开态的屏幕计数（生命周期引用计数）
    private var expandedScreenCount = 0
    /// 启动器或插件页可见时刷新常驻摘要。收起后取消。
    private var launcherPresenceTask: Task<Void, Never>?
    /// 同一次访达读取没结束时，不再叠一次。
    private var launcherContextRefresh: Task<Void, Never>?
    /// 持有生命周期的插件实例（收起时向同一插件闭环派发 onCollapse，杜绝派发对象漂移）
    private var xpcLifecycleOwner: PluginProcessInstance?
    
    /// 集中式偏好仓储（插件启用状态唯一事实来源）
    private let settingsStore: SettingsStore
    
    /// 热键冲突记录（供 UI 呈现或用户裁决）
    public private(set) var hotKeyConflicts: [GlobalHotKeyError] = []
    /// 热键冲突回调闭包（当插件声明的快捷键冲突时上报，供 UI 呈现或用户裁决）
    public var onHotKeyConflict: ((GlobalHotKeyError) -> Void)?
    
    /// 是否存在任何已启用且持有有效指示器内容的插件（用于 docs 5.1 耳翼动态收拢判定）
    public var hasActiveIndicators: Bool {
        enabledPlugins.contains { $0.currentSnapshot?.indicatorContent != nil }
    }

    /// 紧凑态耳翼要画的指示器。优先级高的在前，同优先级保持启用列表里的原顺序。
    var indicatorsByPriority: [PluginIndicatorContent] {
        enabledPlugins
            .sorted { $0.effectivePriority > $1.effectivePriority }
            .compactMap { $0.currentSnapshot?.indicatorContent }
    }
    
    /// 压在实况根页面之上的主槽页面。空栈表示正在显示焦点插件的实时 `mainContent`。
    private var pageStack = PluginMainPageStack()
    /// 进程还没起来时，同一插件只允许一次拉起。
    private var launchTasks: [String: Task<Void, Error>] = [:]
    /// 0→1 那一次展开所在的屏。当时还没有焦点插件时，等它出现再补发 onExpand。
    private var pendingExpandDisplayID: UInt32 = 0
    /// 当前轻提示。只有被切到轻提示面板的那块屏会画它。
    private(set) var toastModel: PluginToastModel?
    /// 上一条轻提示所在的屏。下一条落到别的屏时，把上一块屏的提示收掉。
    private var toastDisplayID: CGDirectDisplayID?
    /// 用户打开的插件。空表示展开后的主槽是启动器。收起时清空，下次展开仍从启动器开始
    public private(set) var openedPluginID: String?
    /// 启动器搜索词
    public var launcherQuery: String = ""
    /// 搜索框已经点开或被启动器热键唤醒。悬停展开不置真
    public private(set) var launcherFieldArmed: Bool = false
    /// 每次要求聚焦搜索框都加一，视图据此把光标放进输入框
    public private(set) var launcherFocusGeneration: Int = 0
    /// 正在录制的快捷键。空表示不在录制
    public private(set) var shortcutCapture: ShortcutCaptureTarget?
    /// 各插件最近一条命令结果说明，供没有主槽声明的插件页显示
    public private(set) var lastCommandMessages: [String: String] = [:]

    var pushedMainPages: [PluginContent] { pageStack.pages }

    var isPresentingPushedPage: Bool { pageStack.isPresentingPushedPage }

    var presentedMainContent: PluginContent? {
        if let top = pageStack.top { return top }
        return activePlugin?.currentSnapshot?.mainContent
    }

    /// 当前结果页上的动作该发给谁。压入的页发给产出它的插件，根页发给焦点插件。
    var actionPlugin: PluginProcessInstance? {
        if pageStack.isPresentingPushedPage, let ownerID = pageStack.ownerID {
            return plugin(forID: ownerID)
        }
        return openedPlugin ?? activePlugin
    }

    /// 带快照且属主就是当前页时写回。属主不同，或只有说明，压入新页。
    func pushCommandResult(_ result: PluginCommandResult, plugin: PluginProcessInstance? = nil) {
        if let snapshot = pageStack.receive(
            result: result,
            pluginID: plugin?.id,
            activePluginID: openedPluginID ?? activePlugin?.id
        ) {
            (plugin ?? openedPlugin ?? activePlugin)?.applySnapshot(snapshot)
        }
    }

    func popMainPage() {
        pageStack.pop()
    }

    func clearMainPageStack() {
        pageStack.clear()
    }
    
    /// 内部可见构造器：生产环境使用 shared 单例，测试通过 @testable 注入独立实例与隔离仓储
    init(settingsStore: SettingsStore? = nil) {
        self.settingsStore = settingsStore ?? .shared
    }
    
    // MARK: - 插件注册与生命周期管理
    
    /// 注册并托管一个插件实例（Fail-Fast：重复插件 ID 原地阻断）
    public func register(_ instance: PluginProcessInstance) {
        precondition(
            !xpcPlugins.contains(where: { $0.id == instance.id }),
            "PluginRegistry: 插件 ID 重复注册 - \(instance.id)"
        )
        xpcPlugins.append(instance)
        sortXPCPlugins()
        instance.onEngagedChanged = { [weak self] _ in
            self?.deliverExpansionToCurrentFocus()
        }
        deliverExpansionToCurrentFocus()
    }
    
    /// 异步加载并握手插件（含偏好全量下发与全局热键注册，docs 6.4）
    public func loadPlugin(instance: PluginProcessInstance) async throws -> PluginDescriptor {
        let descriptor = try await instance.handshake()
        guard descriptor.manifest.id == instance.id else {
            instance.markDegraded()
            throw CanopyPluginXPCError.invalidResponse
        }
        register(instance)
        await deliverStoredPreferences(to: instance)
        registerCommandChrome(for: instance)

        instance.onSurfaceActionRequested = { [weak self] action in
            self?.handlePluginSurfaceAction(action, pluginID: instance.id)
        }
        instance.onDegraded = { [weak self] in
            self?.unregisterCommandChrome(instance.id)
        }
        
        return descriptor
    }

    /// 把 schema 默认值、Keychain 凭据和已保存偏好合成一份，写完再返回。
    private func deliverStoredPreferences(to instance: PluginProcessInstance) async {
        guard let descriptor = instance.descriptor else { return }
        var initialValues: PluginPreferenceValues = [:]
        for field in descriptor.preferenceSchema.fields {
            initialValues[field.id] = field.defaultPreferenceValue
            if case .secure(let id, _, _) = field {
                if let sec = settingsStore.getSecureValue(forPluginID: instance.id, fieldID: id) {
                    initialValues[id] = .secure(sec)
                }
            }
        }
        let saved = settingsStore.pluginPreferences(for: instance.id)
        for (key, value) in saved {
            initialValues[key] = value
        }
        await instance.deliverPreferences(initialValues)
    }
    
    /// 更新并即时下发插件偏好值（docs 6.4）
    public func updatePluginPreference(pluginID: String, fieldID: String, value: PluginPreferenceValue) {
        settingsStore.setPluginPreference(value: value, forPluginID: pluginID, fieldID: fieldID)
        if let plugin = plugin(forID: pluginID) {
            plugin.applyPreferences(values: [fieldID: value])
        }
    }
    
    /// 获取当前交互目标屏幕 ID（遵循 Fail-Fast 物理隔离原则，未命中直接返回 nil，绝不多层兜底跨屏借用）
    private var targetDisplayID: CGDirectDisplayID? {
        let mouseLoc = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSPointInRect(mouseLoc, $0.frame) })?.displayID
    }
    
    /// 处理插件上报的界面动作请求（C2 专用展开路径，严禁触碰 isHoverSuppressed）
    public func handlePluginSurfaceAction(_ action: PluginSurfaceAction, pluginID: String) {
        guard let displayID = targetDisplayID,
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID) else { return }
        
        switch action {
        case .expand:
            machine.showSurfaceFromPlugin(.pluginLive)
        case .collapse:
            machine.collapseExplicitly()
        case .switchCommand(let commandID):
            guard let command = plugin(forID: pluginID)?.descriptor?.commands.first(where: { $0.id == commandID }) else {
                return
            }
            triggerCommand(pluginID: pluginID, command: command)
        }
    }
    
    /// 触发命令。页面命令先进入该插件再展开实况；轻提示和静默先取上下文，失败只弹提示，不调用插件。
    public func triggerCommand(pluginID: String, command: PluginCommand) {
        guard let instance = plugin(forID: pluginID) else { return }
        let displayID = targetDisplayID
        if command.presentation == .page {
            openPlugin(pluginID)
            if command.contexts.isEmpty {
                showLiveSurface()
            }
        }
        Task {
            await self.runCommand(command, plugin: instance, displayID: displayID)
        }
    }

    private func runCommand(
        _ command: PluginCommand,
        plugin instance: PluginProcessInstance,
        displayID: CGDirectDisplayID?
    ) async {
        var parameters: [String: String] = [:]
        if !command.contexts.isEmpty {
            do {
                parameters = try await resolveContexts(command.contexts)
            } catch let failure as FinderTargetResolver.Failure {
                rememberCommandMessage(failure.message, pluginID: instance.id)
                presentToast(
                    message: failure.message,
                    iconSystemName: instance.manifest?.iconSystemName ?? command.iconSystemName,
                    title: instance.manifest?.name ?? instance.id,
                    isFailure: true,
                    on: displayID
                )
                return
            } catch {
                presentToast(
                    message: "命令执行失败: \(error.localizedDescription)",
                    iconSystemName: instance.manifest?.iconSystemName ?? command.iconSystemName,
                    title: instance.manifest?.name ?? instance.id,
                    isFailure: true,
                    on: displayID
                )
                return
            }
        }
        if command.presentation == .page {
            showLiveSurface(on: displayID)
        }
        do {
            try await self.ensureRunning(instance)
            let result = try await instance.service.execute(commandID: command.id, parameters: parameters)
            presentCommandResult(result, command: command, plugin: instance, displayID: displayID)
        } catch {
            self.handleInvocationFailure(error, plugin: instance, command: command, displayID: displayID)
        }
    }

    private func resolveContexts(_ contexts: [PluginCommandContext]) async throws -> [String: String] {
        var parameters: [String: String] = [:]
        for context in contexts {
            switch context {
            case .finderTargets:
                let paths = try await FinderTargetResolver.resolve()
                parameters[context.rawValue] = paths.joined(separator: "\n")
            }
        }
        return parameters
    }

    private func presentCommandResult(
        _ result: PluginCommandResult,
        command: PluginCommand,
        plugin: PluginProcessInstance,
        displayID: CGDirectDisplayID?
    ) {
        rememberCommandMessage(result.message, pluginID: plugin.id)
        switch command.presentation {
        case .page:
            pushCommandResult(result, plugin: plugin)
        case .toast:
            guard let message = result.message, !message.isEmpty else { return }
            presentToast(
                message: message,
                iconSystemName: plugin.manifest?.iconSystemName ?? command.iconSystemName,
                title: plugin.manifest?.name ?? plugin.id,
                isFailure: false,
                on: displayID
            )
        case .silent:
            break
        }
    }

    private func presentToast(
        message: String,
        iconSystemName: String,
        title: String,
        isFailure: Bool,
        on displayID: CGDirectDisplayID?
    ) {
        launcherFieldArmed = false
        IslandWindowCoordinator.shared.resignKeyboard()
        guard let displayID,
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID) else {
            NSLog("CanopyDeck: 轻提示没有落屏，已丢弃")
            return
        }
        if let previous = toastDisplayID, previous != displayID,
           let other = IslandWindowCoordinator.shared.stateMachine(for: previous),
           other.activeSurfaceID == .pluginToast {
            other.collapseNow()
        }
        toastDisplayID = displayID
        toastModel = PluginToastModel(
            iconSystemName: iconSystemName,
            title: title,
            message: message,
            isFailure: isFailure
        )
        machine.presentTransient(.pluginToast)
    }

    /// 结果页上的动作发给产出该页的插件，不发给当时的焦点插件。
    func performAction(actionID: String) {
        guard let instance = actionPlugin else { return }
        Task {
            do {
                try await self.ensureRunning(instance)
                let result = try await instance.service.perform(action: PluginAction(actionID: actionID))
                self.pushCommandResult(result, plugin: instance)
            } catch {
                self.handleInvocationFailure(
                    error,
                    plugin: instance,
                    command: PluginCommand(id: actionID, name: actionID),
                    displayID: self.targetDisplayID
                )
            }
        }
    }

    private func showLiveSurface() {
        showLiveSurface(on: targetDisplayID)
    }

    private func showLiveSurface(on displayID: CGDirectDisplayID?) {
        guard let displayID,
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID) else { return }
        machine.showSurfaceFromPlugin(.pluginLive)
    }

    private func handleInvocationFailure(
        _ error: Error,
        plugin: PluginProcessInstance,
        command: PluginCommand,
        displayID: CGDirectDisplayID?
    ) {
        if let xpcError = error as? CanopyPluginXPCError, xpcError == .timeout {
            NSLog("CanopyDeck: 插件无响应，降级 %@", plugin.id)
            plugin.markDegraded()
        }
        let message = "命令执行失败: \(error.localizedDescription)"
        rememberCommandMessage(message, pluginID: plugin.id)
        switch command.presentation {
        case .page:
            if let xpcError = error as? CanopyPluginXPCError, xpcError == .timeout {
                return
            }
            pushCommandResult(PluginCommandResult(message: message), plugin: plugin)
        case .toast, .silent:
            presentToast(
                message: message,
                iconSystemName: plugin.manifest?.iconSystemName ?? command.iconSystemName,
                title: plugin.manifest?.name ?? plugin.id,
                isFailure: true,
                on: displayID
            )
        }
    }
    
    /// 注销并终止插件（清理全局热键、命令面板与底层连接）
    public func unregister(pluginID: String) {
        if let instance = xpcPlugins.first(where: { $0.id == pluginID }) {
            GlobalHotKeyManager.shared.unregisterCommands(forPluginID: pluginID)
            IslandSurfaceResolver.shared.unregisterCommands(forPluginID: pluginID)
            hotKeyConflicts.removeAll {
                if case .conflict(_, let existingID) = $0 {
                    return existingID == pluginID
                }
                return false
            }
            instance.terminate()
            xpcPlugins.removeAll { $0.id == pluginID }
        }
    }
    
    /// 按插件 ID 查询插件实例（未命中 Fail-Fast 返回 nil）
    public func plugin(forID pluginID: String) -> PluginProcessInstance? {
        return xpcPlugins.first { $0.id == pluginID }
    }
    
    private func sortXPCPlugins() {
        xpcPlugins.sort { lhs, rhs in
            lhs.effectivePriority < rhs.effectivePriority
        }
    }
    
    // MARK: - 偏好与启用状态
    
    /// 插件是否处于启用状态（读取集中式偏好仓储的唯一事实）
    public func isEnabled(pluginID: String) -> Bool {
        return !settingsStore.settings.disabledPluginIDs.contains(pluginID)
    }
    
    /// 切换插件启用状态（Fail-Fast：未注册的插件 ID 属集成错误，原地阻断）
    public func setEnabled(_ isEnabled: Bool, forPluginID pluginID: String) {
        precondition(
            plugin(forID: pluginID) != nil,
            "PluginRegistry: 尝试切换未注册插件的启用状态 - \(pluginID)"
        )
        let instance = plugin(forID: pluginID)
        settingsStore.update { settings in
            if isEnabled {
                settings.disabledPluginIDs.remove(pluginID)
            } else {
                settings.disabledPluginIDs.insert(pluginID)
            }
        }
        guard let instance else { return }
        if isEnabled {
            registerCommandChrome(for: instance)
            launchIfNeeded(instance)
        } else {
            if openedPluginID == pluginID {
                openedPluginID = nil
            }
            unregisterCommandChrome(pluginID)
            instance.requestShutdown()
        }
    }
    
    /// 当前处于启用且非降级状态的插件（始终按优先级升序）
    public var enabledPlugins: [PluginProcessInstance] {
        return xpcPlugins.filter { isEnabled(pluginID: $0.id) && !$0.isDegraded }
    }
    
    // MARK: - 激活仲裁
    
    /// 当前激活的插件（AGENTS.md 2.8）：
    /// 启用中非降级且 isEngaged 的最高优先级插件胜出；全部无实况时坚决返回 nil。
    /// 只服务生命周期派发，不挑选展开页。展开页是启动器或 `openedPluginID`。
    public var activePlugin: PluginProcessInstance? {
        let candidates = enabledPlugins
        let engaged = candidates.filter { $0.isEngaged }
        if let top = engaged.max(by: {
            $0.effectivePriority < $1.effectivePriority
        }) {
            return top
        }
        return nil
    }
    
    // MARK: - 目录扫描与代码签名校验
    
    /// 扫描插件目录并加载有效 bundle（内置、用户与开发目录）
    public func scanAndLoadPlugins(searchURLs: [URL]? = nil) {
        registerLauncherHotKey()
        let directories = searchURLs ?? defaultPluginDirectories()
        // 同一 ID 只装目录顺序里的第一份。内置、用户、开发依次排，后面的记日志跳过。
        var seenPluginIDs: Set<String> = []
        var loads: [(url: URL, origin: PluginBundleOrigin)] = []
        for directory in directories {
            guard FileManager.default.fileExists(atPath: directory.path) else { continue }
            guard let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
                continue
            }
            for url in contents where url.pathExtension == "canopyplugin" {
                guard let origin = PluginBundleOrigin(directory: directory) else {
                    NSLog("CanopyDeck: 拒绝未识别的插件目录 %@", directory.path)
                    continue
                }
                guard let pluginID = declaredPluginID(at: url) else { continue }
                if seenPluginIDs.contains(pluginID) {
                    NSLog("CanopyDeck: 跳过重复插件 %@ (%@)", pluginID, url.path)
                    continue
                }
                seenPluginIDs.insert(pluginID)
                loads.append((url, origin))
            }
        }
        for load in loads {
            Task {
                await self.loadBundle(at: load.url, origin: load.origin)
            }
        }
    }
    
    static func userPluginsDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CanopyDeck/Plugins")
    }

    static func developmentPluginsDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CanopyDeck/Plugins-Dev")
    }

    /// 插件页安装会话看到的已装载包。来源沿用装载时记住的目录种类。
    public func packagesForInstallSession() -> [PluginPageInstallSession.LoadedPackage] {
        xpcPlugins.compactMap { $0.loadedPackageForInstallSession() }
    }

    /// 替换或卸载改目录前结束该插件。发出 shutdownRequest，进程仍在则终止，并等它结束。这次退出不计崩溃。
    /// 进程没有结束时返回 false，目录保持原样。
    func endProcessBeforeDirectoryChange(pluginID: String) async -> Bool {
        guard let instance = plugin(forID: pluginID) else { return true }
        let ended = await instance.endBeforeDirectoryChange()
        guard ended else { return false }
        unregister(pluginID: pluginID)
        return true
    }

    private func defaultPluginDirectories() -> [URL] {
        var urls: [URL] = []
        if let resourceURL = Bundle.main.resourceURL?.appendingPathComponent("Plugins") {
            urls.append(resourceURL)
        }
        if let userPlugins = Self.userPluginsDirectory() {
            createPluginDirectory(userPlugins)
            urls.append(userPlugins)
        }
        if let devPlugins = Self.developmentPluginsDirectory() {
            createPluginDirectory(devPlugins)
            urls.append(devPlugins)
        }
        return urls
    }
    
    private func createPluginDirectory(_ url: URL) {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            NSLog("CanopyDeck: 无法创建插件目录 %@ (%@)", url.path, error.localizedDescription)
        }
    }
    
    /// 校验插件 Bundle 代码签名。不通过则拒载。
    func verifyCodeSignature(at bundleURL: URL, origin: PluginBundleOrigin, pluginID: String) -> Bool {
        PluginBundleGate.verify(at: bundleURL, origin: origin, pluginID: pluginID)
    }
    
    private func declaredPluginID(at bundleURL: URL) -> String? {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: plistURL),
              let pluginID = plist["CFBundleIdentifier"] as? String,
              !pluginID.isEmpty else {
            NSLog("CanopyDeck: 插件 Info.plist 缺少 CFBundleIdentifier %@", bundleURL.path)
            return nil
        }
        return pluginID
    }
    
    private func loadBundle(at bundleURL: URL, origin: PluginBundleOrigin) async {
        guard let pluginID = declaredPluginID(at: bundleURL) else { return }
        guard verifyCodeSignature(at: bundleURL, origin: origin, pluginID: pluginID) else { return }
        guard plugin(forID: pluginID) == nil else { return }

        let executableDir = bundleURL.appendingPathComponent("Contents/MacOS")
        guard let files = try? FileManager.default.contentsOfDirectory(at: executableDir, includingPropertiesForKeys: nil),
              let executable = files.first else {
            NSLog("CanopyDeck: 插件缺少可执行文件 %@", bundleURL.path)
            return
        }

        let instance = PluginProcessInstance(
            id: pluginID,
            service: IdlePluginService(),
            bundleURL: bundleURL,
            executableURL: executable
        )
        instance.rememberOrigin(origin)
        do {
            try await ensureRunning(instance)
            _ = try await loadPlugin(instance: instance)
            releaseProcessIfNotNeeded(instance)
        } catch {
            NSLog("CanopyDeck: 插件握手失败 %@ (%@)", pluginID, error.localizedDescription)
            instance.acknowledgePlannedExit()
            instance.terminate()
            if !instance.isDegraded {
                instance.markDegraded()
            }
        }
    }

    /// 声明了常驻指示器且已启用的插件保持运行。停用的、以及只有命令的插件握手后退出，热键留下。
    private func releaseProcessIfNotNeeded(_ instance: PluginProcessInstance) {
        guard instance.isProcessRunning else { return }
        if !isEnabled(pluginID: instance.id) {
            unregisterCommandChrome(instance.id)
            instance.requestShutdown()
            return
        }
        let declaresIndicator = instance.descriptor?.indicator != nil
        if !declaresIndicator && expandedScreenCount == 0 && instance.isIdle {
            instance.requestShutdown()
        }
    }

    private func launchIfNeeded(_ instance: PluginProcessInstance) {
        let declaresIndicator = instance.descriptor?.indicator != nil
        let wantsProcess = isEnabled(pluginID: instance.id) && (declaresIndicator || expandedScreenCount > 0)
        guard wantsProcess else { return }
        Task { try? await self.ensureRunning(instance) }
    }

    private func ensureRunning(_ instance: PluginProcessInstance) async throws {
        if instance.isProcessRunning { return }
        guard instance.executableURL != nil else { return }
        if let existing = launchTasks[instance.id] {
            try await existing.value
            return
        }
        let task = Task { @MainActor in
            try await self.spawnAndHandshake(instance)
        }
        launchTasks[instance.id] = task
        defer { launchTasks[instance.id] = nil }
        try await task.value
    }

    private func spawnAndHandshake(_ instance: PluginProcessInstance) async throws {
        guard let executable = instance.executableURL else { return }
        instance.prepareForRelaunch()
        let hostToPlugin = Pipe()
        let pluginToHost = Pipe()
        let process = Process()
        process.executableURL = executable
        process.standardInput = hostToPlugin
        process.standardOutput = pluginToHost
        let transport = PluginPipeHostTransport(
            readHandle: pluginToHost.fileHandleForReading,
            writeHandle: hostToPlugin.fileHandleForWriting
        )
        bindHostCallbacks(transport: transport, instance: instance)
        let pluginID = instance.id
        let bundleURL = instance.bundleURL
        let origin = instance.bundleOrigin
        let noteExit: @Sendable () -> Void = { [weak self, weak instance] in
            Task { @MainActor in
                instance?.noteConnectionEnded { _ in
                    guard let bundleURL, let origin else { return }
                    self?.relaunch(bundleURL: bundleURL, origin: origin, pluginID: pluginID)
                }
            }
        }
        transport.onDisconnect = noteExit
        process.terminationHandler = { _ in noteExit() }
        instance.replaceRuntime(service: transport, process: process)
        try process.run()
        try? hostToPlugin.fileHandleForReading.close()
        try? pluginToHost.fileHandleForWriting.close()
        if instance.descriptor != nil {
            _ = try await instance.handshake()
            // 只有命令的插件握手后会退出。下次热键再拉起时，新进程必须在执行前拿到已保存的偏好。
            await deliverStoredPreferences(to: instance)
        }
    }

    private func bindHostCallbacks(transport: PluginPipeHostTransport, instance: PluginProcessInstance) {
        let adapter = PluginInstanceHostAdapter()
        instance.retainHostAdapter(adapter)
        transport.onPublishSnapshot = { adapter.publish(snapshot: $0) }
        transport.onUpdateEngaged = { adapter.update(engaged: $0) }
        transport.onRequestSurfaceAction = { adapter.request(surfaceAction: $0) }
        transport.onLogEntry = { adapter.log(entry: $0) }
    }

    private func relaunch(bundleURL: URL, origin: PluginBundleOrigin, pluginID: String) {
        detachTerminated(pluginID: pluginID)
        Task {
            await loadBundle(at: bundleURL, origin: origin)
        }
    }

    private func detachTerminated(pluginID: String) {
        unregisterCommandChrome(pluginID)
        xpcPlugins.removeAll { $0.id == pluginID }
    }

    private func registerCommandChrome(for instance: PluginProcessInstance) {
        guard isEnabled(pluginID: instance.id), let descriptor = instance.descriptor else { return }
        unregisterCommandChrome(instance.id)
        for cmd in descriptor.commands {
            // 命令不是面板。结果走实况返回栈或轻提示，不再登记空的命令面。
            // 有用户覆盖时用覆盖，否则用插件声明。
            guard let shortcut = effectiveShortcut(pluginID: instance.id, command: cmd), !shortcut.isEmpty else { continue }
            let normalized = GlobalHotKey(shortcut: shortcut)?.rawRepresentation ?? shortcut
            hotKeyConflicts.removeAll { conflict in
                switch conflict {
                case .conflict(let raw, _), .invalidFormat(let raw), .systemRegistrationFailed(let raw):
                    return raw == shortcut || raw == normalized
                }
            }
            do {
                try GlobalHotKeyManager.shared.register(
                    shortcut: shortcut,
                    pluginID: instance.id,
                    commandID: cmd.id
                ) { [weak self] in
                    self?.triggerCommand(pluginID: instance.id, command: cmd)
                }
            } catch let error as GlobalHotKeyError {
                hotKeyConflicts.append(error)
                onHotKeyConflict?(error)
            } catch {
                NSLog("CanopyDeck: 热键注册失败 %@ (%@)", instance.id, error.localizedDescription)
            }
        }
    }

    private func unregisterCommandChrome(_ pluginID: String) {
        GlobalHotKeyManager.shared.unregisterCommands(forPluginID: pluginID)
        IslandSurfaceResolver.shared.unregisterCommands(forPluginID: pluginID)
    }

    /// 当前打开的插件。未打开时展开主槽是启动器
    public var openedPlugin: PluginProcessInstance? {
        guard let openedPluginID else { return nil }
        return plugin(forID: openedPluginID)
    }

    /// 进入插件页。不展开岛体，调用方按呈现方式自己决定要不要展开
    public func openPlugin(_ pluginID: String) {
        guard plugin(forID: pluginID) != nil else { return }
        if let ownerID = pageStack.ownerID, ownerID != pluginID {
            clearMainPageStack()
        }
        openedPluginID = pluginID
        launcherFieldArmed = false
        IslandWindowCoordinator.shared.resignKeyboard()
        pokeLauncherPresence()
    }

    /// 从插件页回到启动器，岛体保持展开
    public func closePlugin() {
        openedPluginID = nil
        clearMainPageStack()
        launcherFieldArmed = false
        IslandWindowCoordinator.shared.resignKeyboard()
        pokeLauncherPresence()
    }

    /// 收起后回到启动器。下次悬停或点击展开的仍是搜索，不是上次打开的插件
    public func noteIslandCollapsed() {
        openedPluginID = nil
        launcherQuery = ""
        launcherFieldArmed = false
        shortcutCapture = nil
        IslandWindowCoordinator.shared.resignKeyboard()
        stopLauncherPresence()
    }

    /// 启动器热键：展开到实况、清空当前插件，并让搜索框持键
    public func presentLauncher() {
        openedPluginID = nil
        launcherQuery = ""
        let displayID = targetDisplayID ?? IslandWindowCoordinator.shared.currentTargetDisplayID
        IslandWindowCoordinator.shared.showSurface(.pluginLive, on: displayID)
        armLauncherField()
        pokeLauncherPresence()
    }

    /// 点搜索框。悬停展开不走这里
    public func armLauncherField() {
        launcherFieldArmed = true
        launcherFocusGeneration += 1
        let displayID = targetDisplayID ?? IslandWindowCoordinator.shared.currentTargetDisplayID
        IslandWindowCoordinator.shared.requestKeyboard(on: displayID)
    }

    /// 搜索词命中的命令。空词返回全部已启用命令
    func matchingLauncherCommands() -> [(PluginProcessInstance, PluginCommand)] {
        let query = launcherQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return enabledPlugins.flatMap { plugin in
            (plugin.descriptor?.commands ?? []).map { (plugin, $0) }
        }
        .filter { plugin, command in
            guard !query.isEmpty else { return true }
            let pluginName = plugin.manifest?.name ?? plugin.id
            return command.name.lowercased().contains(query)
                || command.description.lowercased().contains(query)
                || pluginName.lowercased().contains(query)
        }
    }

    /// 回车执行当前搜索的第一条命令
    public func runLauncherSelection() {
        guard let first = matchingLauncherCommands().first else { return }
        triggerCommand(pluginID: first.0.id, command: first.1)
    }

    /// 启动器快捷键的键帽。搜索行只读这一份。
    var launcherShortcutSymbols: [String] {
        GlobalHotKey(shortcut: settingsStore.settings.launcherShortcut)?.keycapSymbols ?? []
    }

    /// 生效快捷键。有覆盖用覆盖，否则用声明。声明也没有时返回 nil
    public func effectiveShortcut(pluginID: String, command: PluginCommand) -> String? {
        let key = UserSettings.commandShortcutKey(pluginID: pluginID, commandID: command.id)
        if let override = settingsStore.settings.commandShortcutOverrides[key] {
            return override
        }
        return command.shortcut
    }

    public func hasShortcutOverride(pluginID: String, commandID: String) -> Bool {
        let key = UserSettings.commandShortcutKey(pluginID: pluginID, commandID: commandID)
        return settingsStore.settings.commandShortcutOverrides[key] != nil
    }

    public func beginShortcutCapture(_ target: ShortcutCaptureTarget) {
        shortcutCapture = target
        let displayID = targetDisplayID ?? IslandWindowCoordinator.shared.currentTargetDisplayID
        IslandWindowCoordinator.shared.requestKeyboard(on: displayID)
    }

    public func cancelShortcutCapture() {
        shortcutCapture = nil
        IslandWindowCoordinator.shared.resignKeyboard()
    }

    /// 录制中的按键。返回 true 表示这次按键已经归录制，不要再当成 Esc 收起
    public func consumeShortcutCapture(_ event: NSEvent) -> Bool {
        guard shortcutCapture != nil else { return false }
        if event.keyCode == 53 {
            cancelShortcutCapture()
            return true
        }
        guard let hotKey = GlobalHotKey(event: event) else { return true }
        commitShortcutCapture(hotKey)
        return true
    }

    public func clearShortcutOverride(pluginID: String, commandID: String) {
        let key = UserSettings.commandShortcutKey(pluginID: pluginID, commandID: commandID)
        settingsStore.update { settings in
            settings.commandShortcutOverrides.removeValue(forKey: key)
        }
        if let instance = plugin(forID: pluginID) {
            registerCommandChrome(for: instance)
        }
    }

    public func resetLauncherShortcut() {
        settingsStore.update { settings in
            settings.launcherShortcut = UserSettings.DEFAULT_LAUNCHER_SHORTCUT
        }
        registerLauncherHotKey()
    }

    private func commitShortcutCapture(_ hotKey: GlobalHotKey) {
        guard let capture = shortcutCapture else { return }
        let pluginID: String
        let commandID: String
        switch capture {
        case .launcher:
            pluginID = Self.LAUNCHER_PLUGIN_ID
            commandID = Self.LAUNCHER_COMMAND_ID
        case .command(let capturedPluginID, let capturedCommandID):
            pluginID = capturedPluginID
            commandID = capturedCommandID
        }
        if let owner = GlobalHotKeyManager.shared.owner(of: hotKey),
           owner.pluginID != pluginID || owner.commandID != commandID {
            hotKeyConflicts.append(
                .conflict(shortcut: hotKey.rawRepresentation, existingPluginID: owner.pluginID)
            )
            cancelShortcutCapture()
            return
        }
        settingsStore.update { settings in
            switch capture {
            case .launcher:
                settings.launcherShortcut = hotKey.rawRepresentation
            case .command(let capturedPluginID, let capturedCommandID):
                let key = UserSettings.commandShortcutKey(
                    pluginID: capturedPluginID,
                    commandID: capturedCommandID
                )
                settings.commandShortcutOverrides[key] = hotKey.rawRepresentation
            }
        }
        switch capture {
        case .launcher:
            registerLauncherHotKey()
        case .command(let capturedPluginID, _):
            if let instance = plugin(forID: capturedPluginID) {
                registerCommandChrome(for: instance)
            }
        }
        cancelShortcutCapture()
    }

    private func registerLauncherHotKey() {
        let shortcut = settingsStore.settings.launcherShortcut
        let normalized = GlobalHotKey(shortcut: shortcut)?.rawRepresentation ?? shortcut
        forgetHotKeyConflicts(matching: shortcut, also: normalized)
        GlobalHotKeyManager.shared.unregisterCommands(forPluginID: Self.LAUNCHER_PLUGIN_ID)
        do {
            try GlobalHotKeyManager.shared.register(
                shortcut: shortcut,
                pluginID: Self.LAUNCHER_PLUGIN_ID,
                commandID: Self.LAUNCHER_COMMAND_ID
            ) { [weak self] in
                self?.presentLauncher()
            }
        } catch let error as GlobalHotKeyError {
            hotKeyConflicts.append(error)
            onHotKeyConflict?(error)
        } catch {
            NSLog("CanopyDeck: 启动器热键注册失败 %@", error.localizedDescription)
        }
    }

    private func forgetHotKeyConflicts(matching shortcut: String, also normalized: String) {
        hotKeyConflicts.removeAll { conflict in
            switch conflict {
            case .conflict(let raw, _), .invalidFormat(let raw), .systemRegistrationFailed(let raw):
                return raw == shortcut || raw == normalized
            }
        }
    }

    private func rememberCommandMessage(_ message: String?, pluginID: String) {
        guard let message, !message.isEmpty else { return }
        lastCommandMessages[pluginID] = message
    }

    private func deliverExpansionToCurrentFocus() {
        guard expandedScreenCount > 0 else { return }
        guard xpcLifecycleOwner == nil, let plugin = activePlugin else { return }
        xpcLifecycleOwner = plugin
        let displayID = pendingExpandDisplayID
        if plugin.isProcessRunning || plugin.executableURL == nil {
            plugin.onExpand(displayID: displayID)
            return
        }
        Task { @MainActor in
            try? await self.ensureRunning(plugin)
            guard self.expandedScreenCount > 0, self.xpcLifecycleOwner === plugin else { return }
            plugin.onExpand(displayID: displayID)
        }
    }

    /// 屏幕展开态变化上报（多屏引用计数与 displayID 通道，AGENTS.md 2.8）：
    /// 全平台展开计数 0→1 派发 onExpand(displayID:)，1→0 向同一插件闭环派发 onCollapse(displayID:)
    public func noteIslandExpansionDidChange(isExpanded: Bool, displayID: UInt32 = 0) {
        if isExpanded {
            expandedScreenCount += 1
            if expandedScreenCount == 1 {
                pendingExpandDisplayID = displayID
                deliverExpansionToCurrentFocus()
            }
        } else {
            guard expandedScreenCount > 0 else { return }
            expandedScreenCount -= 1
            if expandedScreenCount == 0 {
                stopLauncherPresence()
                xpcLifecycleOwner?.onCollapse(displayID: displayID)
                xpcLifecycleOwner = nil
                for plugin in enabledPlugins where plugin.isIdle {
                    plugin.requestShutdown()
                }
            }
        }
        if isExpanded {
            pokeLauncherPresence()
        }
    }

    /// 声明了启动器卡片、且当前启用的插件。优先级高的在前，同优先级按插件 ID 排序。
    private func launcherCardPlugins() -> [PluginProcessInstance] {
        enabledPlugins
            .filter { $0.descriptor?.showsLauncherCard == true }
            .sorted { lhs, rhs in
                if lhs.effectivePriority != rhs.effectivePriority {
                    return lhs.effectivePriority > rhs.effectivePriority
                }
                return lhs.id < rhs.id
            }
    }

    /// 实际画在启动器上的常驻插件。没选过时取优先级靠前的若干个，选过之后只认名单，并且不超过上限。
    public func residentPlugins() -> [PluginProcessInstance] {
        let capable = launcherCardPlugins()
        let limit = SettingsLimits.LAUNCHER_RESIDENT_LIMIT
        if let chosen = settingsStore.settings.launcherResidentPluginIDs {
            return Array(capable.filter { chosen.contains($0.id) }.prefix(limit))
        }
        return Array(capable.prefix(limit))
    }

    public func isLauncherResident(_ pluginID: String) -> Bool {
        residentPlugins().contains { $0.id == pluginID }
    }

    /// 还没常驻、且名额已满时不能再打开。已经常驻的可以关掉。
    public func canEditLauncherResident(_ pluginID: String) -> Bool {
        if isLauncherResident(pluginID) { return true }
        return residentPlugins().count < SettingsLimits.LAUNCHER_RESIDENT_LIMIT
    }

    public func launcherResidentHint(for pluginID: String) -> String? {
        guard !isLauncherResident(pluginID),
              residentPlugins().count >= SettingsLimits.LAUNCHER_RESIDENT_LIMIT else {
            return nil
        }
        return "最多常驻 \(SettingsLimits.LAUNCHER_RESIDENT_LIMIT) 个"
    }

    public func setLauncherResident(_ isOn: Bool, pluginID: String) {
        guard plugin(forID: pluginID)?.descriptor?.showsLauncherCard == true else { return }
        var chosen = settingsStore.settings.launcherResidentPluginIDs
            ?? Set(residentPlugins().map(\.id))
        if isOn {
            if !isLauncherResident(pluginID),
               residentPlugins().count >= SettingsLimits.LAUNCHER_RESIDENT_LIMIT {
                return
            }
            chosen.insert(pluginID)
        } else {
            chosen.remove(pluginID)
        }
        settingsStore.update { settings in
            settings.launcherResidentPluginIDs = chosen
        }
        pokeLauncherPresence()
    }

    private func needsFinderContext(_ plugin: PluginProcessInstance) -> Bool {
        plugin.descriptor?.commands.contains { $0.contexts.contains(.finderTargets) } == true
    }

    /// 启动器可见时刷新常驻插件。打开了需要访达路径的插件页时，只刷新那一个。
    private func pokeLauncherPresence() {
        guard expandedScreenCount > 0 else {
            stopLauncherPresence()
            return
        }
        let openedNeedsFinder = openedPlugin.map { needsFinderContext($0) } ?? false
        let hasWork = openedPluginID == nil ? !residentPlugins().isEmpty : openedNeedsFinder
        guard hasWork else {
            stopLauncherPresence()
            return
        }
        if launcherPresenceTask == nil {
            launcherPresenceTask = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.refreshLauncherPresence()
                    let nanos = UInt64(FluidTheme.Timing.LAUNCHER_CONTEXT_INTERVAL * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: nanos)
                }
            }
        } else {
            Task { await self.refreshLauncherPresence() }
        }
    }

    private func stopLauncherPresence() {
        launcherPresenceTask?.cancel()
        launcherPresenceTask = nil
    }

    private func refreshLauncherPresence() async {
        if let existing = launcherContextRefresh {
            await existing.value
            return
        }
        let task = Task { @MainActor in
            await self.refreshLauncherPresenceNow()
        }
        launcherContextRefresh = task
        await task.value
        launcherContextRefresh = nil
    }

    private func refreshLauncherPresenceNow() async {
        guard expandedScreenCount > 0 else { return }
        if openedPluginID == nil {
            for plugin in residentPlugins() {
                try? await ensureRunning(plugin)
            }
        }
        let targets: [PluginProcessInstance]
        if let opened = openedPlugin, needsFinderContext(opened) {
            targets = [opened]
        } else if openedPluginID == nil {
            targets = residentPlugins().filter { needsFinderContext($0) }
        } else {
            targets = []
        }
        guard !targets.isEmpty else { return }
        let parameters = await finderContextParameters()
        for plugin in targets {
            guard expandedScreenCount > 0, !Task.isCancelled else { return }
            try? await ensureRunning(plugin)
            guard expandedScreenCount > 0, !Task.isCancelled else { return }
            guard plugin.isProcessRunning || plugin.executableURL == nil else { continue }
            await plugin.deliverLauncherContext(parameters)
        }
    }

    private func finderContextParameters() async -> [String: String] {
        do {
            let paths = try await FinderTargetResolver.resolve()
            return [PluginCommandContext.finderTargets.rawValue: paths.joined(separator: "\n")]
        } catch let failure as FinderTargetResolver.Failure {
            return [PluginCommandContext.finderTargetsMessageKey: failure.message]
        } catch {
            return [PluginCommandContext.finderTargetsMessageKey: "无法读取 Finder 窗口"]
        }
    }
}

/// 尚未拉起进程时占位。任何调用都是集成错误。
private final class IdlePluginService: CanopyPluginService, @unchecked Sendable {
    func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
        throw CanopyPluginXPCError.remoteError
    }
    func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        throw CanopyPluginXPCError.remoteError
    }
    func perform(action: PluginAction) async throws -> PluginCommandResult {
        throw CanopyPluginXPCError.remoteError
    }
    func onExpand(displayID: UInt32) {}
    func onCollapse(displayID: UInt32) {}
    func shutdownRequest() {}
    func applyPreferences(values: PluginPreferenceValues) {}
}
