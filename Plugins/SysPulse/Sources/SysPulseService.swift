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
    /// 展开态刷新间隔的偏好默认值与步进。schema 与内存初值都读这里。
    private static let DEFAULT_REFRESH_INTERVAL: Double = 1
    private static let REFRESH_INTERVAL_MIN: Double = 1
    private static let REFRESH_INTERVAL_MAX: Double = 10
    private static let REFRESH_INTERVAL_STEP: Double = 1
    /// CPU 告警阈值的偏好默认值与步进。
    private static let DEFAULT_HIGH_LOAD_THRESHOLD: Double = 80
    private static let HIGH_LOAD_THRESHOLD_MIN: Double = 50
    private static let HIGH_LOAD_THRESHOLD_MAX: Double = 95
    private static let HIGH_LOAD_THRESHOLD_STEP: Double = 5
    /// 展开画幅。高度覆盖刘海带、两块波形和下面两行读数。
    private static let EXPANDED_WIDTH: Double = 440
    private static let EXPANDED_HEIGHT: Double = 232
    /// 波形保留的采样点数。新点从右侧进入。
    private static let WAVE_SAMPLE_CAPACITY = 60
    private static let SECONDS_PER_MINUTE: Int = 60
    private static let SECONDS_PER_HOUR: Int = 3600
    private static let SECONDS_PER_DAY: Int = 86400
    
    private let sampler = SystemSampler()
    private let lock = NSRecursiveLock()
    
    private var host: (any PluginHost)?
    private var isExpanded: Bool = false
    private var timerTask: Task<Void, Never>?
    private var didEngage = false
    
    // 偏好配置
    private var refreshInterval: Double = DEFAULT_REFRESH_INTERVAL
    private var highLoadThreshold: Double = DEFAULT_HIGH_LOAD_THRESHOLD
    private var primaryMetric: PrimaryMetric = .cpu
    /// 从旧到新的 CPU / 内存占比，供波形使用。
    private var cpuHistory: [Double] = []
    private var memoryHistory: [Double] = []
    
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
                .stepper(
                    id: "refreshInterval",
                    label: "展开态刷新频率 (秒)",
                    min: Self.REFRESH_INTERVAL_MIN,
                    max: Self.REFRESH_INTERVAL_MAX,
                    step: Self.REFRESH_INTERVAL_STEP,
                    defaultValue: Self.DEFAULT_REFRESH_INTERVAL
                ),
                .stepper(
                    id: "highLoadThreshold",
                    label: "CPU 高负载告警阈值 (%)",
                    min: Self.HIGH_LOAD_THRESHOLD_MIN,
                    max: Self.HIGH_LOAD_THRESHOLD_MAX,
                    step: Self.HIGH_LOAD_THRESHOLD_STEP,
                    defaultValue: Self.DEFAULT_HIGH_LOAD_THRESHOLD
                ),
                .picker(id: "primaryMetric", label: "启动器卡片主读数", options: [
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
                )
            ],
            indicator: PluginIndicatorSpec(
                defaultIconSystemName: "cpu",
                level: .normal
            ),
            showsLauncherCard: true,
            preferredExpandedSize: PluginSize(width: Self.EXPANDED_WIDTH, height: Self.EXPANDED_HEIGHT),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
    }
    
    // MARK: - 2. 命令执行通道
    
    public func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        switch commandID {
        case "refreshNow":
            // 还没有可对比的 CPU 时间差时不报错，宿主对空结果不做页面改动。
            guard let result = produceSnapshot() else {
                return PluginCommandResult()
            }
            return PluginCommandResult(snapshot: result.snapshot, message: "硬件状态采样完成")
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
        lock.lock()
        recordWave(cpu: metrics.cpuUsage, memory: metrics.memoryUsage)
        let cpuSamples = cpuHistory
        let memorySamples = memoryHistory
        let isHighLoad = metrics.cpuUsage * 100.0 >= highLoadThreshold
        lock.unlock()
        let snapshot = buildSnapshot(
            metrics: metrics,
            isHighLoad: isHighLoad,
            cpuSamples: cpuSamples,
            memorySamples: memorySamples
        )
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
    
    private func buildSnapshot(
        metrics: SystemMetrics,
        isHighLoad: Bool,
        cpuSamples: [Double],
        memorySamples: [Double]
    ) -> PluginSnapshot {
        let indicator = buildIndicator(metrics: metrics, isHighLoad: isHighLoad)
        let content = buildMainContent(
            metrics: metrics,
            isHighLoad: isHighLoad,
            cpuSamples: cpuSamples,
            memorySamples: memorySamples
        )
        return PluginSnapshot(
            indicatorContent: indicator,
            mainContent: content,
            launcherContent: buildLauncherContent(
                metrics: metrics,
                isHighLoad: isHighLoad
            )
        )
    }
    
    private func recordWave(cpu: Double, memory: Double) {
        appendWaveSample(cpu, to: &cpuHistory)
        appendWaveSample(memory, to: &memoryHistory)
    }
    
    private func appendWaveSample(_ sample: Double, to history: inout [Double]) {
        history.append(sample)
        let overflow = history.count - Self.WAVE_SAMPLE_CAPACITY
        if overflow > 0 {
            history.removeFirst(overflow)
        }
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
    
    private func buildMainContent(
        metrics: SystemMetrics,
        isHighLoad: Bool,
        cpuSamples: [Double],
        memorySamples: [Double]
    ) -> PluginContent {
        let cpuCell = chartCell(
            title: "CPU",
            value: String(format: "%.1f%%", metrics.cpuUsage * 100.0),
            detail: metrics.processorCount > 0 ? "\(metrics.processorCount) 核" : nil,
            samples: cpuSamples,
            tone: isHighLoad ? .warning : .neutral
        )
        let memoryCell = chartCell(
            title: "内存",
            value: String(format: "%.1f%%", metrics.memoryUsage * 100.0),
            detail: String(format: "%.1f / %.1f GB", metrics.memoryUsedGB, metrics.memoryTotalGB),
            samples: memorySamples,
            tone: .neutral
        )
        
        var secondary: [PluginContent] = []
        if let load = metrics.loadAverage {
            secondary.append(chartCell(
                title: "负载",
                value: String(format: "%.2f", load),
                detail: nil,
                samples: nil,
                tone: .neutral
            ))
        }
        secondary.append(chartCell(
            title: "已运行",
            value: formatUptime(metrics.uptime),
            detail: nil,
            samples: nil,
            tone: .neutral
        ))
        if let used = metrics.diskUsedBytes, let total = metrics.diskTotalBytes, total > 0 {
            let usedGB = Double(used) / SystemMetrics.BYTES_PER_GIGABYTE
            let totalGB = Double(total) / SystemMetrics.BYTES_PER_GIGABYTE
            secondary.append(chartCell(
                title: "磁盘",
                value: String(format: "%.0f / %.0f GB", usedGB, totalGB),
                detail: nil,
                samples: nil,
                tone: .neutral
            ))
        }
        if let thermal = thermalLabel(metrics.thermalLevel) {
            secondary.append(chartCell(
                title: "热状态",
                value: thermal,
                detail: nil,
                samples: nil,
                tone: .neutral
            ))
        }
        
        return .stack([
            .grid([[cpuCell, memoryCell]])
        ] + pairedRows(secondary), spacing: .regular)
    }
    
    /// 启动器卡片只放三项读数。主读数用大号，其余用小号。波形留在打开后的主槽。
    private func buildLauncherContent(metrics: SystemMetrics, isHighLoad: Bool) -> PluginContent {
        lock.lock()
        let metric = primaryMetric
        lock.unlock()
        let cpuValue = String(format: "%.0f%%", metrics.cpuUsage * 100.0)
        let memoryValue = String(format: "%.0f%%", metrics.memoryUsage * 100.0)
        return .grid([[
            launcherReadout("CPU", value: cpuValue, emphasized: metric == .cpu, warning: isHighLoad && metric == .cpu),
            launcherReadout("内存", value: memoryValue, emphasized: metric == .memory, warning: false),
            launcherReadout("已运行", value: formatUptime(metrics.uptime), emphasized: false, warning: false)
        ]])
    }

    private func launcherReadout(_ title: String, value: String, emphasized: Bool, warning: Bool) -> PluginContent {
        .stack([
            .text(title, style: PluginTextStyle(fontScale: .small, isSecondary: true)),
            .text(
                value,
                style: PluginTextStyle(
                    fontScale: emphasized ? .readout : .small,
                    isBold: emphasized || warning
                )
            )
        ], spacing: .compact)
    }

    /// 一格读数。带样本时在读数下画波形，明细落在波形下面。
    private func chartCell(
        title: String,
        value: String,
        detail: String?,
        samples: [Double]?,
        tone: PluginWaveTone
    ) -> PluginContent {
        var children: [PluginContent] = [
            .grid([[
                .text(title, style: PluginTextStyle(fontScale: .small, isSecondary: true)),
                .spacer(size: .small),
                .text(value, style: PluginTextStyle(fontScale: .readout, isBold: true))
            ]])
        ]
        if let samples, !samples.isEmpty {
            children.append(.wave(PluginWave(
                samples: samples,
                capacity: Self.WAVE_SAMPLE_CAPACITY,
                tone: tone
            )))
        }
        if let detail {
            children.append(.text(detail, style: PluginTextStyle(fontScale: .small, isSecondary: true)))
        }
        return .stack(children, spacing: .compact)
    }
    
    private func pairedRows(_ cells: [PluginContent]) -> [PluginContent] {
        var rows: [PluginContent] = []
        var index = 0
        while index < cells.count {
            let end = min(index + 2, cells.count)
            rows.append(.grid([Array(cells[index..<end])]))
            index = end
        }
        return rows
    }
    
    private func formatUptime(_ uptime: TimeInterval) -> String {
        let total = max(0, Int(uptime))
        let days = total / Self.SECONDS_PER_DAY
        let hours = (total % Self.SECONDS_PER_DAY) / Self.SECONDS_PER_HOUR
        let minutes = (total % Self.SECONDS_PER_HOUR) / Self.SECONDS_PER_MINUTE
        if days > 0 {
            return "\(days)天 \(hours)小时"
        }
        if hours > 0 {
            return "\(hours)小时 \(minutes)分"
        }
        return "\(minutes)分"
    }
    
    private func thermalLabel(_ level: SystemThermalLevel) -> String? {
        switch level {
        case .nominal:
            return "正常"
        case .fair:
            return "一般"
        case .serious:
            return "严重"
        case .critical:
            return "危急"
        case .unknown:
            return nil
        }
    }
}
