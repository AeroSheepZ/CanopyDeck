import CanopyToolWire
import Darwin
import Foundation
import IOKit
import IOKit.ps

/// 系统读数。进程退出只影响这一行状态。
enum SysPulseToolMain {
    static let pluginID = "com.canopydeck.plugin.syspulse"
    static let statusID = "com.canopydeck.plugin.syspulse.status"
    static let waveCapacity = 60
    static let REFRESH_INTERVAL_MIN: Double = 1
    static let REFRESH_INTERVAL_MAX: Double = 10
    static let REFRESH_INTERVAL_STEP: Double = 1
    static let DEFAULT_REFRESH_INTERVAL: Double = 1
    static let HIGH_LOAD_THRESHOLD_MIN: Double = 50
    static let HIGH_LOAD_THRESHOLD_MAX: Double = 95
    static let HIGH_LOAD_THRESHOLD_STEP: Double = 5
    static let DEFAULT_HIGH_LOAD_THRESHOLD: Double = 80
    static let DEFAULT_MEMORY_ALERT_THRESHOLD: Double = 90
    static let COMPACT_CPU = "cpu"
    static let COMPACT_MEMORY = "memory"
    static let COMPACT_DISK = "disk"
    static let COMPACT_POWER = "power"
    static let COMPACT_NETWORK = "network"
    static let LABEL_CPU = "CPU"
    static var LABEL_MEMORY: String { ProcessLocalization.string("内存", bundle: .module) }
    static var LABEL_DISK: String { ProcessLocalization.string("磁盘", bundle: .module) }
    static var LABEL_POWER: String { ProcessLocalization.string("电源", bundle: .module) }
    static var LABEL_NETWORK: String { ProcessLocalization.string("网络", bundle: .module) }
    /// 紧凑网络一边的宽度：四位数字加一个单位字母，上下行拼起来长度不变。
    static let COMPACT_RATE_DIGITS = 4
    static let BYTES_PER_GIBIBYTE: Double = 1_073_741_824
    static let BYTES_PER_KILOBYTE: Double = 1_000
    static let BYTES_PER_MEGABYTE: Double = 1_000_000
    static let BYTES_PER_GIGABYTE: Double = 1_000_000_000
    static let NANOSECONDS_PER_SECOND: Double = 1_000_000_000
    /// 电流（毫安）乘电压（毫伏）后，除以这个数得到瓦。
    static let MICROWATTS_PER_WATT: Double = 1_000_000
    static let PROCESS_LIMIT = 3
    static let PROCESS_PERCENT_WHOLE: Double = 10
    static let PROCESS_PERCENT_DETAIL: Double = 0.1
    static let PID_BUFFER_START = 512
    static let PID_BUFFER_LIMIT = 8192
    static let PROCESS_NAME_BYTES = 256
    static var THERMAL_NOMINAL: String { ProcessLocalization.string("正常", bundle: .module) }
    static var THERMAL_FAIR: String { ProcessLocalization.string("偏热", bundle: .module) }
    static var THERMAL_SERIOUS: String { ProcessLocalization.string("严重", bundle: .module) }
    static var THERMAL_CRITICAL: String { ProcessLocalization.string("危急", bundle: .module) }
    static let STATISTICS_KEY = "Statistics"
    static let BYTES_READ_KEY = "Bytes (Read)"
    static let BYTES_WRITTEN_KEY = "Bytes (Write)"

