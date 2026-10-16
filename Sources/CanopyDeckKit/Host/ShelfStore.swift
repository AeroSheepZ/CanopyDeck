import AppKit
import CanopyToolWire
import Foundation
import Observation
import UniformTypeIdentifiers

/// 暂存架上的一条。文件用书签重新打开，文本和链接直接留下。
struct ShelfItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case file(bookmark: Data, temporary: Bool)
        case text(String)
        case link(URL)
    }

    var id: String
    var name: String
    var kind: Kind
    /// 用来去重。文件是标准化路径，链接是地址，文本是正文。
    var identity: String

    var symbolName: String {
        switch kind {
        case .file:
            return "doc"
        case .text:
            return "text.alignleft"
        case .link:
            return "link"
        }
    }
}

/// 拖进暂存架的文件、文本和链接。写在应用支持目录里，重启还在。
@MainActor
@Observable
final class ShelfStore {
    static let shared = ShelfStore()

    private(set) var items: [ShelfItem] = []

    private let directory: URL
    private let temporaryDirectory: URL
    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private init() {
        let root = CanopySupportPaths.root().appendingPathComponent("Shelf", isDirectory: true)
        directory = root
        temporaryDirectory = root.appendingPathComponent("Temporary", isDirectory: true)
        fileURL = root.appendingPathComponent("items.json")
        try? FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        items = load()
    }

    func add(files urls: [URL]) {
        add(urls.compactMap { item(forFile: $0, temporary: false) })
    }

    func add(providers: [NSItemProvider]) {
        Task {
            var incoming: [ShelfItem] = []
            for provider in providers {
                if let item = await item(from: provider) {
                    incoming.append(item)
                }
            }
            add(incoming)
        }
    }

    func remove(_ item: ShelfItem) {
        if case .file(let bookmark, true) = item.kind, let url = resolve(bookmark) {
            try? FileManager.default.removeItem(at: url)
        }
        items.removeAll { $0.id == item.id }
        save()
    }

    func url(for item: ShelfItem) -> URL? {
        switch item.kind {
        case .file(let bookmark, _):
            return resolve(bookmark)
        case .link(let url):
            return url
        case .text:
            return nil
        }
    }

    func open(_ item: ShelfItem) {
        switch item.kind {
        case .file(let bookmark, _):
            guard let url = resolve(bookmark) else { return }
            _ = url.startAccessingSecurityScopedResource()
            NSWorkspace.shared.open(url)
            url.stopAccessingSecurityScopedResource()
        case .link(let url):
            NSWorkspace.shared.open(url)
        case .text(let string):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(string, forType: .string)
        }
    }

    func reveal(_ item: ShelfItem) {
        guard case .file(let bookmark, _) = item.kind, let url = resolve(bookmark) else { return }
        _ = url.startAccessingSecurityScopedResource()
        NSWorkspace.shared.activateFileViewerSelecting([url])
        url.stopAccessingSecurityScopedResource()
    }

