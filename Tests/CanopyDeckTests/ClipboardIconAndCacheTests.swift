import AppKit
@testable import CanopyDeckKit
@testable import ClipboardCore
import Foundation
import Testing

@Suite("剪贴板文件图标退避状态机与列表图片缓存测试")
struct ClipboardIconAndCacheTests {
    @Test("缺失文件图标在途去重，失败退避 60 秒后才允许重试")
    func testFileIconDedupeAndBackoff() {
        var gate = FileIconDispatchGate(missingRetryInterval: 60)
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        let token1 = gate.beginAttempt(id: "file-a", now: base)
        #expect(token1 != nil)
        #expect(gate.inFlightCount == 1)
        #expect(gate.beginAttempt(id: "file-a", now: base.addingTimeInterval(1)) == nil)

        gate.finishAttempt(id: "file-a", token: token1!, outcome: .missingOrFailed, now: base)
        #expect(gate.inFlightCount == 0)
        #expect(gate.missingRetryCount == 1)
        #expect(gate.beginAttempt(id: "file-a", now: base.addingTimeInterval(59.9)) == nil)

        let token2 = gate.beginAttempt(id: "file-a", now: base.addingTimeInterval(60))
        #expect(token2 != nil)
        gate.finishAttempt(id: "file-a", token: token2!, outcome: .created, now: base.addingTimeInterval(60))
        #expect(gate.inFlightCount == 0)
        #expect(gate.missingRetryCount == 0)
    }

    @Test("记录在途期间被删除时，旧任务失败收尾不得回写僵尸退避键")
    func testDeleteRaceDoesNotLeaveZombieRetryEntry() {
        var gate = FileIconDispatchGate(missingRetryInterval: 60)
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        let staleToken = gate.beginAttempt(id: "file-deleted", now: base)
        #expect(staleToken != nil)

        gate.invalidate(ids: ["file-deleted"])
        #expect(gate.isCurrent(id: "file-deleted", token: staleToken!) == false)

        gate.finishAttempt(id: "file-deleted", token: staleToken!, outcome: .missingOrFailed, now: base.addingTimeInterval(1))
        #expect(gate.inFlightCount == 0)
        #expect(gate.missingRetryCount == 0)
    }

    @Test("记录重拷贝撤销旧在途代数后可立即重试，旧任务失败不得覆盖新任务退避状态")
    func testRecopySupersedesStaleAttemptWithoutBackoff() {
        var gate = FileIconDispatchGate(missingRetryInterval: 60)
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        let oldToken = gate.beginAttempt(id: "file-recopied", now: base)
        #expect(oldToken != nil)

        gate.invalidate(id: "file-recopied")
        let newToken = gate.beginAttempt(id: "file-recopied", now: base.addingTimeInterval(1))
        #expect(newToken != nil)
        #expect(newToken != oldToken)
        #expect(gate.isCurrent(id: "file-recopied", token: oldToken!) == false)
        #expect(gate.isCurrent(id: "file-recopied", token: newToken!) == true)

        gate.finishAttempt(id: "file-recopied", token: oldToken!, outcome: .missingOrFailed, now: base.addingTimeInterval(2))
        #expect(gate.isCurrent(id: "file-recopied", token: newToken!) == true)
        #expect(gate.missingRetryCount == 0)

        gate.finishAttempt(id: "file-recopied", token: newToken!, outcome: .created, now: base.addingTimeInterval(3))
        #expect(gate.inFlightCount == 0)
        #expect(gate.missingRetryCount == 0)
    }

    @MainActor
    @Test("ResultImageCache 支持命中复用、变更失效、损坏负缓存与符号链接拒绝")
    func testResultImageCacheLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("canopy-image-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let imageURL = dir.appendingPathComponent("thumb.png")
        let corruptURL = dir.appendingPathComponent("corrupt.png")
        let symlinkURL = dir.appendingPathComponent("link.png")
        try Data("v1".utf8).write(to: imageURL)
        try Data("bad".utf8).write(to: corruptURL)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: imageURL)

        var loadCalls: [String] = []
        let imageV1 = NSImage(size: NSSize(width: 16, height: 16))
        let imageV2 = NSImage(size: NSSize(width: 32, height: 32))
        var currentImage = imageV1

        let cache = ResultImageCache(maxCount: 16, maxCostBytes: 4 * 1024 * 1024) { path in
            loadCalls.append(path)
            if path == corruptURL.path { return nil }
            return currentImage
        }

        // 命中复用
        let first = cache.image(at: imageURL.path)
        let second = cache.image(at: imageURL.path)
        #expect(first === imageV1)
        #expect(second === imageV1)
        #expect(loadCalls.count == 1)

        // 覆写文件（不同 size + mtime）后缓存失效
        currentImage = imageV2
        try Data("v2-longer".utf8).write(to: imageURL)
        let third = cache.image(at: imageURL.path)
        #expect(third === imageV2)
        #expect(loadCalls.count == 2)

        // 损坏文件负缓存，避免重复磁盘读取；更新文件后自动重试
        #expect(cache.image(at: corruptURL.path) == nil)
        #expect(cache.image(at: corruptURL.path) == nil)
        #expect(loadCalls.filter { $0 == corruptURL.path }.count == 1)

        try Data("bad-v2".utf8).write(to: corruptURL)
        #expect(cache.image(at: corruptURL.path) == nil)
        #expect(loadCalls.filter { $0 == corruptURL.path }.count == 2)

        // 拒绝符号链接，不触发 loader
        let beforeSymlinkCount = loadCalls.count
        #expect(cache.image(at: symlinkURL.path) == nil)
        #expect(loadCalls.count == beforeSymlinkCount)
    }
}
