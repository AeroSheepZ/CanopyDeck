import CanopyDeckKit
import CanopyToolWire
import Foundation
import Testing

@Test("工具帧写完还能读回同一条消息")
func testToolFrameRoundTrip() throws {
    let pipe = Pipe()
    let lock = NSLock()
    let message = ToolEnvelope.hello(ToolManifest(
        id: "com.example.tool",
        name: "示例",
        commands: [ToolCommandSpec(id: "com.example.tool.run", title: "运行", systemImage: "terminal")]
    ))
    try ToolFraming.write(message, to: pipe.fileHandleForWriting, lock: lock)
    let decoded = try ToolFraming.read(from: pipe.fileHandleForReading)
    #expect(decoded == message)
}

@Test("Raycast 脚本标题只认 @raycast.title")
func testRaycastTitle() {
    let source = """
    #!/bin/bash
    # @raycast.title 在终端打开
    # @raycast.mode silent
    echo hi
    """
    #expect(RaycastScriptHeader.title(in: source) == "在终端打开")
    #expect(RaycastScriptHeader.title(in: "echo hi") == nil)
}

@Test("SwiftBar 输出拆成状态和菜单")
func testSwiftBarOutput() {
    let text = """
    CPU 12%
    ---
    打开 | bash=/bin/echo param1=hello
    """
    let parsed = SwiftBarOutput.parse(text)
    #expect(parsed.status == "CPU 12%")
    #expect(parsed.items.count == 1)
    #expect(parsed.items.first?.title == "打开")
    #expect(parsed.items.first?.shell == "/bin/echo")
    #expect(parsed.items.first?.parameters == ["hello"])
}

@Test("SwiftBar 刷新间隔从文件名读取")
func testSwiftBarInterval() {
    #expect(ScriptFolderPlugin.refreshInterval(for: "cpu.5s.sh") == 5)
    #expect(ScriptFolderPlugin.refreshInterval(for: "cpu.1m.sh") == 60)
    #expect(ScriptFolderPlugin.refreshInterval(for: "cpu.sh") == 5)
}

@Test("脚本文件名拒绝路径")
func testScriptFileName() {
    #expect(ScriptFolderPlugin.isSafeFileName("hello.sh"))
    #expect(!ScriptFolderPlugin.isSafeFileName("../hello.sh"))
    #expect(!ScriptFolderPlugin.isSafeFileName("hello"))
}
