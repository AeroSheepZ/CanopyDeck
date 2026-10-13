import CanopyToolWire
import Darwin
import Foundation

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
    static let PRIMARY_CPU = "cpu"
    static let PRIMARY_MEMORY = "memory"
    static let BYTES_PER_GIBIBYTE: Double = 1_073_741_824
    static let SECONDS_PER_MINUTE = 60
    static let SECONDS_PER_HOUR = 3_600
    static let SECONDS_PER_DAY = 86_400
    static let THERMAL_SERIOUS = "严重"
    static let THERMAL_CRITICAL = "危急"

    static func main() {
        let peer = ToolPeer.stdio()
        let state = SamplerState()
        peer.send(.hello(ToolManifest(
            id: pluginID,
            name: "系统监控",
            preferences: [
                .stepper(
                    id: "refreshInterval",
                    label: "刷新间隔（秒）",
                    min: REFRESH_INTERVAL_MIN,
                    max: REFRESH_INTERVAL_MAX,
                    step: REFRESH_INTERVAL_STEP,
                    defaultValue: DEFAULT_REFRESH_INTERVAL
                ),
                .stepper(
                    id: "highLoadThreshold",
                    label: "CPU 高负载告警阈值（%）",
                    min: HIGH_LOAD_THRESHOLD_MIN,
                    max: HIGH_LOAD_THRESHOLD_MAX,
                    step: HIGH_LOAD_THRESHOLD_STEP,
                    defaultValue: DEFAULT_HIGH_LOAD_THRESHOLD
                ),
                .picker(
                    id: "primaryMetric",
                    label: "主读数",
                    options: [
                        ToolPreferenceOption(value: PRIMARY_CPU, label: "CPU 负载"),
                        ToolPreferenceOption(value: PRIMARY_MEMORY, label: "内存占用")
                    ],
                    defaultValue: PRIMARY_CPU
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
    private var threshold: Double = SysPulseToolMain.DEFAULT_HIGH_LOAD_THRESHOLD
    private var primaryIsMemory = false
    private var previousCPU: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var cpuHistory: [Double] = []
    private var memoryHistory: [Double] = []

    var interval: Double {
        lock.lock()
        defer { lock.unlock() }
        return refreshInterval
    }

    private var refreshInterval: Double = SysPulseToolMain.DEFAULT_REFRESH_INTERVAL

    func apply(_ values: [String: ToolPref]) {
        lock.lock()
        defer { lock.unlock() }
        if case .number(let seconds)? = values["refreshInterval"], seconds > 0 {
            refreshInterval = seconds
        }
        if case .number(let percent)? = values["highLoadThreshold"] {
            threshold = percent
        }
        if case .selection(let metric)? = values["primaryMetric"] {
            primaryIsMemory = metric == SysPulseToolMain.PRIMARY_MEMORY
        }
    }

    func publish(_ peer: ToolPeer) {
        guard let cpu = sampleCPU(), let memory = sampleMemory() else { return }
        let load = sampleLoadAverage()
        let disk = sampleDisk()
        let thermal = thermalLabel()
        lock.lock()
        push(cpu, into: &cpuHistory)
        push(memory.ratio, into: &memoryHistory)
        let cpuPercent = Int((cpu * 100).rounded())
        let memoryPercent = Int((memory.ratio * 100).rounded())
        let warning = Double(cpuPercent) >= threshold
            || thermal == SysPulseToolMain.THERMAL_SERIOUS
        let level: StatusLevel
        if thermal == SysPulseToolMain.THERMAL_CRITICAL {
            level = .critical
        } else if warning {
            level = .warning
        } else {
            level = .quiet
        }
        let indicator = "\(primaryIsMemory ? memoryPercent : cpuPercent)%"
        let samples = primaryIsMemory ? memoryHistory : cpuHistory
        lock.unlock()
        var readings = [
            ToolReading(label: "CPU", value: "\(cpuPercent)%"),
            ToolReading(label: "内存", value: "\(Self.gigabytes(memory.used)) / \(Self.gigabytes(memory.total)) GB"),
            ToolReading(label: "核心", value: "\(ProcessInfo.processInfo.processorCount)")
        ]
        if let load {
            readings.append(ToolReading(label: "负载", value: String(format: "%.2f", load)))
        }
        readings.append(ToolReading(label: "运行", value: Self.uptimeText(ProcessInfo.processInfo.systemUptime)))
        if let disk {
            readings.append(ToolReading(
                label: "磁盘",
                value: "\(Self.gigabytes(disk.used)) / \(Self.gigabytes(disk.total)) GB"
            ))
        }
        if let thermal {
            readings.append(ToolReading(label: "热状态", value: thermal))
        }
        peer.send(.status(ToolStatusLine(
            id: SysPulseToolMain.statusID,
            text: "系统监控",
            systemImage: primaryIsMemory ? "memorychip" : "cpu",
            level: level,
            readings: readings,
            samples: samples,
            indicator: indicator
        )))
    }

    private static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f", Double(bytes) / SysPulseToolMain.BYTES_PER_GIBIBYTE)
    }

    private static func uptimeText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let days = total / SysPulseToolMain.SECONDS_PER_DAY
        let hours = (total % SysPulseToolMain.SECONDS_PER_DAY) / SysPulseToolMain.SECONDS_PER_HOUR
        let minutes = (total % SysPulseToolMain.SECONDS_PER_HOUR) / SysPulseToolMain.SECONDS_PER_MINUTE
        if days > 0 { return "\(days) 天 \(hours) 小时" }
        if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
        return "\(max(minutes, 1)) 分"
    }

    private func push(_ value: Double, into history: inout [Double]) {
        history.append(value)
        if history.count > SysPulseToolMain.waveCapacity {
            history.removeFirst(history.count - SysPulseToolMain.waveCapacity)
        }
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
        guard usage.isFinite, (0...1).contains(usage) else { return nil }
        return usage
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

    private func thermalLabel() -> String? {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:
            return "正常"
        case .fair:
            return "偏热"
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
        guard ratio.isFinite, (0...1).contains(ratio) else { return nil }
        return (used, total, ratio)
    }
}

SysPulseToolMain.main()
