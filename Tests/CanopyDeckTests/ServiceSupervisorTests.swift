import CanopyToolWire
import Foundation
@testable import ServicesCore
import Testing

@Suite("ServicesCore 状态恢复与回滚测试")
struct ServiceSupervisorTests {
    private func makeTempRoot(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ServiceSupervisorTests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try SafeFileStore.ensureDirectory(root)
        return root
    }

    private func makeExitRecord(serviceID: String, projectPath: String, exitedAt: TimeInterval) -> ExitedServiceRecord {
        ExitedServiceRecord(
            serviceID: serviceID,
            projectName: "demo",
            projectPath: projectPath,
            script: "build",
            packageManager: .npm,
            startedBy: .user,
            startedAt: exitedAt - 5,
            exitedAt: exitedAt,
            exitCode: 0,
            signal: nil,
            exitReason: .completed,
            logPath: "/tmp/ignored.log",
            errorTail: ["done"]
        )
    }

    @Test("state.json 为软链时阻止启动，恢复合法文件后合并既有退出记录与最近使用时间")
    func recoveryMergesValidStateInsteadOfOverwriting() throws {
        let root = try makeTempRoot("recovery")
        defer { try? FileManager.default.removeItem(at: root) }

        let projectDir = root.appendingPathComponent("demo", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let markerFile = root.appendingPathComponent("spawned.marker")
        let pkgJSON = """
        {"name":"demo","scripts":{"build":"touch '\(markerFile.path)'"}}
        """
        try Data(pkgJSON.utf8).write(to: projectDir.appendingPathComponent("package.json"))

        let target = root.appendingPathComponent("target.json")
        try Data("{}".utf8).write(to: target)
        let stateURL = root.appendingPathComponent("state.json")
        try FileManager.default.createSymbolicLink(at: stateURL, withDestinationURL: target)

        let supervisor = ServiceSupervisor(rootURL: root)
        _ = supervisor.updateScanDirectories([root.path])

        // 1. state.json 为软链时必须在 posix_spawn 之前阻断，marker 文件绝不能出现。
        let blocked = supervisor.ensure(projectQuery: "demo", script: "build", source: .user, isStopping: { false })
        guard case .failure(let blockedMessage) = blocked else {
            Issue.record("预期在 state.json 为软链时阻止启动，实际返回 \(blocked)")
            return
        }
        #expect(!blockedMessage.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: markerFile.path))

        // 2. 恢复为合法 state.json 后再次 ensure，必须先合并既有退出记录再放行。
        try FileManager.default.removeItem(at: stateURL)
        let exitID = "0123456789abcdef"
        let exitRecord = makeExitRecord(serviceID: exitID, projectPath: projectDir.path, exitedAt: 1_700_000_000)
        let payload: [String: Any] = [
            "services": [],
            "lastUsedByProject": [projectDir.path: 1_700_000_123.0],
            "recentExits": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(exitRecord))]
        ]
        try SafeFileStore.writeAtomic(
            try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
            to: stateURL
        )

