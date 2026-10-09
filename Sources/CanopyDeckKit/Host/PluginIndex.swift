import Foundation
import CryptoKit

/// 插件索引文档。地址字面值只出现在 `DOCUMENT_URL`。
enum PluginIndex {
    /// 默认分支上 `index/plugin-index.json` 的原始地址。
    static let DOCUMENT_URL = URL(string: "https://raw.githubusercontent.com/AeroSheepZ/CanopyDeck/main/index/plugin-index.json")!

    struct Record: Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var description: String
        var url: URL
        var version: String
        var sha256: String
        var apiVersion: Int
    }

    /// 整份文档合法才返回记录。缺字段、类型不对、解析失败或 `id` 重复时返回 nil。未列出的键忽略。
    static func records(from data: Data) -> [Record]? {
        guard let raw = try? JSONDecoder().decode([RawRecord].self, from: data) else { return nil }
        var seen: Set<String> = []
        var records: [Record] = []
        records.reserveCapacity(raw.count)
        for item in raw {
            guard let url = URL(string: item.url), seen.insert(item.id).inserted else { return nil }
            records.append(Record(
                id: item.id,
                name: item.name,
                description: item.description,
                url: url,
                version: item.version,
                sha256: item.sha256,
                apiVersion: item.apiVersion
            ))
        }
        return records
    }

    /// 十六进制摘要，大小写视为同一份。
    static func digestMatches(_ data: Data, hex: String) -> Bool {
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return actual == hex.lowercased()
    }

    private struct RawRecord: Decodable {
        let id: String
        let name: String
        let description: String
        let url: String
        let version: String
        let sha256: String
        let apiVersion: Int
    }
}

/// 下载过程中经过的地址。会话拒绝其中任何一跳不是 HTTPS 的结果。
struct PluginDownloadTrace: Equatable, Sendable {
    var hops: [URL]
    var data: Data
}

enum PluginURLPolicy {
    static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
    }
}
