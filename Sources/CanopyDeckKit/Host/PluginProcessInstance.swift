import Foundation
import CanopyPluginSPI

/// XPC 插件进程生命周期治理代理实体（运行于宿主主线程状态域）
@Observable
@MainActor
public final class PluginProcessInstance: Identifiable {
    /// 插件唯一标识符（不可变常量，满足 Identifiable 非隔离要求）
    public nonisolated let id: String
    
    /// 握手取得的插件元数据
    public private(set) var manifest: PluginManifest?
    /// 握手取得的静态描述
    public private(set) var descriptor: PluginDescriptor?
    /// 插件最新推送的动态状态快照
    public private(set) var currentSnapshot: PluginSnapshot?
    /// 插件当前是否持有实况内容（用于激活仲裁）
    public private(set) var isEngaged: Bool = false
    /// 插件是否已降级熔断（因版本不匹配或连续崩溃超阈值阻断）
    public private(set) var isDegraded: Bool = false
    
    /// 插件生效优先级数值（内聚封装，消除外部深层 Message Chains）
    public var effectivePriority: Int {
        manifest?.priority.rawValue ?? descriptor?.manifest.priority.rawValue ?? 0
    }
    
    /// 插件 bundle 路径（若从磁盘扫描加载）
    public let bundleURL: URL?
    /// 插件可执行文件路径
    public let executableURL: URL?
    /// 扫描时认下的目录种类。崩溃重拉要用它，不能再猜。
    var bundleOrigin: PluginBundleOrigin?
    /// 类型安全的插件服务接口。进程重新拉起时替换。
    public private(set) var service: any CanopyPluginService

    /// 连续崩溃历史记录时间戳
    private var crashHistory: [Date] = []
    /// 熔断窗口时长（秒）
    private let crashWindowSeconds: TimeInterval
    /// 熔断最大允许崩溃次数
    private let maxCrashCount: Int
    /// engaged 状态防抖时长
    private let debounceInterval: TimeInterval
    
    /// engaged 状态防抖任务
    private var engagedDebounceTask: Task<Void, Never>?
    
    /// 宿主回调通知闭包
    public var onSnapshotUpdated: ((PluginSnapshot) -> Void)?
    public var onEngagedChanged: ((Bool) -> Void)?
    public var onSurfaceActionRequested: ((PluginSurfaceAction) -> Void)?
    public var onDegraded: (() -> Void)?
    
    /// 底层连接引用（可选，用于真实 XPC 连接）
    private var connection: NSXPCConnection?
    /// 宿主回调适配器。XPC 桥只弱引用它，必须由实例自己留住。
    private var hostAdapter: PluginInstanceHostAdapter?
    /// 底层子进程引用（可选，用于 Process 运行管控）
    private var process: Process?
    /// 已经发出 shutdownRequest，或宿主主动结束。此后的退出不计崩溃。
    private var shutdownRequested = false
    /// 同一次退出只记一笔（连接失效与进程结束会各来一次）
    private var didRecordExit = false
    /// 合并窗口里还没提交的快照
    private var pendingSnapshot: PluginSnapshot?
    private var mergeWindowTask: Task<Void, Never>?
    
    public init(
        id: String,
        manifest: PluginManifest? = nil,
        service: any CanopyPluginService,
        bundleURL: URL? = nil,
        executableURL: URL? = nil,
        connection: NSXPCConnection? = nil,
        process: Process? = nil,
        maxCrashCount: Int = PluginProcessInstance.MAX_CRASH_COUNT,
        crashWindowSeconds: TimeInterval = PluginProcessInstance.CRASH_WINDOW_SECONDS,
        debounceInterval: TimeInterval = FluidTheme.Timing.ENGAGED_DEBOUNCE_INTERVAL
    ) {
        self.id = id
        self.manifest = manifest
        self.service = service
        self.bundleURL = bundleURL
        self.executableURL = executableURL
        self.connection = connection
        self.process = process
        self.maxCrashCount = maxCrashCount
        self.crashWindowSeconds = crashWindowSeconds
        self.debounceInterval = debounceInterval
    }
    
    /// 启动握手与版本对齐（Fail-Fast：版本不匹配直接标记降级并抛出异常）
    public func handshake() async throws -> PluginDescriptor {
        guard !isDegraded else {
            throw CanopyPluginXPCError.remoteError
        }
        
        do {
            let desc = try await service.descriptor(apiVersion: CanopyPluginXPCConstants.currentAPIVersion)
            guard desc.apiVersion == CanopyPluginXPCConstants.currentAPIVersion else {
                markDegraded()
                throw CanopyPluginXPCError.versionMismatch
            }
            self.descriptor = desc
            self.manifest = desc.manifest
            return desc
        } catch {
            markDegraded()
            throw error
        }
    }
    
    /// 熔断窗口内允许的崩溃次数
    public static let MAX_CRASH_COUNT = 3
    /// 熔断窗口时长
    public static let CRASH_WINDOW_SECONDS: TimeInterval = 30
    /// 替换或卸载前等待进程结束的轮询次数
    static let DIRECTORY_CHANGE_EXIT_POLLS = 50
    /// 每一轮等待的纳秒数
    static let DIRECTORY_CHANGE_EXIT_POLL_NANOSECONDS: UInt64 = 20_000_000

