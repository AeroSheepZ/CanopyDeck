import Foundation

/// 不再安装。运行中的 SysPulse 是 `Sources/Tools/SysPulse` 里的独立进程。

/// 系统状态。向内核登记一行读数和采样点，不认识刘海。
@MainActor
final class SysPulseTool: CanopyPlugin {
    let id = "com.canopydeck.plugin.syspulse"
    let displayName = "SysPulse"

    private static let statusID = "com.canopydeck.plugin.syspulse.status"
    private static let defaultInterval: Double = 1
    private static let defaultThreshold: Double = 80
    private static let waveCapacity = 60

    private let sampler = SystemSampler()
    private var cpuHistory: [Double] = []
    private var memoryHistory: [Double] = []
    private var task: Task<Void, Never>?
    private var kernel: Kernel?

    func activate(_ kernel: Kernel) {
        self.kernel = kernel
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.publish()
                let interval = self?.refreshInterval() ?? Self.defaultInterval
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    func deactivate() {
        task?.cancel()
        task = nil
        kernel?.replaceStatuses(owner: id, with: [])
        kernel = nil
    }

    private func refreshInterval() -> Double {
        if let value = SettingsStore.shared.pluginPreferences(for: id)["refreshInterval"],
           case .number(let seconds) = value, seconds > 0 {
            return seconds
        }
        return Self.defaultInterval
    }

    private func threshold() -> Double {
        if let value = SettingsStore.shared.pluginPreferences(for: id)["highLoadThreshold"],
           case .number(let percent) = value {
            return percent
        }
        return Self.defaultThreshold
    }

    private func primaryIsMemory() -> Bool {
        if let value = SettingsStore.shared.pluginPreferences(for: id)["primaryMetric"],
           case .selection(let metric) = value {
            return metric == "memory"
        }
        return false
    }

    private func publish() {
        guard let metrics = sampler.sample(), let kernel else { return }
        push(metrics.cpuUsage, into: &cpuHistory)
        push(metrics.memoryUsage, into: &memoryHistory)
        let cpuPercent = Int((metrics.cpuUsage * 100).rounded())
        let memoryPercent = Int((metrics.memoryUsage * 100).rounded())
        let warning = Double(cpuPercent) >= threshold()
        let text = primaryIsMemory() ? "内存 \(memoryPercent)%" : "CPU \(cpuPercent)%"
        let samples = primaryIsMemory() ? memoryHistory : cpuHistory
        kernel.replaceStatuses(owner: id, with: [
            StatusContribution(
                id: Self.statusID,
                ownerID: id,
                text: text,
                systemImage: "cpu",
                isWarning: warning,
                readings: [
                    ("CPU", "\(cpuPercent)%"),
                    ("内存", "\(memoryPercent)%"),
                    ("已用内存", String(format: "%.1f GB", metrics.memoryUsedGB))
                ],
                samples: samples
            )
        ])
    }

    private func push(_ value: Double, into history: inout [Double]) {
        history.append(value)
        if history.count > Self.waveCapacity {
            history.removeFirst(history.count - Self.waveCapacity)
        }
    }
}