    static func main() {
        ProcessLocalization.bootstrapFromEnvironment()
        let peer = ToolPeer.stdio()
        let state = SamplerState()
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: ProcessLocalization.string("系统监控", bundle: .module),
            preferences: [
                .picker(
                    id: "primaryMetric",
                    label: ProcessLocalization.string("紧凑指标", bundle: .module),
                    options: [
                        ToolPreferenceOption(value: COMPACT_CPU, label: LABEL_CPU),
                        ToolPreferenceOption(value: COMPACT_MEMORY, label: LABEL_MEMORY),
                        ToolPreferenceOption(value: COMPACT_DISK, label: LABEL_DISK),
                        ToolPreferenceOption(value: COMPACT_POWER, label: LABEL_POWER),
                        ToolPreferenceOption(value: COMPACT_NETWORK, label: LABEL_NETWORK)
                    ],
                    defaultValue: COMPACT_CPU
                ),
                .stepper(
                    id: "highLoadThreshold",
                    label: ProcessLocalization.string("CPU 告警（%）", bundle: .module),
                    min: HIGH_LOAD_THRESHOLD_MIN,
                    max: HIGH_LOAD_THRESHOLD_MAX,
                    step: HIGH_LOAD_THRESHOLD_STEP,
                    defaultValue: DEFAULT_HIGH_LOAD_THRESHOLD
                ),
                .stepper(
                    id: "memoryAlertThreshold",
                    label: ProcessLocalization.string("内存告警（%）", bundle: .module),
                    min: HIGH_LOAD_THRESHOLD_MIN,
                    max: HIGH_LOAD_THRESHOLD_MAX,
                    step: HIGH_LOAD_THRESHOLD_STEP,
                    defaultValue: DEFAULT_MEMORY_ALERT_THRESHOLD
                ),
                .toggle(
                    id: "thermalAlert",
                    label: ProcessLocalization.string("热状态计入告警", bundle: .module),
                    defaultValue: true
                ),
                .stepper(
                    id: "refreshInterval",
                    label: ProcessLocalization.string("刷新间隔（秒）", bundle: .module),
                    min: REFRESH_INTERVAL_MIN,
                    max: REFRESH_INTERVAL_MAX,
                    step: REFRESH_INTERVAL_STEP,
                    defaultValue: DEFAULT_REFRESH_INTERVAL
                )
            ]
        )))
        let sampler = Thread {
            while true {
                state.publish(peer)
                Thread.sleep(forTimeInterval: state.interval)
            }
        }
        sampler.start()
        while let message = peer.next() {
            switch message {
            case .preferences(let values):
                state.apply(values)
            case .shutdown:
                exit(0)
            default:
                break
            }
        }
    }
}

final class SamplerState: @unchecked Sendable {
    private let lock = NSLock()
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()
    private var cpuThreshold: Double = SysPulseToolMain.DEFAULT_HIGH_LOAD_THRESHOLD
    private var memoryThreshold: Double = SysPulseToolMain.DEFAULT_MEMORY_ALERT_THRESHOLD
    private var thermalAlerts = true
    private var compactMetric = SysPulseToolMain.COMPACT_CPU
    private var refreshInterval: Double = SysPulseToolMain.DEFAULT_REFRESH_INTERVAL
    private var previousCPU: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var previousCores: [[UInt32]] = []
    private var cpuHistory: [Double] = []
    private var networkHistory: [Double] = []
    private var lastSampleAt: Date?
    private var previousDisk: (read: UInt64, write: UInt64)?
    private var previousNet: [String: (down: UInt32, up: UInt32)]?
    private var previousProcessCPU: [Int32: UInt64] = [:]

    var interval: Double {
        lock.lock()
        defer { lock.unlock() }
        return refreshInterval
    }

    func apply(_ values: [String: ToolPref]) {
        lock.lock()
        defer { lock.unlock() }
        if case .number(let seconds)? = values["refreshInterval"], seconds > 0 {
            refreshInterval = seconds
        }
        if case .number(let percent)? = values["highLoadThreshold"] {
            cpuThreshold = percent
        }
        if case .number(let percent)? = values["memoryAlertThreshold"] {
            memoryThreshold = percent
        }
        if case .bool(let enabled)? = values["thermalAlert"] {
            thermalAlerts = enabled
        }
        if case .selection(let metric)? = values["primaryMetric"], Self.compactOptions.contains(metric) {
            compactMetric = metric
        }
    }

