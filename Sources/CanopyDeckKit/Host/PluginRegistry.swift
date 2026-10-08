import Foundation
import AppKit
import CoreGraphics
import Security
import CanopyPluginSPI

/// 插件注册表与激活仲裁中心：多插件注册、优先级仲裁、生命周期派发与 XPC 进程生命周期的唯一事实来源
@Observable
@MainActor
public final class PluginRegistry {
    public static let shared = PluginRegistry()
    
    /// 全部已注册托管的插件实例（始终按优先级升序排列）
    public private(set) var xpcPlugins: [PluginProcessInstance] = []
    
    /// 当前处于展开态的屏幕计数（生命周期引用计数）
    private var expandedScreenCount = 0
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
    
    /// 按优先级从高到低排列的紧凑指示器。第一个进左耳翼，其余进右耳翼。
    var indicatorsByPriority: [PluginIndicatorContent] {
        enabledPlugins
            .sorted { $0.effectivePriority > $1.effectivePriority }
            .compactMap { $0.currentSnapshot?.indicatorContent }
    }
    
    /// 压在实况根页面之上的主槽页面。空栈表示正在显示焦点插件的实时 `mainContent`。
    public private(set) var pushedMainPages: [PluginContent] = []
    
    var isPresentingPushedPage: Bool { !pushedMainPages.isEmpty }
    
    var presentedMainContent: PluginContent? {
        if let top = pushedMainPages.last { return top }
        return activePlugin?.currentSnapshot?.mainContent
    }
    
    /// 带快照的结果写回当前页：根页更新实况，已压入的页替换栈顶。只有纯消息才压入新页。
    func pushCommandResult(_ result: PluginCommandResult, plugin: PluginProcessInstance? = nil) {
        if let snapshot = result.snapshot {
            let page: PluginContent
            if let message = result.message {
                page = .stack([
                    .text(message, style: PluginTextStyle(fontScale: .small, isSecondary: true)),
                    snapshot.mainContent
                ], spacing: .regular)
            } else {
                page = snapshot.mainContent
            }
            if isPresentingPushedPage {
                pushedMainPages[pushedMainPages.count - 1] = page
            } else {
                (plugin ?? activePlugin)?.applySnapshot(snapshot)
            }
            return
        }
        if let message = result.message {
            pushedMainPages.append(.text(message, style: PluginTextStyle()))
        }
    }
    
    func popMainPage() {
        guard !pushedMainPages.isEmpty else { return }
        pushedMainPages.removeLast()
    }
    
    func clearMainPageStack() {
        pushedMainPages.removeAll()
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
    }
    
    /// 异步加载并握手 XPC 插件（含偏好全量下发、命令面板注册与全局热键注册，docs 6.4 / B4）
    public func loadPlugin(instance: PluginProcessInstance) async throws -> PluginDescriptor {
        let descriptor = try await instance.handshake()
        guard descriptor.manifest.id == instance.id else {
            instance.markDegraded()
            throw CanopyPluginXPCError.invalidResponse
        }
        register(instance)
        
        // 1. 偏好全量下发通道（docs 6.4）：合并 schema 默认值与已持久化值（含 Keychain 凭据）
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
        for (k, v) in saved {
            initialValues[k] = v
        }
        instance.applyPreferences(values: initialValues)
        
        // 2. 动态命令面板注册与全局热键注册（docs 5.3 B4）
        for cmd in descriptor.commands {
            let surfaceID = IslandSurfaceID.pluginCommand(pluginID: instance.id, commandID: cmd.id)
            let surface = PluginCommandSurface(pluginID: instance.id, command: cmd, pluginRegistry: self)
            IslandSurfaceResolver.shared.registerBuiltin(surface, for: surfaceID)
            
            if let shortcut = cmd.shortcut, !shortcut.isEmpty {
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
                    // 非预期异常直接记录
                }
            }
        }
        
        // 3. 插件界面动作路由（含 C2 专用展开路径）
        instance.onSurfaceActionRequested = { [weak self] action in
            self?.handlePluginSurfaceAction(action, pluginID: instance.id)
        }
        
        // 4. 插件熔断降级清理
        instance.onDegraded = { [weak self] in
            GlobalHotKeyManager.shared.unregisterCommands(forPluginID: instance.id)
            IslandSurfaceResolver.shared.unregisterCommands(forPluginID: instance.id)
            self?.noteIslandExpansionDidChange(isExpanded: false)
        }
        
