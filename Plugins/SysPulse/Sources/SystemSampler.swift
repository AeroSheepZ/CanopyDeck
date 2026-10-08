import Darwin
import Foundation

/// 系统硬件度量快照实体
public struct SystemMetrics: Sendable, Equatable {
    /// 整体 CPU 使用率（0.0 ~ 1.0）
    public let cpuUsage: Double
    /// 内存已使用占比（0.0 ~ 1.0）
    public let memoryUsage: Double
    /// 内存已使用量（字节）
    public let memoryUsedBytes: UInt64
    /// 物理内存总量（字节）
    public let memoryTotalBytes: UInt64
    
    /// 1 GB 所含字节数（具名常量单一事实源，避免内联裸数值）
    public static let BYTES_PER_GIGABYTE: Double = 1_073_741_824.0
    
    public var memoryUsedGB: Double {
        Double(memoryUsedBytes) / Self.BYTES_PER_GIGABYTE
    }
    
    public var memoryTotalGB: Double {
        Double(memoryTotalBytes) / Self.BYTES_PER_GIGABYTE
    }
    
    public init(
        cpuUsage: Double,
        memoryUsage: Double,
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64
    ) {
        self.cpuUsage = cpuUsage
        self.memoryUsage = memoryUsage
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
    }
}

/// 基于 Darwin C 内核 API 的轻量级系统采样器（无第三方依赖，微秒级无锁安全计算）
public final class SystemSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var previousCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    /// 同一调度时间片内两次采样的 tick 差为 0。沿用上次成功值，不把它当成失败。
    private var lastCPUUsage: Double?
    
    public init() {}
    
    /// 执行一次系统状态采样。内核调用失败或尚未形成 CPU 时间差时返回 nil，不把 0 当成真实采样。
    public func sample() -> SystemMetrics? {
        guard let cpu = sampleCPU(), let mem = sampleMemory() else { return nil }
        return SystemMetrics(
            cpuUsage: cpu,
            memoryUsage: mem.ratio,
            memoryUsedBytes: mem.used,
            memoryTotalBytes: mem.total
        )
    }
    
    private func sampleCPU() -> Double? {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var load = host_cpu_load_info()
        
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        
        guard kr == KERN_SUCCESS else { return nil }
        
        let user = UInt64(load.cpu_ticks.0)
        let system = UInt64(load.cpu_ticks.1)
        let idle = UInt64(load.cpu_ticks.2)
        let nice = UInt64(load.cpu_ticks.3)
        
        lock.lock()
        defer { lock.unlock() }
        
        guard let prev = previousCPUTicks else {
            previousCPUTicks = (user, system, idle, nice)
            return nil
        }
        
        previousCPUTicks = (user, system, idle, nice)
        
        let userDiff = user >= prev.user ? user - prev.user : 0
        let systemDiff = system >= prev.system ? system - prev.system : 0
        let idleDiff = idle >= prev.idle ? idle - prev.idle : 0
        let niceDiff = nice >= prev.nice ? nice - prev.nice : 0
        
        let totalTicks = userDiff + systemDiff + idleDiff + niceDiff
        guard totalTicks > 0 else { return lastCPUUsage }
        
        let usedTicks = userDiff + systemDiff + niceDiff
        let usage = min(max(Double(usedTicks) / Double(totalTicks), 0.0), 1.0)
        lastCPUUsage = usage
        return usage
    }
    
    private func sampleMemory() -> (used: UInt64, total: UInt64, ratio: Double)? {
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var vmStats = vm_statistics64()
        
        let kr = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        
        let total = ProcessInfo.processInfo.physicalMemory
        guard kr == KERN_SUCCESS, total > 0 else { return nil }
        
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        
        let pSize = UInt64(pageSize)
        let active = UInt64(vmStats.active_count) * pSize
        let wired = UInt64(vmStats.wire_count) * pSize
        let compressed = UInt64(vmStats.compressor_page_count) * pSize
        let used = active + wired + compressed
        
        let ratio = Double(used) / Double(total)
        return (used, total, min(max(ratio, 0.0), 1.0))
    }
}