    func publish(_ peer: ToolPeer) {
        let elapsed = takeElapsed(now: Date())
        let cpu = sampleCPU()
        let cores = sampleCores()
        let memory = sampleMemory()
        let diskRates = sampleDiskRates(elapsed: elapsed)
        let network = sampleNetwork(elapsed: elapsed)
        let processes = sampleProcesses(elapsed: elapsed)
        guard let cpu, let memory else { return }

        let load = sampleLoadAverage()
        let disk = sampleDisk()
        let battery = sampleBattery()
        let thermal = thermalLabel()
        let swapUsed = sampleSwapUsed()

        lock.lock()
        push(cpu, into: &cpuHistory)
        if let network {
            push(network.total, into: &networkHistory)
        }
        let cpuWave = cpuHistory
        let networkWave = normalized(networkHistory)
        let metric = compactMetric
        let cpuLimit = cpuThreshold
        let memoryLimit = memoryThreshold
        let countThermal = thermalAlerts
        lock.unlock()

        let cpuPercent = Int((cpu * 100).rounded())
        let memoryPercent = Int((memory.ratio * 100).rounded())
        let cpuHot = Double(cpuPercent) >= cpuLimit
        let memoryHot = Double(memoryPercent) >= memoryLimit
        let thermalSerious = thermal == SysPulseToolMain.THERMAL_SERIOUS || thermal == SysPulseToolMain.THERMAL_CRITICAL
        // 紧凑图标只跟当前钉住的那一项变色。展开页的色条仍按各自的告警单独计算。
        let level = Self.compactLevel(
            metric: metric,
            cpuHot: cpuHot,
            memoryHot: memoryHot,
            thermal: thermal,
            countThermal: countThermal,
            thermalSerious: thermalSerious
        )

        var figures: [StatusFigure] = []
        figures.append(cpuFigure(
            fraction: cpu,
            cores: cores,
            percent: cpuPercent,
            load: load,
            thermal: thermal,
            history: cpuWave,
            accent: cpuHot || (countThermal && thermalSerious)
        ))
        figures.append(memoryFigure(memory: memory, swapUsed: swapUsed, accent: memoryHot))
        if let disk {
            figures.append(diskFigure(disk: disk, rates: diskRates))
        }
        if let battery {
            figures.append(batteryFigure(battery))
        }
        if let network {
            figures.append(.rates(
                label: ProcessLocalization.string("网络", bundle: .module),
                detail: {
                    let down = Self.rateText(network.down)
                    let up = Self.rateText(network.up)
                    return ProcessLocalization.string("下行 %@ · 上行 %@", bundle: .module, down, up)
                }(),
                history: networkWave
            ))
        }
        if !processes.isEmpty {
            figures.append(.ranks(label: ProcessLocalization.string("进程", bundle: .module), rows: processes))
        }

        let compact = Self.compactReadout(
            metric: metric,
            cpuPercent: cpuPercent,
            memoryUsed: memory.used,
            disk: disk,
            battery: battery,
            network: network
        )
        peer.send(.status(ToolStatusLine(
            id: SysPulseToolMain.statusID,
            text: compact.headline,
            systemImage: compact.symbol,
            level: level,
            indicator: compact.indicator,
            figures: figures
        )))
    }

    private static let compactOptions: Set<String> = [
        SysPulseToolMain.COMPACT_CPU,
        SysPulseToolMain.COMPACT_MEMORY,
        SysPulseToolMain.COMPACT_DISK,
        SysPulseToolMain.COMPACT_POWER,
        SysPulseToolMain.COMPACT_NETWORK
    ]

    /// 耳翼符号的告警只描述正在显示的那一项。磁盘、电源、网络没有告警线，保持静默。
    private static func compactLevel(
        metric: String,
        cpuHot: Bool,
        memoryHot: Bool,
        thermal: String?,
        countThermal: Bool,
        thermalSerious: Bool
    ) -> StatusLevel {
        switch metric {
        case SysPulseToolMain.COMPACT_MEMORY:
            return memoryHot ? .warning : .quiet
        case SysPulseToolMain.COMPACT_DISK, SysPulseToolMain.COMPACT_POWER, SysPulseToolMain.COMPACT_NETWORK:
            return .quiet
        default:
            if countThermal, thermal == SysPulseToolMain.THERMAL_CRITICAL {
                return .critical
            }
            if cpuHot || (countThermal && thermalSerious) {
                return .warning
            }
            if countThermal, thermal == SysPulseToolMain.THERMAL_FAIR {
                return .notice
            }
            return .quiet
        }
    }