        return descriptor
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
            let surfaceID = IslandSurfaceID.pluginCommand(pluginID: pluginID, commandID: commandID)
            machine.showSurfaceFromPlugin(surfaceID)
        }
    }
    
    /// 触发命令：展开实况通道，把结果压进主槽返回栈（docs 5.3 / R3）。
    public func triggerCommand(pluginID: String, command: PluginCommand) {
        guard let instance = plugin(forID: pluginID) else { return }
        
        if let displayID = targetDisplayID,
           let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID) {
            machine.showSurfaceFromPlugin(.pluginLive)
        }
        
        Task {
            do {
                let result = try await instance.service.execute(commandID: command.id, parameters: [:])
                self.pushCommandResult(result, plugin: instance)
            } catch {
                self.pushCommandResult(PluginCommandResult(message: "命令执行失败: \(error.localizedDescription)"))
            }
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
        settingsStore.update { settings in
            if isEnabled {
                settings.disabledPluginIDs.remove(pluginID)
            } else {
                settings.disabledPluginIDs.insert(pluginID)
                // 闲置退出机制（docs 3.2）：停用后主动通知插件退出释放资源
                plugin(forID: pluginID)?.requestShutdown()
            }
        }
    }
    
    /// 当前处于启用且非降级状态的插件（始终按优先级升序）
    public var enabledPlugins: [PluginProcessInstance] {
        return xpcPlugins.filter { isEnabled(pluginID: $0.id) && !$0.isDegraded }
    }
    
    // MARK: - 激活仲裁
    
    /// 当前激活的插件（零面孔铁律 docs 5.2 / AGENTS.md 2.8）：
    /// 启用中非降级且 isEngaged 的最高优先级插件胜出；全部无实况时坚决返回 nil（自然回落空态占位）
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
        let directories = searchURLs ?? defaultPluginDirectories()
        for directory in directories {
            guard FileManager.default.fileExists(atPath: directory.path) else { continue }
            guard let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
                continue
            }
            for url in contents where url.pathExtension == "canopyplugin" {
                let origin = PluginBundleOrigin(directory: directory)
                Task {
                    await self.loadBundle(at: url, origin: origin)
                }
            }
        }
    }
    
    private func defaultPluginDirectories() -> [URL] {
        var urls: [URL] = []
        if let resourceURL = Bundle.main.resourceURL?.appendingPathComponent("Plugins") {
            urls.append(resourceURL)
        }
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let userPlugins = appSupport.appendingPathComponent("CanopyDeck/Plugins")
            let devPlugins = appSupport.appendingPathComponent("CanopyDeck/Plugins-Dev")
            createPluginDirectory(userPlugins)
            createPluginDirectory(devPlugins)
            urls.append(userPlugins)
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
    
    /// 校验插件 Bundle 代码签名（docs 8.1）。不通过则拒载。
    func verifyCodeSignature(at bundleURL: URL, origin: PluginBundleOrigin, pluginID: String) -> Bool {
        var staticCode: SecStaticCode?
        let urlStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode)
        guard urlStatus == errSecSuccess, let code = staticCode else {
            NSLog("CanopyDeck: 无法读取插件签名 %@", bundleURL.path)
            return false
        }
        let validity = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), nil)
        guard validity == errSecSuccess else {
            NSLog("CanopyDeck: 插件签名无效 %@", bundleURL.path)
            return false
        }
        
        var information: CFDictionary?
        let infoStatus = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        guard infoStatus == errSecSuccess, let info = information as? [String: Any] else {
            NSLog("CanopyDeck: 无法读取插件签名信息 %@", bundleURL.path)
            return false
        }
        
        guard let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value else {
            NSLog("CanopyDeck: 无法读取插件签名标志 %@", pluginID)
            return false
        }
        let isAdHoc = (flags & SecCodeSignatureFlags.adhoc.rawValue) != 0
        let signatureIdentifier = info[kSecCodeInfoIdentifier as String] as? String
        guard signatureIdentifier == pluginID else {
            NSLog("CanopyDeck: 插件签名标识符与 Info.plist 不一致 %@ / %@", signatureIdentifier ?? "nil", pluginID)
            return false
        }
        
        switch origin {
        case .user:
            guard !isAdHoc else {
                NSLog("CanopyDeck: 用户插件目录拒绝 ad-hoc 签名 %@", pluginID)
                return false
            }
            return true
        case .development:
            return pinDevelopmentCodeHash(info: info, pluginID: pluginID)
        case .bundled:
            return true
        }
    }
    
    private func pinDevelopmentCodeHash(info: [String: Any], pluginID: String) -> Bool {
        guard let cdhash = info[kSecCodeInfoUnique as String] as? Data else {
            NSLog("CanopyDeck: 开发插件缺少 cdhash %@", pluginID)
            return false
        }
        let hex = cdhash.map { String(format: "%02x", $0) }.joined()
        let store = devCodeHashStoreURL()
        var pins = (try? Data(contentsOf: store)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        if let pinned = pins[pluginID] {
            guard pinned == hex else {
                NSLog("CanopyDeck: 开发插件 cdhash 与首次信任不一致 %@", pluginID)
                return false
            }
            return true
        }
        pins[pluginID] = hex
        guard let data = try? JSONSerialization.data(withJSONObject: pins, options: [.prettyPrinted]) else {
            return false
        }
        do {
            try data.write(to: store, options: .atomic)
        } catch {
            NSLog("CanopyDeck: 无法写入开发插件 cdhash 钉扎 %@", error.localizedDescription)
            return false
        }
        return true
    }
    
    private func devCodeHashStoreURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("CanopyDeck/dev-cdhash-pins.json")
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
        
        // 匿名 NSXPCListener 的 endpoint 含 Mach port，公开 API 只允许 NSXPCCoder 编码，
        // 写不进管道。业务帧暂时仍走标准输入输出；身份、签名、退出计数与返回栈不依赖这条通道。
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
        let instance = PluginProcessInstance(
            id: pluginID,
            service: transport,
            bundleURL: bundleURL,
            executableURL: executable,
            process: process
        )
        transport.onPublishSnapshot = { [weak instance] snapshot in
            Task { @MainActor in
                instance?.applySnapshot(snapshot)
            }
        }
        transport.onUpdateEngaged = { [weak instance] engaged in
            Task { @MainActor in
                instance?.applyEngaged(engaged)
            }
        }
        transport.onRequestSurfaceAction = { [weak instance] action in
            Task { @MainActor in
                instance?.applySurfaceAction(action)
            }
        }
        let noteExit: @Sendable () -> Void = { [weak self, weak instance] in
            Task { @MainActor in
                instance?.noteConnectionEnded { bundleURL in
                    self?.relaunch(bundleURL: bundleURL, origin: origin, pluginID: pluginID)
                }
            }
        }
        transport.onDisconnect = noteExit
        process.terminationHandler = { _ in noteExit() }
        
        do {
            try process.run()
        } catch {
            NSLog("CanopyDeck: 插件进程拉起失败 %@ (%@)", pluginID, error.localizedDescription)
            return
        }
        try? hostToPlugin.fileHandleForReading.close()
        try? pluginToHost.fileHandleForWriting.close()
        
        do {
            _ = try await loadPlugin(instance: instance)
        } catch {
            NSLog("CanopyDeck: 插件握手失败 %@ (%@)", pluginID, error.localizedDescription)
            instance.acknowledgePlannedExit()
            process.terminate()
            instance.markDegraded()
        }
    }
    
    private func relaunch(bundleURL: URL, origin: PluginBundleOrigin, pluginID: String) {
        detachTerminated(pluginID: pluginID)
        Task {
            await loadBundle(at: bundleURL, origin: origin)
        }
    }
    
    private func detachTerminated(pluginID: String) {
        GlobalHotKeyManager.shared.unregisterCommands(forPluginID: pluginID)
        IslandSurfaceResolver.shared.unregisterCommands(forPluginID: pluginID)
        xpcPlugins.removeAll { $0.id == pluginID }
    }
    
    // MARK: - 生命周期引用计数
    
    /// 屏幕展开态变化上报（多屏引用计数与 displayID 通道，AGENTS.md 2.8 / docs 4.2）：
    /// 全平台展开计数 0→1 派发 onExpand(displayID:)，1→0 向同一插件闭环派发 onCollapse(displayID:)
    public func noteIslandExpansionDidChange(isExpanded: Bool, displayID: UInt32 = 0) {
        if isExpanded {
            expandedScreenCount += 1
            if expandedScreenCount == 1 {
                xpcLifecycleOwner = activePlugin
                xpcLifecycleOwner?.onExpand(displayID: displayID)
            }
        } else {
            guard expandedScreenCount > 0 else { return }
            expandedScreenCount -= 1
            if expandedScreenCount == 0 {
                xpcLifecycleOwner?.onCollapse(displayID: displayID)
                xpcLifecycleOwner = nil
                
                // 闲置资源回收治理（docs 3.2）：全屏收起且插件闲置（无界面承载与实况）时派发退出
                for plugin in enabledPlugins where plugin.isIdle {
                    plugin.requestShutdown()
                }
            }
        }
    }
}

enum PluginBundleOrigin: Sendable {
    case bundled
    case user
    case development
    
    init(directory: URL) {
        if directory.lastPathComponent == "Plugins-Dev" {
            self = .development
        } else if directory.path.contains("Application Support") {
            self = .user
        } else {
            self = .bundled
        }
    }
}
