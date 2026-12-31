import Darwin
import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("AssistantCLILinker 软链与 MCP 配置测试")
struct AssistantCLILinkerTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy_linker_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeExecutable(at url: URL) throws {
        try "#!/bin/sh\nexit 0\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(chmod(url.path, 0o755) == 0)
    }

    @Test("创建软链、幂等命中（含相对软链）、原子修复 CanopyDeck 悬空软链并拒绝覆盖无关断链/冲突/临时路径")
    func testLinkCLILifecycle() throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cliURL = temp.appendingPathComponent("App.app/Contents/MacOS/canopy")
        try FileManager.default.createDirectory(at: cliURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeExecutable(at: cliURL)

        let linkURL = temp.appendingPathComponent("bin/canopy")

        // 首次创建。
        let first = AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL)
        #expect(first == .success(.created(linkPath: linkURL.path)))

        // 重复点击幂等。
        let second = AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL)
        #expect(second == .success(.alreadyLinked(linkPath: linkURL.path)))

        // 相对软链指向同一可执行文件应视为已链接。
        try FileManager.default.removeItem(at: linkURL)
        #expect(symlink("../App.app/Contents/MacOS/canopy", linkURL.path) == 0)
        let rel = AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL)
        #expect(rel == .success(.alreadyLinked(linkPath: linkURL.path)))

        // 指向已删除 CanopyDeck 应用包的悬空软链应原子修复。
        try FileManager.default.removeItem(at: linkURL)
        #expect(symlink(temp.appendingPathComponent("Deleted.app/Contents/MacOS/canopy").path, linkURL.path) == 0)
        let repaired = AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL)
        #expect(repaired == .success(.repairedDangling(linkPath: linkURL.path)))

        // 无关悬空软链（如离线卷或他方工具）应视为冲突且拒绝自动删除。
        try FileManager.default.removeItem(at: linkURL)
        let foreignBroken = temp.appendingPathComponent("offline-volume/other-tool").path
        #expect(symlink(foreignBroken, linkURL.path) == 0)
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .conflict)
        #expect(AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL) == .failure(.conflict(linkPath: linkURL.path)))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: linkURL.path)) == foreignBroken)

        // 自环软链（ELOOP）应视为冲突而非悬空。
        try FileManager.default.removeItem(at: linkURL)
        #expect(symlink("canopy", linkURL.path) == 0)
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .conflict)
        #expect(AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL) == .failure(.conflict(linkPath: linkURL.path)))

        // 指向其他有效可执行文件时拒绝覆盖。
        let otherURL = temp.appendingPathComponent("other-canopy")
        try makeExecutable(at: otherURL)
        try FileManager.default.removeItem(at: linkURL)
        #expect(symlink(otherURL.path, linkURL.path) == 0)
        let conflict = AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL)
        #expect(conflict == .failure(.conflict(linkPath: linkURL.path)))

        // 拒绝相对路径、/tmp 带 +x 目录与 App Translocation 临时路径。
        #expect(AssistantCLILinker.status(cliPath: "./canopy", linkURL: temp.appendingPathComponent("bin/rel")) == .missingExecutable)
        #expect(!AssistantCLILinker.isUsableExecutable(at: "/tmp"))
        #expect(AssistantCLILinker.status(cliPath: "/tmp", linkURL: temp.appendingPathComponent("bin/dir")) == .missingExecutable)
        let translocatedPath = "/private/var/folders/xx/AppTranslocation/ABC/d/CanopyDeck.app/Contents/MacOS/canopy"
        #expect(AssistantCLILinker.linkCLI(cliPath: translocatedPath, linkURL: temp.appendingPathComponent("bin/canopy-t")) == .failure(.appTranslocated(cliPath: translocatedPath)))
        guard case .failure(.appTranslocated) = AssistantCLILinker.uninstallCLI(cliPath: translocatedPath, linkURL: linkURL) else {
            Issue.record("预期 uninstallCLI 对 AppTranslocation 返回 appTranslocated 错误")
            return
        }
        // 已链接或悬空软链在源二进制丢失 +x 后应返回 missingExecutable（而非继续引导修复或拷贝）。
        try FileManager.default.removeItem(at: linkURL)
        #expect(AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL) == .success(.created(linkPath: linkURL.path)))
        #expect(chmod(cliURL.path, 0o644) == 0)
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .missingExecutable)
        #expect(chmod(cliURL.path, 0o755) == 0)
    }

    @Test("mcpConfigJSON 生成合法可读 JSON（不转义斜杠）")
    func testMCPConfigJSON() throws {
        let path = "/Applications/My \"Canopy\" App.app/Contents/MacOS/CanopyMCP"
        let json = try #require(AssistantCLILinker.mcpConfigJSON(mcpPath: path))
        #expect(!json.contains("\\/"))
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let servers = try #require(object["mcpServers"] as? [String: Any])
        let canopy = try #require(servers["canopydeck"] as? [String: Any])
        #expect(canopy["command"] as? String == path)
    }

    @Test("CLI 状态检测、unlink 安全卸载与 PATH 严格检测")
    func testCLIStatusUninstallAndPATH() throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }

        let cliURL = temp.appendingPathComponent("CanopyDeck.app/Contents/MacOS/canopy")
        try FileManager.default.createDirectory(at: cliURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeExecutable(at: cliURL)

        let otherURL = temp.appendingPathComponent("other-canopy")
        try makeExecutable(at: otherURL)

        let linkURL = temp.appendingPathComponent("bin/canopy")
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .notLinked)
        #expect(AssistantCLILinker.status(cliPath: temp.appendingPathComponent("missing/canopy").path, linkURL: linkURL) == .missingExecutable)

        _ = AssistantCLILinker.linkCLI(cliPath: cliURL.path, linkURL: linkURL)
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .linked)
        if case .failure(let error) = AssistantCLILinker.uninstallCLI(cliPath: cliURL.path, linkURL: linkURL) {
            Issue.record("预期卸载成功，实际失败：\(error)")
        }
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .notLinked)

        // CanopyDeck 悬空软链与冲突软链均拒绝卸载。
        try FileManager.default.createDirectory(at: linkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(symlink(temp.appendingPathComponent("Gone.app/Contents/MacOS/canopy").path, linkURL.path) == 0)
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .dangling)
        guard case .failure(.conflict(let danglingPath)) = AssistantCLILinker.uninstallCLI(cliPath: cliURL.path, linkURL: linkURL) else {
            Issue.record("预期悬空软链拒绝卸载")
            return
        }
        #expect(danglingPath == linkURL.path)
        try FileManager.default.removeItem(at: linkURL)

        #expect(symlink(otherURL.path, linkURL.path) == 0)
        #expect(AssistantCLILinker.status(cliPath: cliURL.path, linkURL: linkURL) == .conflict)
        guard case .failure(.conflict(let conflictPath)) = AssistantCLILinker.uninstallCLI(cliPath: cliURL.path, linkURL: linkURL) else {
            Issue.record("预期冲突软链拒绝卸载")
            return
        }
        #expect(conflictPath == linkURL.path)

        let fakeHome = temp.appendingPathComponent("home", isDirectory: true).path
        #expect(AssistantCLILinker.isLocalBinOnPATH(environment: ["HOME": fakeHome, "PATH": "/usr/bin:$HOME/.local/bin"]))
        #expect(AssistantCLILinker.isLocalBinOnPATH(environment: ["HOME": fakeHome, "PATH": "/usr/bin:~/.local/bin"]))
        #expect(AssistantCLILinker.isLocalBinOnPATH(environment: ["HOME": fakeHome, "PATH": "/usr/bin"], additionalPATH: "\(fakeHome)/.local/bin"))
        #expect(!AssistantCLILinker.isLocalBinOnPATH(environment: ["HOME": fakeHome, "PATH": "/usr/bin:."]))
        #expect(!AssistantCLILinker.isLocalBinOnPATH(environment: ["HOME": fakeHome, "PATH": "/usr/bin:/bin"]))
        #expect(AssistantCLILinker.PATH_EXPORT_COMMAND == "export PATH=\"$HOME/.local/bin${PATH:+:$PATH}\"")
    }
}
