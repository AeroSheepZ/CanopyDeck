import Foundation
import CanopyPluginSPI

/// 紧凑态首选指标枚举（消除 Primitive Obsession 异味，强类型定义）
public enum PrimaryMetric: String, Sendable, Codable {
    case cpu
    case memory
}

/// SysPulse 核心服务：实现 CanopyPluginService 协议
public final class SysPulseService: CanopyPluginService, @unchecked Sendable {
    /// 收起后指示器仍在时的慢更新间隔。展开态改用偏好里的刷新频率。
    private static let COLLAPSED_REFRESH_INTERVAL: Double = 5
    
    private let sampler = SystemSampler()
    private let lock = NSRecursiveLock()
    
    private var host: (any PluginHost)?
    private var isExpanded: Bool = false
    private var timerTask: Task<Void, Never>?
    private var didEngage = false
    
    // 偏好配置
    private var refreshInterval: Double = 1.0
    private var highLoadThreshold: Double = 80.0
    private var primaryMetric: PrimaryMetric = .cpu
    
    public init() {}
    
    public func setHost(_ host: (any PluginHost)?) {
        lock.lock()
        self.host = host
        lock.unlock()
        
        startSamplingLoop()
    }
    
    // MARK: - 1. 握手与描述声明
    
    public func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
        guard apiVersion == CanopyPluginXPCConstants.currentAPIVersion else {
            throw CanopyPluginXPCError.versionMismatch
        }
        
        return PluginDescriptor(
            manifest: PluginManifest(
                id: "com.canopydeck.plugin.syspulse",
                name: "SysPulse",
                description: "系统性能与硬件实况微甲板",
                iconSystemName: "cpu",
                priority: .passiveStatus
            ),
            preferenceSchema: PreferenceSchema(fields: [
                .stepper(id: "refreshInterval", label: "展开态刷新频率 (秒)", min: 1.0, max: 10.0, step: 1.0, defaultValue: 1.0),
                .stepper(id: "highLoadThreshold", label: "CPU 高负载告警阈值 (%)", min: 50.0, max: 95.0, step: 5.0, defaultValue: 80.0),
                .picker(id: "primaryMetric", label: "紧凑耳翼首选指标", options: [
                    PreferenceOption(value: PrimaryMetric.cpu.rawValue, label: "CPU 负载"),
                    PreferenceOption(value: PrimaryMetric.memory.rawValue, label: "内存占用")
                ], defaultValue: PrimaryMetric.cpu.rawValue)
            ]),
            commands: [
                PluginCommand(
                    id: "refreshNow",
                    name: "立即采样刷新",
                    iconSystemName: "arrow.clockwise",
                    description: "立即采集并刷新最新系统指标",
                    shortcut: "cmd+opt+r"
                ),
                PluginCommand(
                    id: "systemOverview",
                    name: "硬件状态概览",
                    iconSystemName: "gauge.with.needle",
                    description: "展开查看 CPU 与物理内存详情",
                    shortcut: "cmd+opt+s"
                )
            ],
            indicator: PluginIndicatorSpec(
                defaultIconSystemName: "cpu",
                level: .normal
            ),
            preferredExpandedSize: PluginSize(width: 440, height: 160),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
    }
    
    // MARK: - 2. 命令执行通道
    