    private static func compactReadout(
        metric: String,
        cpuPercent: Int,
        memoryUsed: UInt64,
        disk: (used: UInt64, total: UInt64)?,
        battery: BatteryReading?,
        network: (down: Double, up: Double, total: Double)?
    ) -> (headline: String, symbol: String, indicator: String) {
        switch metric {
        case SysPulseToolMain.COMPACT_MEMORY:
            return (SysPulseToolMain.LABEL_MEMORY, "memorychip", "\(gigabytes(memoryUsed))G")
        case SysPulseToolMain.COMPACT_DISK:
            let text = disk.map { "\(diskPercent($0))%" } ?? ""
            return (SysPulseToolMain.LABEL_DISK, "internaldrive", text)
        case SysPulseToolMain.COMPACT_POWER:
            let text = battery.map { "\($0.percent)%" } ?? ""
            return (SysPulseToolMain.LABEL_POWER, "battery.100", text)
        case SysPulseToolMain.COMPACT_NETWORK:
            let text = network.map { "↓\(compactRate($0.down))\n↑\(compactRate($0.up))" } ?? ""
            return (SysPulseToolMain.LABEL_NETWORK, "network", text)
        default:
            return (SysPulseToolMain.LABEL_CPU, "cpu", "\(cpuPercent)%")
        }
    }

    private static func diskPercent(_ disk: (used: UInt64, total: UInt64)) -> Int {
        guard disk.total > 0 else { return 0 }
        let fraction = min(max(Double(disk.used) / Double(disk.total), 0), 1)
        return Int((fraction * 100).rounded())
    }

    private func cpuFigure(
        fraction: Double,
        cores: [Double]?,
        percent: Int,
        load: Double?,
        thermal: String?,
        history: [Double],
        accent: Bool
    ) -> StatusFigure {
        var parts = ["\(percent)%"]
        if let load {
            parts.append(String(format: "%.2f", load))
        }
        if let thermal {
            parts.append(thermal)
        }
        let bars = (cores?.isEmpty == false) ? cores ?? [fraction] : [fraction]
        return .cores(
            label: "CPU",
            fractions: bars,
            detail: parts.joined(separator: " · "),
            history: history,
            accent: accent
        )
    }

    private func memoryFigure(
        memory: (used: UInt64, total: UInt64, ratio: Double),
        swapUsed: UInt64,
        accent: Bool
    ) -> StatusFigure {
        let physical = Double(memory.total)
        let used = min(Double(memory.used), physical)
        let free = max(0, physical - used)
        let swap = Double(swapUsed)
        let span = used + free + swap
        var segments = [
            StatusMeter(label: ProcessLocalization.string("已用", bundle: .module), fraction: span > 0 ? used / span : 0),
            StatusMeter(label: ProcessLocalization.string("空闲", bundle: .module), fraction: span > 0 ? free / span : 0)
        ]
        if swap > 0, span > 0 {
            segments.append(StatusMeter(label: ProcessLocalization.string("交换", bundle: .module), fraction: swap / span))
        }
        let detail = "\(Self.gigabytes(memory.used)) / \(Self.gigabytes(memory.total)) GB"
        return .stacked(label: ProcessLocalization.string("内存", bundle: .module), segments: segments, detail: detail, accent: accent)
    }

