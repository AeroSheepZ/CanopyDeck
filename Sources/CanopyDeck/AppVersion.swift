import Foundation

/// 应用版本信息读取：唯一来源为打包脚本注入的 Info.plist 键值。
enum AppVersion {
    /// 未经打包脚本组装时（如直接运行裸二进制）无 Bundle 元数据，以开发态标识呈现。
    private static let DEVELOPMENT_FALLBACK = "dev"
    /// 非发布包由打包脚本写入 git 修订；发布包不写此键。
    private static let SOURCE_REVISION_KEY = "CanopyDeckSourceRevision"
    private static let FEED_URL_KEY = "SUFeedURL"
    private static let PUBLIC_KEY_KEY = "SUPublicEDKey"

    /// 人类可读版本号
    static var short: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? DEVELOPMENT_FALLBACK
    }

    /// 构建序号
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ?? DEVELOPMENT_FALLBACK
    }

    /// 状态项右键菜单标题（仅版本号，保持菜单简洁）
    static var menuTitle: String {
        "CanopyDeck v\(short)"
    }

    /// 是否具备合法的 Sparkle Feed URL（HTTP/HTTPS）与 32 字节 EdDSA 公钥配置。
    static var hasSparkleConfiguration: Bool {
        guard let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !short.isEmpty else {
            return false
        }
        guard let feed = Bundle.main.object(forInfoDictionaryKey: FEED_URL_KEY) as? String,
              let feedURL = URL(string: feed),
              let scheme = feedURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = feedURL.host, !host.isEmpty else {
            return false
        }
        guard let key = Bundle.main.object(forInfoDictionaryKey: PUBLIC_KEY_KEY) as? String,
              let keyData = Data(base64Encoded: key),
              keyData.count == 32 else {
            return false
        }
        return true
    }

    /// 仅当打包为干净标签正式包且具备 Sparkle Feed 与 EdDSA 公钥时才启用自动更新。
    static var isRelease: Bool {
        guard hasSparkleConfiguration else {
            return false
        }
        if let revision = Bundle.main.object(forInfoDictionaryKey: SOURCE_REVISION_KEY) as? String,
           !revision.isEmpty {
            return false
        }
        return true
    }

    /// 设置页关于区完整版本描述。发布包为版本加构建号；非发布包附 dev。
    static var fullDescription: String {
        let base = "v\(short) (\(build))"
        guard let revision = Bundle.main.object(forInfoDictionaryKey: SOURCE_REVISION_KEY) as? String,
              !revision.isEmpty else {
            return base
        }
        return "\(base) dev"
    }
}
