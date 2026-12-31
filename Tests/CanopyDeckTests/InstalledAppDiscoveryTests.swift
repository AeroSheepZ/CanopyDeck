import Darwin
import Foundation
import Testing
@testable import CanopyDeckKit

@Suite("InstalledAppDiscovery 动态应用探测测试")
struct InstalledAppDiscoveryTests {
    private func makeFakeApp(at appURL: URL, bundleID: String, withExecutable: Bool) throws {
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": appURL.deletingPathExtension().lastPathComponent,
            "CFBundleExecutable": "FakeBin"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
        if withExecutable {
            let binURL = macOSDir.appendingPathComponent("FakeBin")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binURL)
            #expect(chmod(binURL.path, 0o755) == 0)
        }
    }

    @Test("isValidBundleIdentifier 仅放行 ASCII 安全格式且拒绝 C1/Bidi/引号/连续点/斜杠")
    func testBundleIdentifierValidation() {
        #expect(InstalledAppDiscovery.isValidBundleIdentifier("com.apple.Terminal"))
        #expect(InstalledAppDiscovery.isValidBundleIdentifier("dev.warp.Warp-Stable"))
        #expect(InstalledAppDiscovery.isValidBundleIdentifier("com.example.my_app"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier(""))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier(".com.example"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example."))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com..example"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example bad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example/bad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example\\bad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example\"bad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example\nbad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example\u{0085}bad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example\u{202E}bad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier("com.example\u{00}bad"))
        #expect(!InstalledAppDiscovery.isValidBundleIdentifier(String(repeating: "a", count: 257)))

        #expect(InstalledAppDiscovery.isValidSelectionToken("/Applications/Custom App.app"))
        #expect(InstalledAppDiscovery.isValidSelectionToken("/Applications/抖音开发者工具.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/NotAnApp"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Bad\n.app"))
        // C1 控制字符与 Unicode 行/段分隔符
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Bad\u{0085}.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Bad\u{2028}.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Bad\u{2029}.app"))
        // Bidi 覆盖与隔离控制字符
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Safe\u{202E}ppa.Evil.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Safe\u{2066}Evil.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Safe\u{061C}Evil.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Safe\u{200E}Evil.app"))
        // 路径穿越与非规范片段
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/../tmp/Evil.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/./Warp.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications//Warp.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/Warp.app/"))
        // 隐藏/空基名 .app
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/.app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/..app"))
        #expect(!InstalledAppDiscovery.isValidSelectionToken("/Applications/...app"))
    }

    @Test("isDepthOneAppInStandardRoots 拒绝非文件 URL、嵌套包与软链逃逸")
    func testDepthOneFiltering() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppDiscoveryDepth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let rootDir = temp.appendingPathComponent("Apps", isDirectory: true)
        let outsideApp = temp.appendingPathComponent("Outside.app", isDirectory: true)
        let symlinkApp = rootDir.appendingPathComponent("Escape.app", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideApp, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkApp, withDestinationURL: outsideApp)

        let roots = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            rootDir.path
        ]
        #expect(InstalledAppDiscovery.isDepthOneAppInStandardRoots(URL(fileURLWithPath: "/Applications/Warp.app"), roots: roots))
        #expect(InstalledAppDiscovery.isDepthOneAppInStandardRoots(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), roots: roots))
        #expect(!InstalledAppDiscovery.isDepthOneAppInStandardRoots(URL(string: "https://evil.example/Applications/Evil.app")!, roots: roots))
        #expect(!InstalledAppDiscovery.isDepthOneAppInStandardRoots(symlinkApp, roots: roots))
        #expect(!InstalledAppDiscovery.isDepthOneAppInStandardRoots(URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Applications/Instruments.app"), roots: roots))
        #expect(!InstalledAppDiscovery.isDepthOneAppInStandardRoots(URL(fileURLWithPath: "/Users/test/Library/Caches/Foo.app"), roots: roots))
        #expect(!InstalledAppDiscovery.isDepthOneAppInStandardRoots(URL(fileURLWithPath: "/Applications/NotAnApp"), roots: roots))
    }

    @Test("app(at:) 与 resolveSelection 拦截无可执行文件伪包与回收站应用，并支持自选 .app 路径")
    func testAppSafetyAndPathResolution() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppDiscoverySafety-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let validApp = temp.appendingPathComponent("ValidTool.app", isDirectory: true)
        let emptyApp = temp.appendingPathComponent("NoExec.app", isDirectory: true)
        let trashApp = temp.appendingPathComponent(".Trash/Trashed.app", isDirectory: true)
        let externalTrashApp = temp.appendingPathComponent(".Trashes/501/ExternalTrash.app", isDirectory: true)
        let bidiTargetApp = temp.appendingPathComponent("Safe\u{202E}Evil.app", isDirectory: true)
        let cleanLinkToBidi = temp.appendingPathComponent("CleanLink.app", isDirectory: true)
        try makeFakeApp(at: validApp, bundleID: "com.example.validtool", withExecutable: true)
        try makeFakeApp(at: emptyApp, bundleID: "com.example.noexec", withExecutable: false)
        try makeFakeApp(at: trashApp, bundleID: "com.example.trashed", withExecutable: true)
        try makeFakeApp(at: externalTrashApp, bundleID: "com.example.exttrash", withExecutable: true)
        try makeFakeApp(at: bidiTargetApp, bundleID: "com.example.bidi", withExecutable: true)
        try FileManager.default.createSymbolicLink(at: cleanLinkToBidi, withDestinationURL: bidiTargetApp)

        let resolvedValid = try #require(InstalledAppDiscovery.resolveSelection(validApp.path))
        #expect(resolvedValid.bundleID == "com.example.validtool")
        #expect(InstalledAppDiscovery.app(at: emptyApp, requireStandardRoot: false) == nil)
        #expect(InstalledAppDiscovery.resolveSelection(emptyApp.path) == nil)
        #expect(InstalledAppDiscovery.app(at: trashApp, requireStandardRoot: false) == nil)
        #expect(InstalledAppDiscovery.resolveSelection(trashApp.path) == nil)
        #expect(InstalledAppDiscovery.app(at: externalTrashApp, requireStandardRoot: false) == nil)
        #expect(InstalledAppDiscovery.resolveSelection(externalTrashApp.path) == nil)
        #expect(InstalledAppDiscovery.app(at: cleanLinkToBidi, requireStandardRoot: false) == nil)
        #expect(!InstalledAppDiscovery.isSafeApplicationBundle(at: cleanLinkToBidi, requireStandardRoot: false))
        #expect(InstalledAppDiscovery.resolveSelection(cleanLinkToBidi.path) == nil)
    }

    @Test("discoverTerminals 与 discoverEditors 仅返回标准根目录内真实存在、可执行、无重复且互斥的已安装应用")
    func testDynamicDiscoveryOnCurrentMac() {
        let roots = InstalledAppDiscovery.standardApplicationRoots()
        let terminals = InstalledAppDiscovery.discoverTerminals()
        let terminalIDs = terminals.map(\.bundleID)
        #expect(terminalIDs.contains("com.apple.Terminal"))
        #expect(Set(terminalIDs).count == terminalIDs.count)
        for app in terminals {
            #expect(InstalledAppDiscovery.isDepthOneAppInStandardRoots(app.url, roots: roots))
            #expect(InstalledAppDiscovery.isSafeApplicationBundle(at: app.url, requireStandardRoot: true, roots: roots))
            #expect(!app.name.isEmpty)
            #expect(!app.name.lowercased().hasSuffix(".app"))
        }

        let editors = InstalledAppDiscovery.discoverEditors(excludingTerminals: Set(terminalIDs))
        let editorIDs = editors.map(\.bundleID)
        #expect(editorIDs.contains("com.apple.TextEdit"))
        #expect(Set(editorIDs).count == editorIDs.count)
        #expect(Set(editorIDs).isDisjoint(with: Set(terminalIDs)))
        for app in editors {
            #expect(InstalledAppDiscovery.isDepthOneAppInStandardRoots(app.url, roots: roots))
            #expect(InstalledAppDiscovery.isSafeApplicationBundle(at: app.url, requireStandardRoot: true, roots: roots))
            #expect(!app.name.isEmpty)
            #expect(!app.name.lowercased().hasSuffix(".app"))
        }
    }

    @Test("displayName 优先读取 Info.plist 名称并剥离 .app 后缀")
    func testDisplayNameFromInfoPlist() {
        let terminalName = InstalledAppDiscovery.displayName(forAppAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
        #expect(!terminalName.isEmpty)
        #expect(!terminalName.lowercased().hasSuffix(".app"))
    }
}
