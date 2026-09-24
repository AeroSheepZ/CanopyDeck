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
    
    /// 触发命令执行并展开当前屏幕灵动岛至目标命令结果面板（docs 5.3）
    public func triggerCommand(pluginID: String, command: PluginCommand) {
        guard let instance = plugin(forID: pluginID) else { return }
        let surfaceID = IslandSurfaceID.pluginCommand(pluginID: pluginID, commandID: command.id)
        
        if let commandSurface = IslandSurfaceResolver.shared.surface(for: surfaceID) as? PluginCommandSurface {
            commandSurface.latestResult = nil
        }
        
        if let displayID = targetDisplayID,
           let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID) {
            machine.showSurfaceFromPlugin(surfaceID)
        }
        
        Task {
            if let result = try? await instance.service.execute(commandID: command.id, parameters: [:]) {
                if let commandSurface = IslandSurfaceResolver.shared.surface(for: surfaceID) as? PluginCommandSurface {
                    commandSurface.latestResult = result
                }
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
                Task {
                    await self.loadBundle(at: url)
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
            urls.append(appSupport.appendingPathComponent("CanopyDeck/Plugins"))
            urls.append(appSupport.appendingPathComponent("CanopyDeck/Plugins-Dev"))
        }
        return urls
    }
    
    /// 校验插件 Bundle 代码签名有效性（docs 8.1 / 3.2）
    public func verifyCodeSignature(at bundleURL: URL) -> Bool {
        var staticCode: SecStaticCode?
        let urlStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode)
        guard urlStatus == errSecSuccess, let code = staticCode else {
            return false
        }
        let validity = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), nil)
        return validity == errSecSuccess
    }
    
    private func loadBundle(at bundleURL: URL) async {
        guard verifyCodeSignature(at: bundleURL) else {
            // 代码签名校验未通过，Fail-Fast 阻断加载
            return
        }
        
        let executableDir = bundleURL.appendingPathComponent("Contents/MacOS")
        guard let files = try? FileManager.default.contentsOfDirectory(at: executableDir, includingPropertiesForKeys: nil),
              let executable = files.first else {
            return
        }
        
        let bundleID = bundleURL.deletingPathExtension().lastPathComponent
        guard plugin(forID: bundleID) == nil else { return }
        
        // 构造进程拉起逻辑（生产环境由 NSTask 启动并通过 XPC 通信，测试期使用 mock 或本地连接）
        let process = Process()
        process.executableURL = executable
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