    func copyPath(_ item: ShelfItem) {
        guard case .file(let bookmark, _) = item.kind, let url = resolve(bookmark) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    func icon(for item: ShelfItem) -> NSImage {
        if case .file(let bookmark, _) = item.kind, let url = resolve(bookmark) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        let config = NSImage.SymbolConfiguration(pointSize: ShelfMetric.ICON_SIDE, weight: .regular)
        return NSImage(systemSymbolName: item.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
    }

    /// 分享或拖出时能交给系统的对象。文本没有文件地址，就原样交字符串。
    func shareObjects(for item: ShelfItem) -> [Any] {
        switch item.kind {
        case .file(let bookmark, _):
            guard let url = resolve(bookmark) else { return [] }
            _ = url.startAccessingSecurityScopedResource()
            return [url]
        case .link(let url):
            return [url]
        case .text(let string):
            return [string]
        }
    }

    private func add(_ incoming: [ShelfItem]) {
        guard !incoming.isEmpty else { return }
        var seen = Set(items.map(\.identity))
        var merged = items
        for item in incoming where seen.insert(item.identity).inserted {
            merged.append(item)
        }
        items = merged
        save()
    }

    private func item(from provider: NSItemProvider) async -> ShelfItem? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let url = await loadURL(provider, type: .fileURL), url.isFileURL {
            return item(forFile: url, temporary: false)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await loadURL(provider, type: .url) {
            if url.isFileURL {
                return item(forFile: url, temporary: false)
            }
            return ShelfItem(
                id: UUID().uuidString,
                name: url.host ?? url.absoluteString,
                kind: .link(url),
                identity: "link://\(url.absoluteString)"
            )
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier),
           let text = await loadText(provider), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
            return ShelfItem(id: UUID().uuidString, name: line, kind: .text(trimmed), identity: "text://\(trimmed)")
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
           let data = await loadData(provider, type: .image) {
            return item(forTemporary: data, ext: "png")
        }
        return nil
    }

    private func item(forFile url: URL, temporary: Bool) -> ShelfItem? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return nil
        }
        let path = url.standardizedFileURL.path
        return ShelfItem(
            id: UUID().uuidString,
            name: url.lastPathComponent,
            kind: .file(bookmark: bookmark, temporary: temporary),
            identity: "file://\(path)"
        )
    }

    private func item(forTemporary data: Data, ext: String) -> ShelfItem? {
        let url = temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return item(forFile: url, temporary: true)
    }

    private func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        return try? URL(
            resolvingBookmarkData: bookmark,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
    }

    private func load() -> [ShelfItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? decoder.decode([StoredShelfItem].self, from: data) else {
            return []
        }
        return stored.compactMap { stored in
            let item = stored.item
            if case .file(let bookmark, _) = item.kind, resolve(bookmark) == nil {
                return nil
            }
            return item
        }
    }

    private func save() {
        let stored = items.map(StoredShelfItem.init)
        guard let data = try? encoder.encode(stored) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func loadURL(_ provider: NSItemProvider, type: UTType) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                let url: URL?
                if let value = item as? URL {
                    url = value
                } else if let value = item as? NSURL {
                    url = value as URL
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }
                continuation.resume(returning: url)
            }
        }
    }

    private func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { item, _ in
                if let text = item as? String {
                    continuation.resume(returning: text)
                } else if let data = item as? Data {
                    continuation.resume(returning: String(data: data, encoding: .utf8))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadData(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

/// 磁盘上的一条。书签用 Base64，避免手写 Data 的 JSON 形态。
private struct StoredShelfItem: Codable {
    var id: String
    var name: String
    var identity: String
    var type: String
    var temporary: Bool
    var payload: String

    init(_ item: ShelfItem) {
        id = item.id
        name = item.name
        identity = item.identity
        temporary = false
        switch item.kind {
        case .file(let bookmark, let isTemporary):
            type = "file"
            temporary = isTemporary
            payload = bookmark.base64EncodedString()
        case .text(let string):
            type = "text"
            payload = string
        case .link(let url):
            type = "link"
            payload = url.absoluteString
        }
    }

    var item: ShelfItem {
        let kind: ShelfItem.Kind
        switch type {
        case "file":
            kind = .file(bookmark: Data(base64Encoded: payload) ?? Data(), temporary: temporary)
        case "link":
            kind = .link(URL(string: payload) ?? URL(fileURLWithPath: "/"))
        default:
            kind = .text(payload)
        }
        return ShelfItem(id: id, name: name, kind: kind, identity: identity)
    }
}

enum ShelfMetric {
    /// 分享区宽度。高度跟整页走，不收成方块。
    static let WELL_WIDTH: CGFloat = 96
    static let ITEM_WIDTH: CGFloat = 92
    static let ICON_SIDE: CGFloat = 48
    static let DASH: [CGFloat] = [8, 6]
}
