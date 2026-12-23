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

    @Test("Agent Skill 软链安装、幂等、修复、卸载、SKILL.md 校验与冲突保护")
    func testAgentSkillLifecycle() throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }

        let home = temp.appendingPathComponent("home", isDirectory: true)
        let skillDir = temp.appendingPathComponent("App.app/Contents/Resources/skills/canopy", isDirectory: true)
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try "# Canopy\n".write(to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let emptySkillDir = temp.appendingPathComponent("Empty.app/Contents/Resources/skills/canopy", isDirectory: true)
        try FileManager.default.createDirectory(at: emptySkillDir, withIntermediateDirectories: true)
        #expect(
            AssistantAgentIntegration.installSkill(for: .claude, bundledSkillDir: emptySkillDir, homeDirectory: home)
                == .failure(.missingBundledSkill)
        )
        // SKILL.md 为目录而非普通文件时也必须拒绝。
        let dirSkillDir = temp.appendingPathComponent("DirSkill.app/Contents/Resources/skills/canopy", isDirectory: true)
        try FileManager.default.createDirectory(at: dirSkillDir.appendingPathComponent("SKILL.md", isDirectory: true), withIntermediateDirectories: true)
        #expect(
            AssistantAgentIntegration.installSkill(for: .claude, bundledSkillDir: dirSkillDir, homeDirectory: home)
                == .failure(.missingBundledSkill)
        )

        let claudeDir = home.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        // 普通文件同名占用标记路径不应被判定为已检测到 Agent 目录。
        let agentsFile = home.appendingPathComponent(".agents", isDirectory: false)
        try "not-a-dir".write(to: agentsFile, atomically: true, encoding: .utf8)

        let before = AssistantAgentIntegration.snapshots(mcpPath: "/tmp/nonexistent-mcp", bundledSkillDir: skillDir, homeDirectory: home)
        let claudeBefore = try #require(before.first { $0.id == .claude })
        let universalBefore = try #require(before.first { $0.id == .universal })
        #expect(claudeBefore.detected)
        #expect(!universalBefore.detected)
        #expect(claudeBefore.skillStatus == .notInstalled)
        #expect(claudeBefore.mcpStatus == .missingExecutable)

        // 安装 -> 幂等 -> 悬空修复 -> 卸载。
        if case .failure = AssistantAgentIntegration.installSkill(for: .claude, bundledSkillDir: skillDir, homeDirectory: home) {
            Issue.record("预期 Claude Skill 安装成功")
        }
        if case .failure = AssistantAgentIntegration.installSkill(for: .claude, bundledSkillDir: skillDir, homeDirectory: home) {
            Issue.record("预期 Claude Skill 重复安装幂等成功")
        }
        let installed = AssistantAgentIntegration.snapshots(mcpPath: "/tmp/nonexistent-mcp", bundledSkillDir: skillDir, homeDirectory: home)
        #expect(installed.first { $0.id == .claude }?.skillStatus == .installed)

        let target = AssistantAgentIntegration.skillLinkURL(for: .claude, home: home)
        try FileManager.default.removeItem(at: target)
        #expect(symlink(temp.appendingPathComponent("Deleted.app/Contents/Resources/skills/canopy").path, target.path) == 0)
        #expect(
            AssistantAgentIntegration.snapshots(mcpPath: "/tmp/nonexistent-mcp", bundledSkillDir: skillDir, homeDirectory: home)
                .first { $0.id == .claude }?.skillStatus == .dangling
        )
        if case .failure = AssistantAgentIntegration.installSkill(for: .claude, bundledSkillDir: skillDir, homeDirectory: home) {
            Issue.record("预期悬空 Skill 软链修复成功")
        }
        if case .failure = AssistantAgentIntegration.uninstallSkill(for: .claude, bundledSkillDir: skillDir, homeDirectory: home) {
            Issue.record("预期 Claude Skill 卸载成功")
        }
        #expect(
            AssistantAgentIntegration.snapshots(mcpPath: "/tmp/nonexistent-mcp", bundledSkillDir: skillDir, homeDirectory: home)
                .first { $0.id == .claude }?.skillStatus == .notInstalled
        )

        // 非当前应用的 Skill 目录应拒绝覆盖和卸载。
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        #expect(
            AssistantAgentIntegration.installSkill(for: .claude, bundledSkillDir: skillDir, homeDirectory: home)
                == .failure(.conflict(path: target.path))
        )
        #expect(
            AssistantAgentIntegration.uninstallSkill(for: .claude, bundledSkillDir: skillDir, homeDirectory: home)
                == .failure(.conflict(path: target.path))
        )
    }

    @Test("Agent JSON MCP 保留字段与权限、拒绝软链/自定义参数/损坏配置/缺失可执行文件，并安全转义命令与 TOML")
    func testAgentJSONMCPAndSnippets() throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }

        let home = temp.appendingPathComponent("home", isDirectory: true)
        let mcpURL = temp.appendingPathComponent("CanopyDeck.app/Contents/MacOS/CanopyMCP")
        let foreignURL = temp.appendingPathComponent("OldCanopy.app/Contents/MacOS/CanopyMCP")
        try FileManager.default.createDirectory(at: mcpURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: foreignURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeExecutable(at: mcpURL)
        try makeExecutable(at: foreignURL)
        let mcpPath = mcpURL.path

        // 缺失可执行文件时拒绝写入。
        let missingMCP = temp.appendingPathComponent("missing/CanopyMCP").path
        #expect(
            AssistantAgentIntegration.installJSONMCP(for: .cursor, mcpPath: missingMCP, homeDirectory: home)
                == .failure(.missingExecutable(path: missingMCP))
        )

        // 既有 0644 文件应保留原权限、既有字段与空 mcpServers 容器。
        let cursorConfig = try #require(AssistantAgentIntegration.mcpConfigURL(for: .cursor, home: home))
        try FileManager.default.createDirectory(at: cursorConfig.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing: [String: Any] = [
            "theme": "dark",
            "mcpServers": [
                "other": ["command": "/usr/local/bin/other"]
            ]
        ]
        try JSONSerialization.data(withJSONObject: existing, options: [.prettyPrinted]).write(to: cursorConfig)
        #expect(chmod(cursorConfig.path, 0o644) == 0)

        if case .failure = AssistantAgentIntegration.installJSONMCP(for: .cursor, mcpPath: mcpPath, homeDirectory: home) {
            Issue.record("预期 Cursor MCP 安装成功")
        }

        var statBuf = stat()
        #expect(lstat(cursorConfig.path, &statBuf) == 0)
        #expect((statBuf.st_mode & 0o777) == 0o644)
        let afterText = try String(contentsOf: cursorConfig, encoding: .utf8)
        #expect(!afterText.contains("\\/"))
        let afterObj = try #require(JSONSerialization.jsonObject(with: Data(afterText.utf8)) as? [String: Any])
        #expect(afterObj["theme"] as? String == "dark")
        let afterServers = try #require(afterObj["mcpServers"] as? [String: Any])
        #expect((afterServers["other"] as? [String: Any])?["command"] as? String == "/usr/local/bin/other")
        #expect((afterServers["canopydeck"] as? [String: Any])?["command"] as? String == SafeSymlink.canonicalPath(mcpPath))
        #expect(
            AssistantAgentIntegration.snapshots(mcpPath: mcpPath, bundledSkillDir: nil, homeDirectory: home)
                .first { $0.id == .cursor }?.mcpStatus == .configured
        )

        // 自定义 args/env 字段视为冲突，拒绝静默删除。
        var customServers = afterServers
        customServers["canopydeck"] = ["command": mcpPath, "env": ["DEBUG": "1"]]
        var customObj = afterObj
        customObj["mcpServers"] = customServers
        try JSONSerialization.data(withJSONObject: customObj).write(to: cursorConfig)
        #expect(
            AssistantAgentIntegration.snapshots(mcpPath: mcpPath, bundledSkillDir: nil, homeDirectory: home)
                .first { $0.id == .cursor }?.mcpStatus == .conflict
        )
        #expect(
            AssistantAgentIntegration.uninstallJSONMCP(for: .cursor, mcpPath: mcpPath, homeDirectory: home)
                == .failure(.conflict(path: cursorConfig.path))
        )

        // 恢复默认条目并卸载，确认保留 sibling server。
        try JSONSerialization.data(withJSONObject: afterObj).write(to: cursorConfig)
        if case .failure = AssistantAgentIntegration.uninstallJSONMCP(for: .cursor, mcpPath: mcpPath, homeDirectory: home) {
            Issue.record("预期 Cursor MCP 卸载成功")
        }
        let removedObj = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: cursorConfig)) as? [String: Any])
        let removedServers = try #require(removedObj["mcpServers"] as? [String: Any])
        #expect(removedServers["canopydeck"] == nil)
        #expect((removedServers["other"] as? [String: Any])?["command"] as? String == "/usr/local/bin/other")

        // 不同可执行路径（foreignURL）视为冲突并拒绝安装/卸载覆盖；卸载拒绝相对路径与 AppTranslocation。
        let foreignPath = foreignURL.path
        if case .failure = AssistantAgentIntegration.installJSONMCP(for: .cursor, mcpPath: foreignPath, homeDirectory: home) {
            Issue.record("预期写入另一路径成功")
        }
        #expect(
            AssistantAgentIntegration.installJSONMCP(for: .cursor, mcpPath: mcpPath, homeDirectory: home)
                == .failure(.conflict(path: cursorConfig.path))
        )
        #expect(
            AssistantAgentIntegration.uninstallJSONMCP(for: .cursor, mcpPath: mcpPath, homeDirectory: home)
                == .failure(.conflict(path: cursorConfig.path))
        )
        #expect(
            AssistantAgentIntegration.uninstallJSONMCP(for: .cursor, mcpPath: "./CanopyMCP", homeDirectory: home)
                == .failure(.missingExecutable(path: "./CanopyMCP"))
        )
        let translocatedMCP = "/private/var/folders/xx/AppTranslocation/XYZ/d/CanopyDeck.app/Contents/MacOS/CanopyMCP"
        #expect(
            AssistantAgentIntegration.uninstallJSONMCP(for: .cursor, mcpPath: translocatedMCP, homeDirectory: home)
                == .failure(.appTranslocated)
        )

        // 全新创建配置文件时权限必须为 0600；mcpServers 非对象时卸载必须返回 invalidJSONConfig。
        let geminiConfig = try #require(AssistantAgentIntegration.mcpConfigURL(for: .gemini, home: home))
        if case .failure = AssistantAgentIntegration.installJSONMCP(for: .gemini, mcpPath: mcpPath, homeDirectory: home) {
            Issue.record("预期新建 Gemini MCP 配置成功")
        }
        var geminiStat = stat()
        #expect(lstat(geminiConfig.path, &geminiStat) == 0)
        #expect((geminiStat.st_mode & 0o777) == 0o600)
        try FileManager.default.removeItem(at: geminiConfig)

        // 软链配置文件（如 dotfiles）应识别为 symlinkedConfig 且拒绝覆盖。
        let dotfileTarget = temp.appendingPathComponent("dotfiles/gemini-settings.json")
        try FileManager.default.createDirectory(at: dotfileTarget.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "{}".write(to: dotfileTarget, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: geminiConfig.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(symlink(dotfileTarget.path, geminiConfig.path) == 0)
        #expect(
            AssistantAgentIntegration.snapshots(mcpPath: mcpPath, bundledSkillDir: nil, homeDirectory: home)
                .first { $0.id == .gemini }?.mcpStatus == .symlinkedConfig
        )
        #expect(
            AssistantAgentIntegration.installJSONMCP(for: .gemini, mcpPath: mcpPath, homeDirectory: home)
                == .failure(.symlinkedConfig(path: geminiConfig.path))
        )

        // 损坏 JSON 与非对象 mcpServers 均应识别为 invalidConfig 且拒绝覆盖/静默成功。
        try FileManager.default.removeItem(at: geminiConfig)
        try "{not-valid-json".write(to: geminiConfig, atomically: true, encoding: .utf8)
        #expect(
            AssistantAgentIntegration.snapshots(mcpPath: mcpPath, bundledSkillDir: nil, homeDirectory: home)
                .first { $0.id == .gemini }?.mcpStatus == .invalidConfig
        )
        #expect(
            AssistantAgentIntegration.installJSONMCP(for: .gemini, mcpPath: mcpPath, homeDirectory: home)
                == .failure(.invalidJSONConfig(path: geminiConfig.path))
        )
        #expect((try String(contentsOf: geminiConfig, encoding: .utf8)) == "{not-valid-json")

        try "{\"mcpServers\":[]}".write(to: geminiConfig, atomically: true, encoding: .utf8)
        #expect(
            AssistantAgentIntegration.uninstallJSONMCP(for: .gemini, mcpPath: mcpPath, homeDirectory: home)
                == .failure(.invalidJSONConfig(path: geminiConfig.path))
        )

        // 官方命令与 TOML 片段正确转义引号、反斜杠、换行/控制字符，含 NUL 时拒绝生成命令；实测 dash / ksh / bash / zsh 零注入且无贪婪 hex 损坏。
        let tricky = "/Applications/O'Brien \"Lab\"\\MCP"
        #expect(
            AssistantAgentIntegration.mcpAddCommand(for: .claude, mcpPath: tricky)
                == "claude mcp add --scope user canopydeck -- '/Applications/O'\\''Brien \"Lab\"\\MCP'"
        )
        #expect(
            AssistantAgentIntegration.codexTOMLSnippet(mcpPath: tricky)
                == "[mcp_servers.canopydeck]\ncommand = \"/Applications/O'Brien \\\"Lab\\\"\\\\MCP\""
        )
        #expect(AssistantAgentIntegration.mcpAddCommand(for: .codex, mcpPath: "/tmp/a\u{00}b") == nil)

        let injected = "/tmp/a\nab';echo PWNED;#\u{1B}/CanopyMCP"
        let toml = AssistantAgentIntegration.codexTOMLSnippet(mcpPath: injected)
        #expect(!toml.contains("\nab';echo PWNED"))
        #expect(toml.contains("\\nab';echo PWNED;#\\u001B/CanopyMCP"))
        let cmdWithCtrl = try #require(AssistantAgentIntegration.mcpAddCommand(for: .codex, mcpPath: injected))
        #expect(!cmdWithCtrl.contains("\n"))
        #expect(cmdWithCtrl.contains("$'\\012'"))
        #expect(cmdWithCtrl.contains("'\\''"))
        #expect(!cmdWithCtrl.contains("$'\\'"))

        let argPart = String(cmdWithCtrl.dropFirst("codex mcp add canopydeck -- ".count))
        let dashProc = Process()
        dashProc.executableURL = URL(fileURLWithPath: "/bin/dash")
        dashProc.arguments = ["-c", "printf '%s' \(argPart)"]
        let dashOut = Pipe()
        dashProc.standardOutput = dashOut
        try dashProc.run()
        dashProc.waitUntilExit()
        let dashText = String(decoding: dashOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(dashProc.terminationStatus == 0)
        #expect(dashText == "/tmp/a$\\012ab';echo PWNED;#$\\033/CanopyMCP")

        for shell in ["/bin/bash", "/bin/zsh", "/bin/ksh"] where FileManager.default.isExecutableFile(atPath: shell) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: shell)
            proc.arguments = ["-c", "printf '%s' \(argPart)"]
            let out = Pipe()
            proc.standardOutput = out
            try proc.run()
            proc.waitUntilExit()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(proc.terminationStatus == 0)
            #expect(text == injected)
        }
    }
}
