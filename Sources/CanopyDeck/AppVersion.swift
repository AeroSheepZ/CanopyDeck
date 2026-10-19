import Foundation

/// 应用版本信息读取：唯一来源为打包脚本注入的 Info.plist 键值（CFBundleShortVersionString / CFBundleVersion / CanopyDeckSourceRevision）
enum AppVersion {
    /// 未经 build_app.sh 打包时（如直接运行裸二进制）无 Bundle 元数据，以开发态标识显式呈现
    private static let DEVELOPMENT_FALLBACK = "dev"
    /// 非发布包由 build_app.sh 写入 git 修订；发布包不写此键
    private static let SOURCE_REVISION_KEY = "CanopyDeckSourceRevision"
    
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
    
    /// 托盘菜单标题（仅版本号，保持菜单简洁）
    static var menuTitle: String {
        "CanopyDeck v\(short)"
    }
    
    /// 干净标签打出来的包没有修订键。开发包和裸二进制都不检查更新。
    static var isRelease: Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") is String else {
            return false
        }
        if let revision = Bundle.main.object(forInfoDictionaryKey: SOURCE_REVISION_KEY) as? String,
           !revision.isEmpty {
            return false
        }
        return true
    }

    /// 设置面板关于区完整版本描述。发布包为版本加构建号；非发布包再附 dev
    static var fullDescription: String {
        let base = "v\(short) (\(build))"
        guard let revision = Bundle.main.object(forInfoDictionaryKey: SOURCE_REVISION_KEY) as? String,
              !revision.isEmpty else {
            return base
        }
        return "\(base) dev"
    }
}