    public func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        switch commandID {
        case "refreshNow", "systemOverview":
            // 还没有可对比的 CPU 时间差时不报错，宿主对空结果不做页面改动。
            guard let result = produceSnapshot() else {
                return PluginCommandResult()
            }
            if commandID == "refreshNow" {
                return PluginCommandResult(snapshot: result.snapshot, message: "硬件状态采样完成")
            }
            return PluginCommandResult(snapshot: result.snapshot)
        default:
            // 遵循 Fail-Fast：未知命令显式抛出异常，严禁静默兜底返回成功结果
            throw CanopyPluginXPCError.invalidResponse
        }
    }
    
    // MARK: - 3. UI 动作交互响应
    
    public func perform(action: PluginAction) async throws -> PluginCommandResult {
        if action.actionID == "refresh" {
            guard let result = produceSnapshot() else {
                return PluginCommandResult()
            }
            return PluginCommandResult(snapshot: result.snapshot)
        }
        throw CanopyPluginXPCError.invalidResponse
    }
    
    // MARK: - 4. 多屏生命周期与 0 CPU 治理
    
    public func onExpand(displayID: UInt32) {
        lock.lock()
        isExpanded = true
        lock.unlock()
        startSamplingLoop()
    }
    
    public func onCollapse(displayID: UInt32) {
        lock.lock()
        isExpanded = false
        lock.unlock()
        startSamplingLoop()
    }
    
    public func shutdownRequest() {
        stopSamplingLoop()
        exit(0)
    }
    
    // MARK: - 5. 偏好下发
    
    public func applyPreferences(values: PluginPreferenceValues) {
        lock.lock()
        if let val = values["refreshInterval"], case .number(let interval) = val {
            self.refreshInterval = interval
        }
        if let val = values["highLoadThreshold"], case .number(let threshold) = val {
            self.highLoadThreshold = threshold
        }
        if let val = values["primaryMetric"], case .selection(let metric) = val, let parsed = PrimaryMetric(rawValue: metric) {
            self.primaryMetric = parsed
        }
        lock.unlock()
        
        // 偏好更新后即刻触发一次快照推送
        publishCurrentSnapshot()
    }
    
    // MARK: - 内部采样与快照发布（抽取复用，消除重复代码异味）
    
    private func sampleAndUpdate() -> SystemMetrics? {
        sampler.sample()
    }
    
    private func produceSnapshot() -> (metrics: SystemMetrics, snapshot: PluginSnapshot, isHighLoad: Bool)? {
        guard let metrics = sampleAndUpdate() else { return nil }
        let isHighLoad = metrics.cpuUsage * 100.0 >= highLoadThreshold
        let snapshot = buildSnapshot(metrics: metrics, isHighLoad: isHighLoad)
        return (metrics, snapshot, isHighLoad)
    }
    
    private func publishCurrentSnapshot() {
        guard let result = produceSnapshot() else { return }
        
        lock.lock()
        let hostClient = self.host
        let shouldEngage = !didEngage
        if shouldEngage {
            didEngage = true
        }
        lock.unlock()
        
        hostClient?.publish(snapshot: result.snapshot)
        if shouldEngage {
            hostClient?.update(engaged: true)
        }
    }
    
    private func currentRefreshInterval() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return isExpanded ? refreshInterval : Self.COLLAPSED_REFRESH_INTERVAL
    }
    
    private func startSamplingLoop() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.publishCurrentSnapshot()
                
                let interval = self.currentRefreshInterval()
                let nanos = UInt64(interval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
        }
    }
    
    private func stopSamplingLoop() {
        timerTask?.cancel()
        timerTask = nil
    }
    
    private func buildSnapshot(metrics: SystemMetrics, isHighLoad: Bool) -> PluginSnapshot {
        let indicator = buildIndicator(metrics: metrics, isHighLoad: isHighLoad)
        let content = buildMainContent(metrics: metrics, isHighLoad: isHighLoad)
        return PluginSnapshot(indicatorContent: indicator, mainContent: content)
    }
    
    private func buildIndicator(metrics: SystemMetrics, isHighLoad: Bool) -> PluginIndicatorContent {
        let text: String
        lock.lock()
        let metric = self.primaryMetric
        lock.unlock()
        
        let icon: String
        switch metric {
        case .cpu:
            text = String(format: "%.0f%%", metrics.cpuUsage * 100.0)
            icon = isHighLoad ? "exclamationmark.triangle.fill" : "cpu"
        case .memory:
            text = String(format: "%.0f%%", metrics.memoryUsage * 100.0)
            icon = isHighLoad ? "exclamationmark.triangle.fill" : "memorychip"
        }
        
        return PluginIndicatorContent(text: text, iconSystemName: icon, value: metrics.cpuUsage)
    }
    
    private func buildMainContent(metrics: SystemMetrics, isHighLoad: Bool) -> PluginContent {
        let cpuPercentStr = String(format: "%.1f%%", metrics.cpuUsage * 100.0)
        let memPercentStr = String(format: "%.1f%%", metrics.memoryUsage * 100.0)
        let memDetailStr = String(format: "%.1f / %.1f GB", metrics.memoryUsedGB, metrics.memoryTotalGB)
        
        return .stack([
            // 顶部栏：标题与状态徽标
            .grid([
                [
                    .text("SysPulse 硬件实况", style: PluginTextStyle(fontScale: .medium, isBold: true)),
                    .spacer(size: .small),
                    .badge(PluginBadge(text: isHighLoad ? "CPU 高负载" : "运行健康", colorName: isHighLoad ? "orange" : "green"))
                ]
            ]),
            .spacer(size: .small),
            // 中间指标卡片
            .grid([
                [
                    .stack([
                        .text("CPU 综合使用率", style: PluginTextStyle(fontScale: .small, isSecondary: true)),
                        .text(cpuPercentStr, style: PluginTextStyle(fontScale: .large, isBold: true))
                    ], spacing: .compact),
                    .stack([
                        .text("物理内存占用", style: PluginTextStyle(fontScale: .small, isSecondary: true)),
                        .text("\(memPercentStr) (\(memDetailStr))", style: PluginTextStyle(fontScale: .large, isBold: true))
                    ], spacing: .compact)
                ]
            ]),
            .divider,
            // 底部操作区
            .grid([
                [
                    .text("支持全局热键 Cmd+Opt+R 唤起刷新", style: PluginTextStyle(fontScale: .small, isSecondary: true)),
                    .spacer(size: .small),
                    .action(PluginActionButton(actionID: "refresh", title: "立即刷新", iconSystemName: "arrow.clockwise"))
                ]
            ])
        ], spacing: .regular)
    }
}