    private func diskFigure(
        disk: (used: UInt64, total: UInt64),
        rates: (read: Double, write: Double)?
    ) -> StatusFigure {
        let fraction = disk.total > 0 ? Double(disk.used) / Double(disk.total) : 0
        var parts = ["\(Self.diskPercent(disk))%"]
        if let rates {
            let read = Self.rateText(rates.read)
            let write = Self.rateText(rates.write)
            parts.append(ProcessLocalization.string("读 %@", bundle: .module, read))
            parts.append(ProcessLocalization.string("写 %@", bundle: .module, write))
        }
        return .meter(
            label: ProcessLocalization.string("磁盘", bundle: .module),
            fraction: fraction,
            detail: parts.joined(separator: " · "),
            accent: false
        )
    }

    private func batteryFigure(_ battery: BatteryReading) -> StatusFigure {
        var parts = ["\(battery.percent)%"]
        if let watts = battery.watts {
            parts.append(String(format: "%.1f W", watts))
        }
        parts.append(battery.onAC ? ProcessLocalization.string("接通电源", bundle: .module) : ProcessLocalization.string("使用电池", bundle: .module))
        return .meter(
            label: ProcessLocalization.string("电源", bundle: .module),
            fraction: battery.fraction,
            detail: parts.joined(separator: " · "),
            accent: false
        )
    }