    /// 接收快照。窗口内后来的快照合并成窗口结束时的一次提交。
    public func applySnapshot(_ snapshot: PluginSnapshot) {
        guard !isDegraded else { return }
        if mergeWindowTask == nil {
            commitSnapshot(snapshot)
            armMergeWindow()
        } else {
            pendingSnapshot = snapshot
        }
    }

    private func armMergeWindow() {
        let interval = FluidTheme.Timing.SNAPSHOT_MERGE_INTERVAL
        mergeWindowTask = Task { @MainActor [weak self] in
            let nanos = UInt64(interval * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard let self, !Task.isCancelled else { return }
            self.mergeWindowTask = nil
            if let pending = self.pendingSnapshot {
                self.pendingSnapshot = nil
                self.commitSnapshot(pending)
                self.armMergeWindow()
            }
        }
    }

    private func commitSnapshot(_ snapshot: PluginSnapshot) {
        guard !isDegraded else { return }
        guard currentSnapshot != snapshot else { return }
        currentSnapshot = snapshot
        onSnapshotUpdated?(snapshot)
    }

    /// 接收 engaged 变更通知（带防抖保护，docs 4.2）
    public func applyEngaged(_ engaged: Bool) {
        guard !isDegraded else { return }
        guard isEngaged != engaged else {
            engagedDebounceTask?.cancel()
            engagedDebounceTask = nil
            return
        }
        
        engagedDebounceTask?.cancel()
        
        if debounceInterval <= 0 {
            self.isEngaged = engaged
            self.onEngagedChanged?(engaged)
            return
        }
        
        let interval = debounceInterval
        engagedDebounceTask = Task { @MainActor [weak self] in
            let nanos = UInt64(interval * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self, !self.isDegraded else { return }
            self.isEngaged = engaged
            self.onEngagedChanged?(engaged)
        }
    }
    
    /// 接收界面动作请求
    public func applySurfaceAction(_ action: PluginSurfaceAction) {
        guard !isDegraded else { return }
        onSurfaceActionRequested?(action)
    }
    
    /// 记录并处理一次非预期退出/崩溃
    /// - Returns: true 表示允许重试拉起；false 表示已触发限次熔断，降级剔除
    @discardableResult
    public func recordCrash(at date: Date = Date()) -> Bool {
        let cutoff = date.addingTimeInterval(-crashWindowSeconds)
        crashHistory.append(date)
        crashHistory.removeAll { $0 < cutoff }
        
        if crashHistory.count >= maxCrashCount {
            markDegraded()
            return false
        }
        return true
    }
    
    /// 显式标记降级熔断
    public func markDegraded() {
        engagedDebounceTask?.cancel()
        engagedDebounceTask = nil
        mergeWindowTask?.cancel()
        mergeWindowTask = nil
        pendingSnapshot = nil
        self.isDegraded = true
        self.currentSnapshot = nil
        self.isEngaged = false
        onDegraded?()
    }
    
    /// 重新恢复降级状态（用于用户显式重新启用或开发重载）
    public func resetDegraded() {
        self.isDegraded = false
        self.crashHistory.removeAll()
    }
    
    /// 插件当前是否处于闲置状态（无紧凑指示内容且非降级）。
    /// `isEngaged` 只参与展开焦点仲裁，不单独把进程留住（AGENTS.md 2.8）。
    public var isIdle: Bool {
        currentSnapshot?.indicatorContent == nil && !isDegraded
    }
    
    /// 插件运行状态描述文案（内聚封装，消除外部 Feature Envy）
    public func statusDescription(isEnabled: Bool) -> String {
        if isDegraded {
            return "已熔断降级 (异常崩溃)"
        }
        let priority = manifest?.priority ?? descriptor?.manifest.priority ?? .contextualMedia
        let priorityText: String
        switch priority {
        case .passiveStatus: priorityText = "被动状态"
        case .contextualMedia: priorityText = "上下文媒体"
        case .physicalInteraction: priorityText = "物理高频交互"
        }
        guard isEnabled else { return "\(priorityText) · 已停用" }
        return "\(priorityText) · \(isEngaged ? "实况中" : "待命")"
    }
    
    /// 生命周期派发：灵动岛展开（带 displayID 通道，docs 4.2）
    public func onExpand(displayID: UInt32) {
        guard !isDegraded else { return }
        service.onExpand(displayID: displayID)
    }
    
    /// 生命周期派发：灵动岛收起（带 displayID 通道，docs 4.2）
    public func onCollapse(displayID: UInt32) {
        guard !isDegraded else { return }
        service.onCollapse(displayID: displayID)
    }
    
    /// 请求插件闲置退出。发出之后的进程结束是正常退出，不计崩溃。
    /// 进程对象还在、但已经退出时，不再往旧管道写，避免对端关闭后的写入打断宿主。
    /// 还没有进程时（进程内服务）照常通知，那里没有管道可写。
    public func requestShutdown() {
        if let process, !process.isRunning { return }
        shutdownRequested = true
        service.shutdownRequest()
    }

    /// 安装会话要改用户插件目录时才走这里：先 `shutdownRequest`，进程仍在则 `terminate`，并等到它结束。这次退出不计崩溃。
    /// 进程还在、或等待被取消时返回 false，调用方不得改目录。
    func endBeforeDirectoryChange() async -> Bool {
        let running = process
        requestShutdown()
        guard let running else { return true }
        if running.isRunning {
            running.terminate()
        }
        if Task.isCancelled { return false }
        return await waitUntilExited(running)
    }

    /// 安装会话看到的这一份已装载包。只用握手写上的清单。
    func loadedPackageForInstallSession() -> PluginPageInstallSession.LoadedPackage? {
        guard let manifest else {
            NSLog("CanopyDeck: 已装载插件缺少清单 %@", id)
            return nil
        }
        return PluginPageInstallSession.LoadedPackage(
            id: id,
            name: manifest.name,
            description: manifest.description,
            origin: bundleOrigin,
            bundleURL: bundleURL
        )
    }

    private func waitUntilExited(_ running: Process) async -> Bool {
        var remaining = Self.DIRECTORY_CHANGE_EXIT_POLLS
        while running.isRunning && remaining > 0 {
            if Task.isCancelled { return false }
            remaining -= 1
            do {
                try await Task.sleep(nanoseconds: Self.DIRECTORY_CHANGE_EXIT_POLL_NANOSECONDS)
            } catch {
                return false
            }
        }
        return !running.isRunning
    }
    
    /// 宿主主动结束进程（握手失败、签名之后的拒载）。同样不计崩溃。
    public func acknowledgePlannedExit() {
        shutdownRequested = true
    }
    
    var isProcessRunning: Bool {
        process?.isRunning == true
    }

    func rememberOrigin(_ origin: PluginBundleOrigin) {
        bundleOrigin = origin
    }

    func prepareForRelaunch() {
        didRecordExit = false
        shutdownRequested = false
    }

    func replaceRuntime(service: any CanopyPluginService, process: Process) {
        self.service = service
        self.process = process
    }

    func retainHostAdapter(_ adapter: PluginInstanceHostAdapter) {
        hostAdapter = adapter
        adapter.instance = self
    }

    /// 连接失效或进程结束。同一次退出只处理一次；正常退出不计崩溃。
    func noteConnectionEnded(relaunch: (@MainActor (URL) -> Void)? = nil) {
        guard !didRecordExit else { return }
        didRecordExit = true
        guard !shutdownRequested else { return }
        let shouldRetry = recordCrash()
        guard shouldRetry, let bundleURL else { return }
        relaunch?(bundleURL)
    }
    
    /// 下发配置偏好值
    public func applyPreferences(values: PluginPreferenceValues) {
        guard !isDegraded else { return }
        service.applyPreferences(values: values)
    }

    /// 写完偏好帧再返回。命令进程重新拉起后，必须先于 `execute` 完成。
    func deliverPreferences(_ values: PluginPreferenceValues) async {
        guard !isDegraded else { return }
        if let pipe = service as? PluginPipeHostTransport {
            await pipe.sendPreferences(values)
            return
        }
        service.applyPreferences(values: values)
    }

    /// 写完启动器上下文再返回。插件用它刷新常驻摘要。
    func deliverLauncherContext(_ parameters: [String: String]) async {
        guard !isDegraded else { return }
        if let pipe = service as? PluginPipeHostTransport {
            await pipe.sendLauncherContext(parameters)
            return
        }
        service.applyLauncherContext(parameters)
    }
    
    /// 终止与清理底层连接及进程资源
    public func terminate() {
        engagedDebounceTask?.cancel()
        engagedDebounceTask = nil
        mergeWindowTask?.cancel()
        mergeWindowTask = nil
        pendingSnapshot = nil
        shutdownRequested = true
        service.shutdownRequest()
        connection?.invalidate()
        connection = nil
        hostAdapter = nil
        if let process, process.isRunning {
            process.terminate()
        }
        self.process = nil
    }
}

/// 把插件进程的宿主回调收口到主线程上的 `PluginProcessInstance`。
final class PluginInstanceHostAdapter: PluginHost, @unchecked Sendable {
    weak var instance: PluginProcessInstance?
    
    func publish(snapshot: PluginSnapshot) {
        let snapshot = snapshot
        Task { @MainActor in
            self.instance?.applySnapshot(snapshot)
        }
    }
    
    func request(surfaceAction: PluginSurfaceAction) {
        let action = surfaceAction
        Task { @MainActor in
            self.instance?.applySurfaceAction(action)
        }
    }
    
    func update(engaged: Bool) {
        let engaged = engaged
        Task { @MainActor in
            self.instance?.applyEngaged(engaged)
        }
    }
    
    func log(entry: PluginLogEntry) {
        NSLog("CanopyDeck plugin [%@]: %@", String(describing: entry.level), entry.message)
    }
}
