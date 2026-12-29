import CanopyToolWire
import Darwin
import Foundation
import Testing

@Suite("SafeFileStore 与 CanopySupportPaths 安全存储底座")
struct SafeFileStoreTests {
    private func makeTempRoot(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SafeFileStoreTests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func posixPermissions(at url: URL) throws -> mode_t {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return info.st_mode & 0o777
    }

    @Test("ensureDirectory 创建嵌套目录为 0700 并收紧既有宽松目录")
    func ensureDirectorySetsMode0700() throws {
        let root = try makeTempRoot("dir-mode")
        defer { try? FileManager.default.removeItem(at: root) }

        let nested = root.appendingPathComponent("level1/level2", isDirectory: true)
        try SafeFileStore.ensureDirectory(nested)
        #expect(try posixPermissions(at: root.appendingPathComponent("level1")) == SafeFileStore.DIR_MODE)
        #expect(try posixPermissions(at: nested) == SafeFileStore.DIR_MODE)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: nested.path)
        try SafeFileStore.ensureDirectory(nested)
        #expect(try posixPermissions(at: nested) == SafeFileStore.DIR_MODE)
    }

    @Test("ensureDirectory 与 setExcludedFromBackup 正确设置和清除备份排除标记")
    func backupExclusionRoundTrip() throws {
        let root = try makeTempRoot("backup")
        defer { try? FileManager.default.removeItem(at: root) }

        let logsDir = root.appendingPathComponent("logs", isDirectory: true)
        try SafeFileStore.ensureDirectory(logsDir, excludeFromBackup: true)
        let excludedValues = try logsDir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(excludedValues.isExcludedFromBackup == true)

        try SafeFileStore.setExcludedFromBackup(logsDir, excluded: false)
        let freshLogsDir = URL(fileURLWithPath: logsDir.path, isDirectory: true)
        let clearedValues = try freshLogsDir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(clearedValues.isExcludedFromBackup == false)
    }

    @Test("ensureDirectory 拒绝符号链接及普通文件")
    func ensureDirectoryRejectsSymlinkAndFile() throws {
        let root = try makeTempRoot("dir-symlink")
        defer { try? FileManager.default.removeItem(at: root) }

        let realDir = root.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        let linkDir = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: realDir)

        let expectedLinkPath: String
        if linkDir.path.hasPrefix("/var/") || linkDir.path.hasPrefix("/tmp/") || linkDir.path.hasPrefix("/etc/") {
            expectedLinkPath = "/private" + linkDir.path
        } else {
            expectedLinkPath = linkDir.path
        }
        #expect(throws: SafeFileStoreError.symlinkDetected(path: expectedLinkPath)) {
            try SafeFileStore.ensureDirectory(linkDir)
        }
        let childUnderLink = linkDir.appendingPathComponent("sub", isDirectory: true)
        #expect(throws: SafeFileStoreError.self) {
            try SafeFileStore.ensureDirectory(childUnderLink)
        }
        #expect(!FileManager.default.fileExists(atPath: realDir.appendingPathComponent("sub").path))

        let regularFile = root.appendingPathComponent("plain.txt")
        try Data("x".utf8).write(to: regularFile)
        #expect(throws: SafeFileStoreError.self) {
            try SafeFileStore.ensureDirectory(regularFile)
        }
    }

    @Test("tightenPermissions 收紧自有目录和文件并跳过符号链接")
    func tightenPermissionsRespectsRecursionAndSymlinks() throws {
        let root = try makeTempRoot("tighten")
        defer { try? FileManager.default.removeItem(at: root) }

        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let outsideFile = outside.appendingPathComponent("secret.txt")
        try Data("keep".utf8).write(to: outsideFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: outsideFile.path)

        let target = root.appendingPathComponent("target", isDirectory: true)
        let sub = target.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sub.path)

        let topFile = target.appendingPathComponent("top.json")
        let nestedFile = sub.appendingPathComponent("nested.json")
        try Data("{}".utf8).write(to: topFile)
        try Data("{}".utf8).write(to: nestedFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: topFile.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nestedFile.path)

        let linkFile = target.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: linkFile, withDestinationURL: outsideFile)

        SafeFileStore.tightenPermissions(directory: target, filesRecursive: false)
        #expect(try posixPermissions(at: target) == SafeFileStore.DIR_MODE)
        #expect(try posixPermissions(at: sub) == SafeFileStore.DIR_MODE)
        #expect(try posixPermissions(at: topFile) == SafeFileStore.FILE_MODE)
        #expect(try posixPermissions(at: nestedFile) == 0o644)
        #expect(try posixPermissions(at: outsideFile) == 0o644)

        SafeFileStore.tightenPermissions(directory: target, filesRecursive: true)
        #expect(try posixPermissions(at: nestedFile) == SafeFileStore.FILE_MODE)
        #expect(try posixPermissions(at: outsideFile) == 0o644)
    }

    @Test("writeAtomic 写入 0600 文件、原子覆盖并拒绝符号链接与缺失父目录")
    func writeAtomicBehavior() throws {
        let root = try makeTempRoot("atomic")
        defer { try? FileManager.default.removeItem(at: root) }

        let dir = root.appendingPathComponent("store", isDirectory: true)
        try SafeFileStore.ensureDirectory(dir)
        let target = dir.appendingPathComponent("state.json")

        try SafeFileStore.writeAtomic(Data("first".utf8), to: target)
        #expect(try posixPermissions(at: target) == SafeFileStore.FILE_MODE)
        #expect(try Data(contentsOf: target) == Data("first".utf8))

        try SafeFileStore.writeAtomic(Data("second".utf8), to: target)
        #expect(try posixPermissions(at: target) == SafeFileStore.FILE_MODE)
        #expect(try Data(contentsOf: target) == Data("second".utf8))

        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(entries == ["state.json"])

        let outsideFile = root.appendingPathComponent("outside.txt")
        try Data("orig".utf8).write(to: outsideFile)
        let linkTarget = dir.appendingPathComponent("evil.json")
        try FileManager.default.createSymbolicLink(at: linkTarget, withDestinationURL: outsideFile)
        #expect(throws: SafeFileStoreError.self) {
            try SafeFileStore.writeAtomic(Data("pwn".utf8), to: linkTarget)
        }
        #expect(try Data(contentsOf: outsideFile) == Data("orig".utf8))

        let linkParent = root.appendingPathComponent("link-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkParent, withDestinationURL: dir)
        #expect(throws: SafeFileStoreError.self) {
            try SafeFileStore.writeAtomic(Data("bad".utf8), to: linkParent.appendingPathComponent("x.json"))
        }

        let missingParent = root.appendingPathComponent("missing/state.json")
        #expect(throws: SafeFileStoreError.self) {
            try SafeFileStore.writeAtomic(Data("x".utf8), to: missingParent)
        }
    }

    @Test("readRegularFileData 执行字节上限检查并拒绝符号链接与目录")
    func readRegularFileDataBoundedAndSafe() throws {
        let root = try makeTempRoot("read")
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("data.bin")
        let payload = Data("hello world".utf8)
        try payload.write(to: file)

        #expect(SafeFileStore.readRegularFileData(at: file.path, maxBytes: payload.count) == payload)
        #expect(SafeFileStore.readRegularFileData(at: file.path, maxBytes: payload.count - 1) == nil)
        #expect(SafeFileStore.readRegularFileData(at: root.path, maxBytes: 1024) == nil)

        let link = root.appendingPathComponent("data-link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(SafeFileStore.readRegularFileData(at: link.path, maxBytes: 1024) == nil)

        let missing = root.appendingPathComponent("missing.bin")
        #expect(SafeFileStore.readRegularFile(at: missing.path, maxBytes: 1024) == .failure(.notFound))
        #expect(SafeFileStore.readRegularFile(at: file.path, maxBytes: payload.count - 1) == .failure(.tooLarge(actualBytes: payload.count, maxBytes: payload.count - 1)))
        #expect(SafeFileStore.readRegularFile(at: link.path, maxBytes: 1024) == .failure(.symlinkOrNotRegular))
        #expect(SafeFileStore.readRegularFile(at: root.path, maxBytes: 1024) == .failure(.symlinkOrNotRegular))
        #expect(SafeFileStore.isRegularFileNoFollow(at: file.path) == true)
        #expect(SafeFileStore.isRegularFileNoFollow(at: link.path) == false)
        #expect(SafeFileStore.isRegularFileNoFollow(at: root.path) == false)
    }

    @Test("quarantineCorruptFile 在未来时间戳与非法日期共存时仍保留新建备份")
    func quarantineCorruptFileProtectsNewBackupOnClockRollback() throws {
        let root = try makeTempRoot("quarantine-rollback")
        defer { try? FileManager.default.removeItem(at: root) }
        try SafeFileStore.ensureDirectory(root)

        let stateURL = root.appendingPathComponent("state.json")
        let futureNames = [
            "state.json.corrupt-20991231-235957",
            "state.json.corrupt-20991231-235958",
            "state.json.corrupt-20991231-235959"
        ]
        for name in futureNames {
            try Data(name.utf8).write(to: root.appendingPathComponent(name))
        }
        let invalidDateName = "state.json.corrupt-99999999-999999"
        try Data("invalid".utf8).write(to: root.appendingPathComponent(invalidDateName))
        let extremeFutureName = "state.json.corrupt-99991231-235959"
        try Data("extreme".utf8).write(to: root.appendingPathComponent(extremeFutureName))

        try Data("fresh-corrupt".utf8).write(to: stateURL)
        let backup = try #require(SafeFileStore.quarantineCorruptFile(at: stateURL, maxBackups: SafeFileStore.MAX_CORRUPT_BACKUPS))

        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(try String(contentsOf: backup, encoding: .utf8) == "fresh-corrupt")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("state.json.corrupt-20991231-235957").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("state.json.corrupt-20991231-235958").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("state.json.corrupt-20991231-235959").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(invalidDateName).path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(extremeFutureName).path))
        #expect(SafeFileStore.parseCorruptBackupName(invalidDateName, prefix: "state.json.corrupt-") == nil)
    }

    @Test("quarantineCorruptFile 遇到 Int.max 序号备份时不溢出崩溃")
    func quarantineCorruptFileHandlesIntMaxSuffix() throws {
        let root = try makeTempRoot("quarantine-intmax")
        defer { try? FileManager.default.removeItem(at: root) }
        try SafeFileStore.ensureDirectory(root)

        let stateURL = root.appendingPathComponent("state.json")
        let timestamp = SafeFileStore.formatUTCTimestamp(Date())
        let intMaxName = "state.json.corrupt-\(timestamp)-9223372036854775807"
        try Data("intmax".utf8).write(to: root.appendingPathComponent(intMaxName))
        #expect(SafeFileStore.parseCorruptBackupName(intMaxName, prefix: "state.json.corrupt-") == nil)

        try Data("fresh".utf8).write(to: stateURL)
        let backup = try #require(SafeFileStore.quarantineCorruptFile(at: stateURL))
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(try String(contentsOf: backup, encoding: .utf8) == "fresh")
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(intMaxName).path))
    }

    @Test("quarantineCorruptFile 不覆盖旧备份且最多保留最近 3 份")
    func quarantineCorruptFileKeepsLatestThree() throws {
        let root = try makeTempRoot("quarantine")
        defer { try? FileManager.default.removeItem(at: root) }
        try SafeFileStore.ensureDirectory(root)

        let stateURL = root.appendingPathComponent("state.json")
        #expect(SafeFileStore.quarantineCorruptFile(at: stateURL) == nil)

        let unrelated = root.appendingPathComponent("state.json.corrupt-notes.txt")
        try Data("keep".utf8).write(to: unrelated)

        let symlinkTarget = root.appendingPathComponent("real.txt")
        try Data("real".utf8).write(to: symlinkTarget)
        let linkURL = root.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: symlinkTarget)
        #expect(SafeFileStore.quarantineCorruptFile(at: linkURL) == nil)

        var createdBackups: [(url: URL, content: String)] = []
        for idx in 1...5 {
            let content = "corrupt-\(idx)"
            try Data(content.utf8).write(to: stateURL)
            let backup = try #require(SafeFileStore.quarantineCorruptFile(at: stateURL, maxBackups: SafeFileStore.MAX_CORRUPT_BACKUPS))
            #expect(!FileManager.default.fileExists(atPath: stateURL.path))
            #expect(backup.lastPathComponent.hasPrefix("state.json.corrupt-"))
            #expect(try posixPermissions(at: backup) == SafeFileStore.FILE_MODE)
            createdBackups.append((backup, content))
        }

        let uniqueBackupNames = Set(createdBackups.map(\.url.lastPathComponent))
        #expect(uniqueBackupNames.count == 5)

        let remainingNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("state.json.corrupt-") && $0 != unrelated.lastPathComponent }
        #expect(remainingNames.count == SafeFileStore.MAX_CORRUPT_BACKUPS)
        #expect(FileManager.default.fileExists(atPath: unrelated.path))

        let survivingContents = try remainingNames.map {
            try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8)
        }
        #expect(Set(survivingContents) == Set(["corrupt-3", "corrupt-4", "corrupt-5"]))
    }

    @Test("CanopySupportPaths 暴露统一子目录并安全规范化插件 ID")
    func supportPathsContract() throws {
        let root = CanopySupportPaths.root()
        #expect(CanopySupportPaths.servicesDirectory() == root.appendingPathComponent("Services", isDirectory: true))
        #expect(CanopySupportPaths.servicesLogsDirectory() == root.appendingPathComponent("Services/logs", isDirectory: true))
        #expect(CanopySupportPaths.clipboardDirectory() == root.appendingPathComponent("Clipboard", isDirectory: true))
        #expect(CanopySupportPaths.clipboardImagesDirectory() == root.appendingPathComponent("Clipboard/Images", isDirectory: true))
        #expect(CanopySupportPaths.clipboardCacheDirectory() == root.appendingPathComponent("Clipboard/cache", isDirectory: true))
        #expect(CanopySupportPaths.shelfDirectory() == root.appendingPathComponent("Shelf", isDirectory: true))
        #expect(CanopySupportPaths.shelfTemporaryDirectory() == root.appendingPathComponent("Shelf/Temporary", isDirectory: true))
        #expect(try CanopySupportPaths.pluginDataDirectory(id: "com.example.demo") == root.appendingPathComponent("Plugins/com.example.demo", isDirectory: true))

        let colonDir = try CanopySupportPaths.pluginDataDirectory(id: "a:b")
        let atDir = try CanopySupportPaths.pluginDataDirectory(id: "a@b")
        #expect(colonDir.lastPathComponent.hasPrefix("a_b-"))
        #expect(atDir.lastPathComponent.hasPrefix("a_b-"))
        #expect(colonDir != atDir)

        let longDir = try CanopySupportPaths.pluginDataDirectory(id: String(repeating: "x", count: 200))
        #expect(longDir.lastPathComponent.utf8.count == 129)

        #expect(throws: SafeFileStoreError.self) {
            try CanopySupportPaths.pluginDataDirectory(id: "")
        }
        #expect(throws: SafeFileStoreError.self) {
            try CanopySupportPaths.pluginDataDirectory(id: "   ")
        }
        #expect(throws: SafeFileStoreError.self) {
            try CanopySupportPaths.pluginDataDirectory(id: "..")
        }
        #expect(throws: SafeFileStoreError.self) {
            try CanopySupportPaths.pluginDataDirectory(id: "../secret")
        }
        #expect(throws: SafeFileStoreError.self) {
            try CanopySupportPaths.pluginDataDirectory(id: "a\\b")
        }
    }
}
