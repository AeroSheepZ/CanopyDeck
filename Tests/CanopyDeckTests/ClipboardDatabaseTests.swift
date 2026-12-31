import ClipboardCore
import Darwin
import Foundation
import SQLite3
import Testing

@Suite("ClipboardCore SQLite3 集成测试")
struct ClipboardDatabaseTests {
    private func makeTempRoot(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardDBTests-\(name)-\(UUID().uuidString)", isDirectory: true)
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

    private func corruptBackupNames(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".corrupt-") }
    }

    private func execRawSQL(_ sql: String, on db: OpaquePointer) throws {
        var errorPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errorPtr)
        if rc != SQLITE_OK {
            let message = errorPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errorPtr { sqlite3_free(errorPtr) }
            throw NSError(domain: "SQLiteRawTest", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    @Test("history.json 无损迁移：容错坏行、撞 id 重生、保留 legacy_retention 与生成 .migrated")
    func legacyHistoryMigration() throws {
        let root = try makeTempRoot("migration")
        defer { try? FileManager.default.removeItem(at: root) }

        let imagesDir = root.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        let imageURL = imagesDir.appendingPathComponent("pic.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imageURL)

        let baseTime = Date(timeIntervalSinceReferenceDate: 700_000_000).timeIntervalSinceReferenceDate
        let entries: [[String: Any]] = [
            [
                "id": "dup-id",
                "kind": "text",
                "title": "第一条文本",
                "body": "hello world",
                "filePaths": [],
                "pinned": false,
                "createdAt": baseTime + 1,
                "contentKey": "text:k1"
            ],
            [
                "id": "dup-id",
                "kind": "text",
                "title": "撞 ID 第二条",
                "body": "second body",
                "filePaths": [],
                "pinned": true,
                "pinnedAt": baseTime + 2,
                "createdAt": baseTime + 2,
                "contentKey": "text:k2"
            ],
            [
                "id": "img-1",
                "kind": "image",
                "title": "图片 10×10",
                "body": "",
                "imageFile": imageURL.path,
                "filePaths": [],
                "pinned": false,
                "createdAt": baseTime + 3,
                "contentKey": "image:k3"
            ],
            [
                "id": "file-1",
                "kind": "files",
                "title": "demo.txt",
                "body": "/Users/test/demo.txt",
                "imageFile": imagesDir.appendingPathComponent("file-1-icon.png").path,
                "filePaths": ["/Users/test/demo.txt"],
                "pinned": false,
                "createdAt": baseTime + 4,
                "contentKey": "files:k4"
            ],
            [
                "id": "broken-missing-key",
                "kind": "text",
                "title": "缺 contentKey",
                "body": "bad"
            ],
            [
                "id": "broken-unknown-kind",
                "kind": "mystery",
                "title": "未知类型",
                "contentKey": "mystery:k6"
            ]
        ]
        let payload: [String: Any] = ["entries": entries, "retention": "quarter"]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [])
        try jsonData.write(to: root.appendingPathComponent("history.json"))

        let db = ClipboardDatabase(directory: root)
        defer { db.close() }
        let openWarnings = try db.open()
        #expect(openWarnings.isEmpty)

        let report = db.migrateLegacyHistoryIfNeeded()
        #expect(report.migratedCount == 4)
        #expect(report.skippedCount == 2)
        #expect(report.regeneratedIDCount == 1)
        #expect(report.legacyRetention == "quarter")

        #expect(try db.readLegacyRetention() == "quarter")
        try db.clearLegacyRetention()
        #expect(try db.readLegacyRetention() == nil)

        #expect(!FileManager.default.fileExists(atPath: db.historyFileURL.path))
        #expect(FileManager.default.fileExists(atPath: db.migratedHistoryURL.path))
        #expect(try posixPermissions(at: db.databaseURL) == 0o600)
        let cacheValues = try db.cacheDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(cacheValues.isExcludedFromBackup == true)

        let counts = try db.counts()
        #expect(counts.total == 4)
        #expect(counts.pinned == 1)

        let imageRecord = try db.record(id: "img-1")
        #expect(imageRecord?.kind == .image)
        #expect(imageRecord?.imageName == "pic.png")

        let fileRecord = try db.record(id: "file-1")
        #expect(fileRecord?.kind == .file)
        #expect(fileRecord?.imageName == nil)
        #expect(fileRecord?.filePaths == ["/Users/test/demo.txt"])
    }

    @Test("FTS5 rank=1 校验：正常原地提升通过，强插幽灵行重开触发隔离重建")
    func fts5Rank1IntegrityAndGhostRowRecovery() throws {
        let root = try makeTempRoot("fts5-integrity")
        defer { try? FileManager.default.removeItem(at: root) }

        do {
            let db = ClipboardDatabase(directory: root)
            let warnings = try db.open()
            #expect(warnings.isEmpty)

            _ = try db.upsert(
                id: "t1",
                kind: .text,
                title: "里程碑记录",
                body: "中文与 Emoji 火箭 🚀 以及组合字符 cafe\u{0301}",
                filePaths: [],
                imageName: nil,
                contentKey: ClipClassification.textKey("里程碑-1"),
                createdAt: Date(timeIntervalSince1970: 1_000)
            )
            _ = try db.upsert(
                id: "t2",
                kind: .text,
                title: "第二条",
                body: "普通文本内容",
                filePaths: [],
                imageName: nil,
                contentKey: ClipClassification.textKey("second-2"),
                createdAt: Date(timeIntervalSince1970: 1_001)
            )
            let promoted = try db.promoteOnRestore(id: "t1", at: Date(timeIntervalSince1970: 1_002))
            #expect((promoted?.rowID ?? 0) > 2)
            db.close()
        }

        // 重开正常库不应误隔离，且 FTS5 仍能命中提升后的记录。
        do {
            let db = ClipboardDatabase(directory: root)
            let warnings = try db.open()
            #expect(warnings.isEmpty)
            let hits = try db.query(text: "里程碑", category: nil, limit: 20)
            #expect(hits.map(\.id) == ["t1"])
            db.close()
        }

        // 通过原生 sqlite3 强插幽灵行制造外部内容表失步（PRAGMA quick_check 仍返回 ok）。
        var rawHandle: OpaquePointer?
        #expect(sqlite3_open_v2(
            root.appendingPathComponent("clipboard.sqlite3").path,
            &rawHandle,
            SQLITE_OPEN_READWRITE,
            nil
        ) == SQLITE_OK)
        let rawDB = try #require(rawHandle)
        try execRawSQL("INSERT INTO items_fts(rowid, title, body) VALUES (99, 'ghost', 'phantom');", on: rawDB)

        var checkStmt: OpaquePointer?
        #expect(sqlite3_prepare_v2(rawDB, "PRAGMA quick_check;", -1, &checkStmt, nil) == SQLITE_OK)
        #expect(sqlite3_step(checkStmt) == SQLITE_ROW)
        let quickCheckPtr = try #require(sqlite3_column_text(checkStmt, 0))
        let quickCheckText = String(cString: quickCheckPtr)
        sqlite3_finalize(checkStmt)
        #expect(quickCheckText == "ok")
        sqlite3_close_v2(rawDB)

        // rank=1 完整性校验必须抓出失步、生成 .corrupt-* 备份并重建健康空库。
        let recovered = ClipboardDatabase(directory: root)
        defer { recovered.close() }
        let warnings = try recovered.open()
        #expect(!warnings.isEmpty)
        #expect(try !corruptBackupNames(in: root).isEmpty)
        #expect(try recovered.counts().total == 0)
    }

    @Test("SQLITE_BUSY 不误判损坏：绝不隔离或清空正常数据库")
    func busyDatabaseDoesNotQuarantine() throws {
        let root = try makeTempRoot("sqlite-busy")
        defer { try? FileManager.default.removeItem(at: root) }

        let dbPath = root.appendingPathComponent("clipboard.sqlite3").path
        do {
            let db = ClipboardDatabase(directory: root)
            _ = try db.open()
            _ = try db.upsert(
                id: "keep-1",
                kind: .text,
                title: "珍贵记录",
                body: "precious record",
                filePaths: [],
                imageName: nil,
                contentKey: ClipClassification.textKey("precious record"),
                createdAt: Date()
            )
            db.close()
        }

        // 另一条独立连接以 WAL 排他锁模式持有写锁，迫使新连接触发 SQLITE_BUSY。
        var lockerHandle: OpaquePointer?
        #expect(sqlite3_open_v2(dbPath, &lockerHandle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        let locker = try #require(lockerHandle)
        try execRawSQL("PRAGMA locking_mode = EXCLUSIVE;", on: locker)
        try execRawSQL("BEGIN EXCLUSIVE;", on: locker)
        try execRawSQL("UPDATE items SET title = 'locked' WHERE id = 'keep-1';", on: locker)

        let contender = ClipboardDatabase(directory: root, busyTimeoutMS: 100)
        var caughtBusy = false
        do {
            _ = try contender.open()
            contender.close()
        } catch ClipboardDatabaseError.sqliteFailure(_, let code, _) {
            caughtBusy = (code & 0xFF) == SQLITE_BUSY
        }

        try execRawSQL("ROLLBACK;", on: locker)
        try execRawSQL("PRAGMA locking_mode = NORMAL;", on: locker)
        sqlite3_close_v2(locker)

        #expect(caughtBusy)
        #expect(try corruptBackupNames(in: root).isEmpty)

        // 释放锁后原数据必须完好无损。
        let reopened = ClipboardDatabase(directory: root)
        defer { reopened.close() }
        let warnings = try reopened.open()
        #expect(warnings.isEmpty)
        #expect(try reopened.record(id: "keep-1")?.body == "precious record")
    }

    @Test("双分支查询、短词跨窗、置顶保序、淘汰返删与缓存命名无碰撞")
    func dualBranchSearchPinPromotionAndAssetNames() throws {
        let root = try makeTempRoot("dual-branch")
        defer { try? FileManager.default.removeItem(at: root) }

        let db = ClipboardDatabase(directory: root)
        defer { db.close() }
        _ = try db.open()

        let imagesDir = db.imagesDirectory
        try Data([1, 2, 3]).write(to: imagesDir.appendingPathComponent("old.png"))
        try Data([4, 5, 6]).write(to: imagesDir.appendingPathComponent("pinned.png"))

        // 最老的记录放在 1,050 条内存窗口之外：包含短词、链接、色值与图片。
        _ = try db.upsert(
            id: "old-short",
            kind: .text,
            title: "早报",
            body: "早报摘要 里程碑alpha\"beta:1",
            filePaths: [],
            imageName: nil,
            contentKey: ClipClassification.textKey("old-short"),
            createdAt: Date(timeIntervalSince1970: 10)
        )
        _ = try db.upsert(
            id: "old-link",
            kind: .text,
            title: "https://example.com/old",
            body: "https://example.com/old",
            filePaths: [],
            imageName: nil,
            contentKey: ClipClassification.textKey("old-link"),
            createdAt: Date(timeIntervalSince1970: 11)
        )
        _ = try db.upsert(
            id: "old-color",
            kind: .text,
            title: "#ff3366",
            body: "#ff3366",
            filePaths: [],
            imageName: nil,
            contentKey: ClipClassification.textKey("#ff3366"),
            createdAt: Date(timeIntervalSince1970: 12)
        )
        _ = try db.upsert(
            id: "old-img",
            kind: .image,
            title: "旧图",
            body: "",
            filePaths: [],
            imageName: "old.png",
            contentKey: ClipClassification.imageKey(Data([1, 2, 3])),
            createdAt: Date(timeIntervalSince1970: 13)
        )

        // 插入并按顺序置顶 A -> B。
        _ = try db.upsert(
            id: "pin-a",
            kind: .image,
            title: "置顶A",
            body: "",
            filePaths: [],
            imageName: "pinned.png",
            contentKey: ClipClassification.imageKey(Data([4, 5, 6])),
            createdAt: Date(timeIntervalSince1970: 20)
        )
        _ = try db.upsert(
            id: "pin-b",
            kind: .text,
            title: "置顶B",
            body: "置顶文本内容",
            filePaths: [],
            imageName: nil,
            contentKey: ClipClassification.textKey("pin-b"),
            createdAt: Date(timeIntervalSince1970: 21)
        )
        guard case .pinned(let pinnedA) = try db.togglePin(id: "pin-a", at: Date(timeIntervalSince1970: 30)) else {
            Issue.record("pin-a 置顶失败")
            return
        }
        guard case .pinned = try db.togglePin(id: "pin-b", at: Date(timeIntervalSince1970: 31)) else {
            Issue.record("pin-b 置顶失败")
            return
        }

        // 再填充 1,050 条普通未置顶项，使最早 4 条跌出 1,000 条内存热窗口。
        for index in 0..<1_050 {
            let text = "普通条目-\(index)"
            _ = try db.upsert(
                id: "item-\(index)",
                kind: .text,
                title: text,
                body: text,
                filePaths: [],
                imageName: nil,
                contentKey: ClipClassification.textKey(text),
                createdAt: Date(timeIntervalSince1970: Double(100 + index))
            )
        }

        let visible = try db.publishSnapshot().visible
        #expect(visible.count == 2 + ClipboardDatabase.VISIBLE_WINDOW_LIMIT)
        #expect(visible.prefix(2).map(\.id) == ["pin-a", "pin-b"])

        // < 3 unicodeScalars 短词跨窗口命中。
        let shortHits = try db.query(text: "早报", category: nil, limit: 10)
        #expect(shortHits.contains(where: { $0.id == "old-short" }))

        // >= 3 中文与特殊标点 FTS5 查询。
        let ftsHits = try db.query(text: "alpha\"beta:1", category: nil, limit: 10)
        #expect(ftsHits.map(\.id) == ["old-short"])

        // 派生分类过滤跨窗口命中老链接、老颜色与老图片（置顶在前）。
        #expect(try db.query(text: "", category: .link, limit: 10).map(\.id) == ["old-link"])
        #expect(try db.query(text: "", category: .color, limit: 10).map(\.id) == ["old-color"])
        #expect(try db.query(text: "", category: .image, limit: 10).map(\.id) == ["pin-a", "old-img"])

        // 重复复制已置顶项 A 不改变 pinnedAt 与 rowID，也不打乱 [pin-a, pin-b] 顺序。
        let reupsertedA = try db.upsert(
            id: "new-ignored",
            kind: .image,
            title: "置顶A",
            body: "",
            filePaths: [],
            imageName: "pinned.png",
            contentKey: ClipClassification.imageKey(Data([4, 5, 6])),
            createdAt: Date(timeIntervalSince1970: 5_000)
        ).record
        #expect(reupsertedA.id == "pin-a")
        #expect(reupsertedA.pinnedAt == pinnedA.pinnedAt)
        #expect(reupsertedA.rowID == pinnedA.rowID)
        #expect(try db.publishSnapshot().visible.prefix(2).map(\.id) == ["pin-a", "pin-b"])

        // 取消置顶 A 应提升至未置顶最顶。
        guard case .unpinned(let unpinnedA) = try db.togglePin(id: "pin-a", at: Date(timeIntervalSince1970: 5_100)) else {
            Issue.record("pin-a 取消置顶失败")
            return
        }
        #expect(unpinnedA.pinnedAt == nil)
        let afterUnpin = try db.publishSnapshot().visible
        #expect(afterUnpin[0].id == "pin-b")
        #expect(afterUnpin[1].id == "pin-a")

        // 过期淘汰必须跳过置顶项 pin-b，并返回过期图片与色块缓存名。
        let swept = try db.expireUnpinned(olderThan: Date(timeIntervalSince1970: 50), maxUnpinned: 5_000)
        #expect(swept.removedCount == 4)
        #expect(swept.unreferencedImageNames == ["old.png"])
        #expect(swept.unreferencedColorSwatchNames == [ClipClassification.colorSwatchFileName(for: "#ff3366")])
        #expect(try db.record(id: "pin-b") != nil)

        // 缓存命名无双扩展名且区分同名不同格式原图。
        #expect(ClipClassification.thumbnailFileName(for: "foo.png") == "thumb-foo.png")
        #expect(ClipClassification.thumbnailFileName(for: "foo.jpg") == "thumb-foo-jpg.png")
        #expect(ClipClassification.thumbnailFileName(for: "foo.png") != ClipClassification.thumbnailFileName(for: "foo.jpg"))
        #expect(ClipClassification.colorSwatchFileName(for: "#ff3366") == "color-\(ClipClassification.digest(Data("#ff3366".utf8))).png")
    }

    @Test("publishSnapshot 的 mutationRevision 随每次真实变更单调递增")
    func publishSnapshotRevisionMonotonic() throws {
        let root = try makeTempRoot("revision")
        defer { try? FileManager.default.removeItem(at: root) }

        let db = ClipboardDatabase(directory: root)
        defer { db.close() }
        _ = try db.open()

        let rev0 = try db.publishSnapshot().revision
        _ = try db.upsert(
            id: "r1",
            kind: .text,
            title: "one",
            body: "one",
            filePaths: [],
            imageName: nil,
            contentKey: ClipClassification.textKey("one"),
            createdAt: Date(timeIntervalSince1970: 100)
        )
        let rev1 = try db.publishSnapshot().revision
        #expect(rev1 > rev0)

        _ = try db.promoteOnRestore(id: "r1", at: Date(timeIntervalSince1970: 101))
        let rev2 = try db.publishSnapshot().revision
        #expect(rev2 > rev1)

        _ = try db.togglePin(id: "r1", at: Date(timeIntervalSince1970: 102))
        let rev3 = try db.publishSnapshot().revision
        #expect(rev3 > rev2)

        _ = try db.upsert(
            id: "r2",
            kind: .text,
            title: "two",
            body: "two",
            filePaths: [],
            imageName: nil,
            contentKey: ClipClassification.textKey("two"),
            createdAt: Date(timeIntervalSince1970: 103)
        )
        let rev4 = try db.publishSnapshot().revision
        #expect(rev4 > rev3)

        _ = try db.delete(id: "r1")
        let rev5 = try db.publishSnapshot().revision
        #expect(rev5 > rev4)

        _ = try db.clearUnpinned()
        let rev6 = try db.publishSnapshot().revision
        #expect(rev6 > rev5)
    }

    @Test("setPin 幂等：重复 pin 不递增 revision，unpin/pin 精确落位")
    func testSetPinIdempotent() throws {
        let dir = try makeTempRoot("setpin")
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = ClipboardDatabase(directory: dir)
        _ = try db.open()
        defer { db.close() }

        _ = try db.upsert(
            id: "p1",
            kind: .text,
            title: "pin-me",
            body: "pin-me",
            filePaths: [],
            imageName: nil,
            contentKey: ClipClassification.textKey("pin-me"),
            createdAt: Date(timeIntervalSince1970: 200)
        )
        let rev0 = try db.publishSnapshot().revision
        let firstPinResult = try db.setPin(id: "p1", pinned: true, at: Date(timeIntervalSince1970: 201))
        guard case .pinned(let firstPin) = firstPinResult.outcome else {
            Issue.record("expected pinned")
            return
        }
        #expect(firstPin.pinned)
        #expect(firstPinResult.didChange)
        let rev1 = try db.publishSnapshot().revision
        #expect(rev1 > rev0)

        let secondPinResult = try db.setPin(id: "p1", pinned: true, at: Date(timeIntervalSince1970: 202))
        guard case .pinned(let secondPin) = secondPinResult.outcome else {
            Issue.record("expected idempotent pinned")
            return
        }
        #expect(secondPin.pinned)
        #expect(!secondPinResult.didChange)
        #expect(try db.publishSnapshot().revision == rev1)

        let unpinResult = try db.setPin(id: "p1", pinned: false, at: Date(timeIntervalSince1970: 203))
        guard case .unpinned(let unpinned) = unpinResult.outcome else {
            Issue.record("expected unpinned")
            return
        }
        #expect(!unpinned.pinned)
        #expect(unpinResult.didChange)
        let rev2 = try db.publishSnapshot().revision
        #expect(rev2 > rev1)

        let secondUnpinResult = try db.setPin(id: "p1", pinned: false, at: Date(timeIntervalSince1970: 204))
        guard case .unpinned = secondUnpinResult.outcome else {
            Issue.record("expected idempotent unpinned")
            return
        }
        #expect(!secondUnpinResult.didChange)
        #expect(try db.publishSnapshot().revision == rev2)

        let missingResult = try db.setPin(id: "missing", pinned: true, at: Date(timeIntervalSince1970: 205))
        guard case .notFound = missingResult.outcome else {
            Issue.record("expected notFound")
            return
        }
        #expect(!missingResult.didChange)
        #expect(try db.publishSnapshot().revision == rev2)

        // 达到 PIN_LIMIT 后再固定未固定项返回 limitReached 且 didChange == false；重复固定已固定项仍幂等成功。
        for i in 0..<ClipboardDatabase.PIN_LIMIT {
            let id = "cap-\(i)"
            _ = try db.upsert(
                id: id,
                kind: .text,
                title: id,
                body: id,
                filePaths: [],
                imageName: nil,
                contentKey: ClipClassification.textKey(id),
                createdAt: Date(timeIntervalSince1970: TimeInterval(300 + i))
            )
            guard case .pinned = try db.setPin(id: id, pinned: true, at: Date(timeIntervalSince1970: TimeInterval(400 + i))).outcome else {
                Issue.record("expected pin success for \(id)")
                return
            }
        }
        let revAtCap = try db.publishSnapshot().revision
        let cappedResult = try db.setPin(id: "p1", pinned: true, at: Date(timeIntervalSince1970: 999))
        guard case .limitReached = cappedResult.outcome else {
            Issue.record("expected limitReached")
            return
        }
        #expect(!cappedResult.didChange)
        #expect(try db.publishSnapshot().revision == revAtCap)

        let alreadyPinnedAtCap = try db.setPin(id: "cap-0", pinned: true, at: Date(timeIntervalSince1970: 1000))
        guard case .pinned = alreadyPinnedAtCap.outcome else {
            Issue.record("expected idempotent pinned when already pinned at PIN_LIMIT")
            return
        }
        #expect(!alreadyPinnedAtCap.didChange)
        #expect(try db.publishSnapshot().revision == revAtCap)
    }
}