        let resumed = supervisor.ensure(projectQuery: "demo", script: "build", source: .user, isStopping: { false })
        guard case .ok = resumed else {
            Issue.record("预期恢复合法 state.json 后 ensure 成功，实际返回 \(resumed)")
            return
        }
        #expect(FileManager.default.fileExists(atPath: markerFile.path))
        let snapshot = supervisor.currentSnapshotVersioned().snapshot
        #expect(snapshot.recentExits.contains { $0.serviceID == exitID })
        #expect(supervisor.dismissExit(serviceID: exitID).isOK)
        #expect(!supervisor.currentSnapshotVersioned().snapshot.recentExits.contains { $0.serviceID == exitID })
    }

    @Test("dismissExit 在 state.json 写盘失败时回滚内存退出记录")
    func dismissExitRollsBackOnPersistFailure() throws {
        let root = try makeTempRoot("dismiss-rollback")
        defer { try? FileManager.default.removeItem(at: root) }

        let stateURL = root.appendingPathComponent("state.json")
        let exitID = "fedcba9876543210"
        let projectPath = root.appendingPathComponent("app", isDirectory: true).path
        let exitRecord = makeExitRecord(serviceID: exitID, projectPath: projectPath, exitedAt: 1_700_000_500)
        let payload: [String: Any] = [
            "services": [],
            "lastUsedByProject": [projectPath: 1_700_000_500.0],
            "recentExits": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(exitRecord))]
        ]
        try SafeFileStore.writeAtomic(
            try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
            to: stateURL
        )

        let supervisor = ServiceSupervisor(rootURL: root)
        #expect(supervisor.currentSnapshotVersioned().snapshot.recentExits.contains { $0.serviceID == exitID })

        // 将 state.json 替换为软链触发 saveState() 失败。
        let target = root.appendingPathComponent("target.json")
        try Data("{}".utf8).write(to: target)
        try FileManager.default.removeItem(at: stateURL)
        try FileManager.default.createSymbolicLink(at: stateURL, withDestinationURL: target)

        let outcome = supervisor.dismissExit(serviceID: exitID)
        #expect(!outcome.isOK)
        #expect(supervisor.currentSnapshotVersioned().snapshot.recentExits.contains { $0.serviceID == exitID })
    }

    @Test("sweepOrphanLogs 仅清理超期孤立日志，保留退出记录、近期文件、非标准名与异常 state 场景")
    func sweepOrphanLogsRespectsRetentionAndGuards() throws {
        let root = try makeTempRoot("orphan-logs")
        defer { try? FileManager.default.removeItem(at: root) }

        let logsDir = root.appendingPathComponent("logs", isDirectory: true)
        try SafeFileStore.ensureDirectory(logsDir, excludeFromBackup: true)

        let staleID = "1111111111111111"
        let freshID = "2222222222222222"
        let exitedID = "3333333333333333"
        let staleLog = logsDir.appendingPathComponent("\(staleID).log")
        let freshLog = logsDir.appendingPathComponent("\(freshID).log")
        let exitedLog = logsDir.appendingPathComponent("\(exitedID).log")
        let nonStandardLog = logsDir.appendingPathComponent("manual.log")
        let symlinkTarget = root.appendingPathComponent("keep.txt")
        let symlinkLog = logsDir.appendingPathComponent("4444444444444444.log")

        let now = Date()
        let oldDate = now.addingTimeInterval(-(ServiceSupervisor.ORPHAN_LOG_RETENTION_SECONDS + 3_600))
        for file in [staleLog, freshLog, exitedLog, nonStandardLog, symlinkTarget] {
            try Data("log".utf8).write(to: file)
        }
        try FileManager.default.createSymbolicLink(at: symlinkLog, withDestinationURL: symlinkTarget)
        for file in [staleLog, exitedLog, nonStandardLog] {
            try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: file.path)
        }

        let stateURL = root.appendingPathComponent("state.json")
        let exitRecord = makeExitRecord(serviceID: exitedID, projectPath: root.path, exitedAt: 1_700_000_000)
        let payload: [String: Any] = [
            "services": [],
            "lastUsedByProject": [:],
            "recentExits": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(exitRecord))]
        ]
        try SafeFileStore.writeAtomic(
            try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
            to: stateURL
        )

        _ = ServiceSupervisor(rootURL: root)
        #expect(!FileManager.default.fileExists(atPath: staleLog.path))
        #expect(FileManager.default.fileExists(atPath: freshLog.path))
        #expect(FileManager.default.fileExists(atPath: exitedLog.path))
        #expect(FileManager.default.fileExists(atPath: nonStandardLog.path))
        #expect(FileManager.default.fileExists(atPath: symlinkLog.path))
        #expect(FileManager.default.fileExists(atPath: symlinkTarget.path))

        // state.json 异常时必须跳过清扫。
        let rootBlocked = try makeTempRoot("orphan-logs-blocked")
        defer { try? FileManager.default.removeItem(at: rootBlocked) }
        let blockedLogsDir = rootBlocked.appendingPathComponent("logs", isDirectory: true)
        try SafeFileStore.ensureDirectory(blockedLogsDir, excludeFromBackup: true)
        let blockedStale = blockedLogsDir.appendingPathComponent("\(staleID).log")
        try Data("log".utf8).write(to: blockedStale)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: blockedStale.path)
        let dummy = rootBlocked.appendingPathComponent("dummy.json")
        try Data("{}".utf8).write(to: dummy)
        try FileManager.default.createSymbolicLink(at: rootBlocked.appendingPathComponent("state.json"), withDestinationURL: dummy)

        _ = ServiceSupervisor(rootURL: rootBlocked)
        #expect(FileManager.default.fileExists(atPath: blockedStale.path))

        // state.json 损坏并成功隔离后，同样必须跳过启动期清扫以防误删待恢复服务日志。
        let rootQuarantined = try makeTempRoot("orphan-logs-quarantined")
        defer { try? FileManager.default.removeItem(at: rootQuarantined) }
        let qLogsDir = rootQuarantined.appendingPathComponent("logs", isDirectory: true)
        try SafeFileStore.ensureDirectory(qLogsDir, excludeFromBackup: true)
        let qStale = qLogsDir.appendingPathComponent("\(staleID).log")
        try Data("log".utf8).write(to: qStale)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: qStale.path)
        try Data("{corrupt json".utf8).write(to: rootQuarantined.appendingPathComponent("state.json"))

        _ = ServiceSupervisor(rootURL: rootQuarantined)
        #expect(FileManager.default.fileExists(atPath: qStale.path))

        // 硬链接（st_nlink > 1）的过期孤立日志必须保留，避免影响外部硬链引用。
        let rootHardlink = try makeTempRoot("orphan-logs-hardlink")
        defer { try? FileManager.default.removeItem(at: rootHardlink) }
        let hLogsDir = rootHardlink.appendingPathComponent("logs", isDirectory: true)
        try SafeFileStore.ensureDirectory(hLogsDir, excludeFromBackup: true)
        let hTarget = rootHardlink.appendingPathComponent("shared.log")
        let hStale = hLogsDir.appendingPathComponent("\(staleID).log")
        try Data("shared".utf8).write(to: hTarget)
        try FileManager.default.linkItem(at: hTarget, to: hStale)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: hStale.path)

        _ = ServiceSupervisor(rootURL: rootHardlink)
        #expect(FileManager.default.fileExists(atPath: hStale.path))
    }
}

private extension ServiceSupervisor.StopOutcome {
    var isOK: Bool {
        if case .ok = self { return true }
        return false
    }
}
