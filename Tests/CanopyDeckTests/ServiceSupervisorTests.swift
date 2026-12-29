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
}

private extension ServiceSupervisor.StopOutcome {
    var isOK: Bool {
        if case .ok = self { return true }
        return false
    }
}
