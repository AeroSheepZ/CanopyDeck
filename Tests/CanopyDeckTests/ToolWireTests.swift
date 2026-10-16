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