    private func takeElapsed(now: Date) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        guard let previous = lastSampleAt else {
            lastSampleAt = now
            return nil
        }
        let delta = now.timeIntervalSince(previous)
        lastSampleAt = now
        guard delta > 0 else { return nil }
        return delta
    }

    private static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f", Double(bytes) / SysPulseToolMain.BYTES_PER_GIBIBYTE)
    }

    private static func rateText(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value >= SysPulseToolMain.BYTES_PER_GIGABYTE {
            return String(format: "%.1f GB/s", value / SysPulseToolMain.BYTES_PER_GIGABYTE)
        }
        if value >= SysPulseToolMain.BYTES_PER_MEGABYTE {
            return String(format: "%.1f MB/s", value / SysPulseToolMain.BYTES_PER_MEGABYTE)
        }
        if value >= SysPulseToolMain.BYTES_PER_KILOBYTE {
            return String(format: "%.0f KB/s", value / SysPulseToolMain.BYTES_PER_KILOBYTE)
        }
        return String(format: "%.0f B/s", value)
    }

    /// 紧凑位置放不下「MB/s」。每边固定四位数字加一个单位字母，上下行各占一行，宽度不变。
    private static func compactRate(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        let scaled: Double
        let unit: String
        if value >= SysPulseToolMain.BYTES_PER_GIGABYTE {
            scaled = value / SysPulseToolMain.BYTES_PER_GIGABYTE
            unit = "G"
        } else if value >= SysPulseToolMain.BYTES_PER_MEGABYTE {
            scaled = value / SysPulseToolMain.BYTES_PER_MEGABYTE
            unit = "M"
        } else if value >= SysPulseToolMain.BYTES_PER_KILOBYTE {
            scaled = value / SysPulseToolMain.BYTES_PER_KILOBYTE
            unit = "K"
        } else {
            scaled = value
            unit = "B"
        }
        let capped = min(scaled, 999)
        let precise = String(format: "%.1f", capped)
        let rendered = precise.count > SysPulseToolMain.COMPACT_RATE_DIGITS
            ? String(format: "%.0f", capped)
            : precise
        let pad = max(0, SysPulseToolMain.COMPACT_RATE_DIGITS - rendered.count)
        return String(repeating: " ", count: pad) + rendered + unit
    }

    private static func percentText(_ percent: Double) -> String {
        if percent >= SysPulseToolMain.PROCESS_PERCENT_WHOLE {
            return "\(Int(percent.rounded()))%"
        }
        if percent >= SysPulseToolMain.PROCESS_PERCENT_DETAIL {
            return String(format: "%.1f%%", percent)
        }
        return String(format: "<%.1f%%", SysPulseToolMain.PROCESS_PERCENT_DETAIL)
    }

    private func push(_ value: Double, into history: inout [Double]) {
        guard value.isFinite else { return }
        history.append(value)
        if history.count > SysPulseToolMain.waveCapacity {
            history.removeFirst(history.count - SysPulseToolMain.waveCapacity)
        }
    }

    private func normalized(_ values: [Double]) -> [Double] {
        guard let peak = values.max(), peak > 0 else {
            return Array(repeating: 0, count: values.count)
        }
        return values.map { min(max($0 / peak, 0), 1) }
    }

    private func sampleCPU() -> Double? {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var load = host_cpu_load_info()
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(load.cpu_ticks.0)
        let system = UInt64(load.cpu_ticks.1)
        let idle = UInt64(load.cpu_ticks.2)
        let nice = UInt64(load.cpu_ticks.3)
        lock.lock()
        defer { lock.unlock() }
        guard let previous = previousCPU else {
            previousCPU = (user, system, idle, nice)
            return nil
        }
        let userDiff = user &- previous.user
        let systemDiff = system &- previous.system
        let idleDiff = idle &- previous.idle
        let niceDiff = nice &- previous.nice
        previousCPU = (user, system, idle, nice)
        let total = userDiff &+ systemDiff &+ idleDiff &+ niceDiff
        guard total > 0 else { return nil }
        let usage = Double(userDiff &+ systemDiff &+ niceDiff) / Double(total)
        guard usage.isFinite else { return nil }
        return min(max(usage, 0), 1)
    }

    /// `host_processor_info` 的刻度要在下一次采样里做差。第一次只记下刻度。
    private func sampleCores() -> [Double]? {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &infoCount
        )
        guard result == KERN_SUCCESS, let cpuInfo, cpuCount > 0 else { return nil }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: cpuInfo)), size)
        }
        let states = Int(CPU_STATE_MAX)
        var ticks: [[UInt32]] = []
        ticks.reserveCapacity(Int(cpuCount))
        for index in 0..<Int(cpuCount) {
            let base = index * states
            var core: [UInt32] = []
            core.reserveCapacity(states)
            for state in 0..<states {
                core.append(UInt32(truncatingIfNeeded: cpuInfo[base + state]))
            }
            ticks.append(core)
        }
        lock.lock()
        defer { lock.unlock() }
        let previous = previousCores
        previousCores = ticks
        guard previous.count == ticks.count, !previous.isEmpty else { return nil }
        return zip(ticks, previous).map { current, before in
            let userNow = coreTick(current, CPU_STATE_USER)
            let systemNow = coreTick(current, CPU_STATE_SYSTEM)
            let niceNow = coreTick(current, CPU_STATE_NICE)
            let idleNow = coreTick(current, CPU_STATE_IDLE)
            let userWas = coreTick(before, CPU_STATE_USER)
            let systemWas = coreTick(before, CPU_STATE_SYSTEM)
            let niceWas = coreTick(before, CPU_STATE_NICE)
            let idleWas = coreTick(before, CPU_STATE_IDLE)
            guard userNow >= userWas, systemNow >= systemWas, niceNow >= niceWas, idleNow >= idleWas else {
                return 0
            }
            let busy = (userNow &- userWas) &+ (systemNow &- systemWas) &+ (niceNow &- niceWas)
            let total = busy &+ (idleNow &- idleWas)
            guard total > 0 else { return 0 }
            return min(max(Double(busy) / Double(total), 0), 1)
        }
    }

    private func coreTick(_ values: [UInt32], _ state: Int32) -> UInt32 {
        let index = Int(state)
        guard values.indices.contains(index) else { return 0 }
        return values[index]
    }

    private func sampleLoadAverage() -> Double? {
        var samples = [Double](repeating: 0, count: 1)
        guard getloadavg(&samples, 1) == 1 else { return nil }
        let value = samples[0]
        guard value.isFinite else { return nil }
        return value
    }

    private func sampleDisk() -> (used: UInt64, total: UInt64)? {
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey
        ]),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacity,
              total > 0,
              available >= 0,
              available <= total else {
            return nil
        }
        return (used: UInt64(total - available), total: UInt64(total))
    }

    private func sampleDiskRates(elapsed: TimeInterval?) -> (read: Double, write: Double)? {
        let current = diskByteCounters()
        lock.lock()
        let previous = previousDisk
        if let current {
            previousDisk = current
        }
        lock.unlock()
        guard let elapsed, elapsed > 0, let current, let previous else { return nil }
        guard current.read >= previous.read, current.write >= previous.write else { return nil }
        return (
            Double(current.read &- previous.read) / elapsed,
            Double(current.write &- previous.write) / elapsed
        )
    }

    private func diskByteCounters() -> (read: UInt64, write: UInt64)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOBlockStorageDriver"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var read: UInt64 = 0
        var write: UInt64 = 0
        var found = false
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = properties?.takeRetainedValue() as NSDictionary?,
                  let stats = dict[SysPulseToolMain.STATISTICS_KEY] as? NSDictionary else {
                continue
            }
            guard let readBytes = (stats[SysPulseToolMain.BYTES_READ_KEY] as? NSNumber)?.uint64Value,
                  let writeBytes = (stats[SysPulseToolMain.BYTES_WRITTEN_KEY] as? NSNumber)?.uint64Value else {
                continue
            }
            read &+= readBytes
            write &+= writeBytes
            found = true
        }
        guard found else { return nil }
        return (read, write)
    }

    private func thermalLabel() -> String? {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:
            return SysPulseToolMain.THERMAL_NOMINAL
        case .fair:
            return SysPulseToolMain.THERMAL_FAIR
        case .serious:
            return SysPulseToolMain.THERMAL_SERIOUS
        case .critical:
            return SysPulseToolMain.THERMAL_CRITICAL
        @unknown default:
            return nil
        }
    }

    private func sampleMemory() -> (used: UInt64, total: UInt64, ratio: Double)? {
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var stats = vm_statistics64()
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard result == KERN_SUCCESS, total > 0 else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * UInt64(pageSize)
        let ratio = Double(used) / Double(total)
        guard ratio.isFinite else { return nil }
        return (used, total, min(max(ratio, 0), 1))
    }

    private func sampleSwapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return 0 }
        return usage.xsu_used
    }

    private func sampleNetwork(elapsed: TimeInterval?) -> (down: Double, up: Double, total: Double)? {
        let current = interfaceBytes()
        lock.lock()
        let previous = previousNet
        if let current {
            previousNet = current
        }
        lock.unlock()
        guard let elapsed, elapsed > 0, let current, let previous else { return nil }
        var down: UInt64 = 0
        var up: UInt64 = 0
        for (name, bytes) in current {
            guard let before = previous[name] else { continue }
            down &+= Self.wrapped32(bytes.down, before.down)
            up &+= Self.wrapped32(bytes.up, before.up)
        }
        return (Double(down) / elapsed, Double(up) / elapsed, Double(down &+ up) / elapsed)
    }

    private func interfaceBytes() -> [String: (down: UInt32, up: UInt32)]? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var totals: [String: (down: UInt32, up: UInt32)] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let family = current.pointee.ifa_addr?.pointee.sa_family
            if flags & IFF_LOOPBACK == 0,
               family == UInt8(AF_LINK),
               let data = current.pointee.ifa_data,
               let namePointer = current.pointee.ifa_name {
                let name = String(cString: namePointer)
                let network = data.assumingMemoryBound(to: if_data.self).pointee
                let existing = totals[name] ?? (down: 0, up: 0)
                totals[name] = (down: existing.down &+ network.ifi_ibytes, up: existing.up &+ network.ifi_obytes)
            }
            cursor = current.pointee.ifa_next
        }
        return totals
    }

    private static func wrapped32(_ current: UInt32, _ previous: UInt32) -> UInt64 {
        if current >= previous {
            return UInt64(current &- previous)
        }
        return UInt64(UInt32.max &- previous) &+ UInt64(current) &+ 1
    }

    private func sampleBattery() -> BatteryReading? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as NSArray? else {
            return nil
        }
        for item in list {
            let source = item as CFTypeRef
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as NSDictionary?,
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else {
                continue
            }
            let current = (description[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue ?? 0
            let maxCapacity = (description[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue ?? 0
            guard maxCapacity > 0 else { continue }
            let fraction = min(max(current / maxCapacity, 0), 1)
            let voltage = (description[kIOPSVoltageKey] as? NSNumber)?.doubleValue ?? 0
            let amperage = (description[kIOPSCurrentKey] as? NSNumber)?.doubleValue ?? 0
            let watts = (voltage > 0 && amperage != 0)
                ? abs(amperage) * voltage / SysPulseToolMain.MICROWATTS_PER_WATT
                : nil
            let onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return BatteryReading(
                fraction: fraction,
                percent: Int((fraction * 100).rounded()),
                watts: watts,
                onAC: onAC
            )
        }
        return nil
    }

    /// `proc_taskinfo` 的累计时间是 mach 绝对时间，先按 timebase 换成纳秒再算占用。
    private func sampleProcesses(elapsed: TimeInterval?) -> [StatusRank] {
        let current = processCPUTimes()
        lock.lock()
        let previous = previousProcessCPU
        previousProcessCPU = current
        lock.unlock()
        guard let elapsed, elapsed > 0, !previous.isEmpty else { return [] }
        var ranked: [(name: String, percent: Double)] = []
        for (pid, ticks) in current {
            guard let before = previous[pid], ticks >= before else { continue }
            let nanos = machToNanoseconds(ticks &- before)
            let percent = Double(nanos) / SysPulseToolMain.NANOSECONDS_PER_SECOND / elapsed * 100
            guard percent > 0, percent.isFinite, let name = processName(pid) else { continue }
            ranked.append((name, percent))
        }
        ranked.sort { $0.percent > $1.percent }
        return ranked.prefix(SysPulseToolMain.PROCESS_LIMIT).map { item in
            StatusRank(
                name: item.name,
                fraction: min(item.percent / 100, 1),
                value: Self.percentText(item.percent)
            )
        }
    }

    private func machToNanoseconds(_ ticks: UInt64) -> UInt64 {
        guard timebase.denom > 0 else { return 0 }
        return ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
    }

    private func processCPUTimes() -> [Int32: UInt64] {
        var times: [Int32: UInt64] = [:]
        for pid in allPids() where pid > 0 {
            var info = proc_taskinfo()
            let size = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.stride))
            guard size == Int32(MemoryLayout<proc_taskinfo>.stride) else { continue }
            times[pid] = info.pti_total_user &+ info.pti_total_system
        }
        return times
    }

    private func allPids() -> [pid_t] {
        var capacity = SysPulseToolMain.PID_BUFFER_START
        while capacity <= SysPulseToolMain.PID_BUFFER_LIMIT {
            var buffer = [pid_t](repeating: 0, count: capacity)
            let byteCount = buffer.withUnsafeMutableBufferPointer { pointer in
                proc_listallpids(pointer.baseAddress, Int32(capacity * MemoryLayout<pid_t>.stride))
            }
            if byteCount <= 0 { return [] }
            let count = Int(byteCount) / MemoryLayout<pid_t>.stride
            if count < capacity {
                return Array(buffer.prefix(count))
            }
            capacity *= 2
        }
        return []
    }

    private func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        if length > 0 {
            let name = URL(fileURLWithPath: Self.string(from: buffer)).lastPathComponent
            if !name.isEmpty { return name }
        }
        var nameBuffer = [CChar](repeating: 0, count: SysPulseToolMain.PROCESS_NAME_BYTES)
        guard proc_name(pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 else { return nil }
        let name = Self.string(from: nameBuffer)
        return name.isEmpty ? nil : name
    }

    private static func string(from bytes: [CChar]) -> String {
        let scalars = bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: scalars, as: UTF8.self)
    }
}

private struct BatteryReading {
    var fraction: Double
    var percent: Int
    var watts: Double?
    var onAC: Bool
}

SysPulseToolMain.main()
