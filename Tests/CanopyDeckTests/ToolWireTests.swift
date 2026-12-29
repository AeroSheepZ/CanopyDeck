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

@Test("queryPanel 帧编解码往返保留筛选参数")
func testQueryPanelRoundTrip() throws {
    let pipe = Pipe()
    let lock = NSLock()
    let filtered = ToolEnvelope.queryPanel(
        requestID: "req-1",
        panelID: "com.canopydeck.plugin.clipboard.panel",
        query: "hello world",
        category: "文本",
        limit: 200
    )
    try ToolFraming.write(filtered, to: pipe.fileHandleForWriting, lock: lock)
    #expect(try ToolFraming.read(from: pipe.fileHandleForReading) == filtered)

    let uncategorized = ToolEnvelope.queryPanel(
        requestID: "req-2",
        panelID: "com.canopydeck.plugin.clipboard.panel",
        query: "",
        category: nil,
        limit: 50
    )
    try ToolFraming.write(uncategorized, to: pipe.fileHandleForWriting, lock: lock)
    #expect(try ToolFraming.read(from: pipe.fileHandleForReading) == uncategorized)
}

@Test("ToolPanelSpec remoteSearch 默认关闭、兼容旧 JSON 且为真时可往返")
func testToolPanelSpecRemoteSearchCompatibility() throws {
    let defaultSpec = ToolPanelSpec(
        id: "com.example.panel",
        title: "面板",
        systemImage: "list.bullet"
    )
    #expect(defaultSpec.remoteSearch == false)

    let defaultData = try JSONEncoder().encode(defaultSpec)
    let defaultObject = try #require(JSONSerialization.jsonObject(with: defaultData) as? [String: Any])
    #expect(defaultObject["remoteSearch"] == nil)

    let legacyJSON = """
    {
      "id": "com.example.legacy",
      "title": "旧面板",
      "systemImage": "clock"
    }
    """
    let legacyDecoded = try JSONDecoder().decode(ToolPanelSpec.self, from: Data(legacyJSON.utf8))
    #expect(legacyDecoded.remoteSearch == false)

    let remoteSpec = ToolPanelSpec(
        id: "com.example.remote",
        title: "远程面板",
        systemImage: "doc.on.clipboard",
        searchable: true,
        categories: ["文本", "图片"],
        remoteSearch: true
    )
    let remoteData = try JSONEncoder().encode(remoteSpec)
    let remoteObject = try #require(JSONSerialization.jsonObject(with: remoteData) as? [String: Any])
    #expect(remoteObject["remoteSearch"] as? Bool == true)

    let remoteDecoded = try JSONDecoder().decode(ToolPanelSpec.self, from: remoteData)
    #expect(remoteDecoded == remoteSpec)
    #expect(remoteDecoded.remoteSearch == true)
}
