import Foundation

/// 应用版本信息读取：唯一来源为打包脚本注入的 Info.plist 键值（CFBundleShortVersionString / CFBundleVersion）
enum AppVersion {
    /// 未经 build_app.sh 打包时（如直接运行裸二进制）无 Bundle 元数据，以开发态标识显式呈现
    private static let DEVELOPMENT_FALLBACK = "dev"
    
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
    
    /// 设置面板关于区完整版本描述（含构建序号）
    static var fullDescription: String {
        "v\(short) (\(build))"
    }
}
