import Foundation
import Security

/// 插件包来自哪一个扫描目录。认不出的目录不归入任何一类。
enum PluginBundleOrigin: Sendable {
    case bundled
    case user
    case development

    init?(directory: URL) {
        if directory.lastPathComponent == "Plugins-Dev" {
            self = .development
            return
        }
        guard directory.lastPathComponent == "Plugins" else { return nil }
        if directory.path.contains("Application Support") {
            self = .user
        } else if directory.path.contains("Resources") {
            self = .bundled
        } else {
            return nil
        }
    }
}

/// 拉起前的签名校验与开发目录 cdhash 钉扎。损坏的钉扎文件拒绝加载，不当成首次信任。
enum PluginBundleGate {
    static func verify(at bundleURL: URL, origin: PluginBundleOrigin, pluginID: String) -> Bool {
        var staticCode: SecStaticCode?
        let urlStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode)
        guard urlStatus == errSecSuccess, let code = staticCode else {
            NSLog("CanopyDeck: 无法读取插件签名 %@", bundleURL.path)
            return false
        }
        let validity = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), nil)
        guard validity == errSecSuccess else {
            NSLog("CanopyDeck: 插件签名无效 %@", bundleURL.path)
            return false
        }

        var information: CFDictionary?
        let infoStatus = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        guard infoStatus == errSecSuccess, let info = information as? [String: Any] else {
            NSLog("CanopyDeck: 无法读取插件签名信息 %@", bundleURL.path)
            return false
        }

        guard let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value else {
            NSLog("CanopyDeck: 无法读取插件签名标志 %@", pluginID)
            return false
        }
        let isAdHoc = (flags & SecCodeSignatureFlags.adhoc.rawValue) != 0
        let signatureIdentifier = info[kSecCodeInfoIdentifier as String] as? String
        guard signatureIdentifier == pluginID else {
            NSLog("CanopyDeck: 插件签名标识符与 Info.plist 不一致 %@ / %@", signatureIdentifier ?? "nil", pluginID)
            return false
        }

        switch origin {
        case .user:
            guard !isAdHoc else {
                NSLog("CanopyDeck: 用户插件目录拒绝 ad-hoc 签名 %@", pluginID)
                return false
            }
            return true
        case .development:
            return pinDevelopmentCodeHash(info: info, pluginID: pluginID)
        case .bundled:
            return true
        }
    }

    private static func pinDevelopmentCodeHash(info: [String: Any], pluginID: String) -> Bool {
        guard let cdhash = info[kSecCodeInfoUnique as String] as? Data else {
            NSLog("CanopyDeck: 开发插件缺少 cdhash %@", pluginID)
            return false
        }
        guard let store = devCodeHashStoreURL() else {
            NSLog("CanopyDeck: 无法定位开发插件 cdhash 钉扎文件")
            return false
        }
        let hex = cdhash.map { String(format: "%02x", $0) }.joined()
        guard let pins = loadPins(from: store) else { return false }
        if let pinned = pins[pluginID] {
            guard pinned == hex else {
                NSLog("CanopyDeck: 开发插件 cdhash 与首次信任不一致 %@", pluginID)
                return false
            }
            return true
        }
        var updated = pins
        updated[pluginID] = hex
        guard let data = try? JSONSerialization.data(withJSONObject: updated, options: [.prettyPrinted]) else {
            return false
        }
        do {
            try data.write(to: store, options: .atomic)
        } catch {
            NSLog("CanopyDeck: 无法写入开发插件 cdhash 钉扎 %@", error.localizedDescription)
            return false
        }
        return true
    }

    /// 文件不存在是首次信任。文件在但读不出或不是字符串表，拒绝，不覆盖。
    private static func loadPins(from store: URL) -> [String: String]? {
        guard FileManager.default.fileExists(atPath: store.path) else { return [:] }
        guard let data = try? Data(contentsOf: store) else {
            NSLog("CanopyDeck: 无法读取开发插件 cdhash 钉扎 %@", store.path)
            return nil
        }
        guard let pins = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            NSLog("CanopyDeck: 开发插件 cdhash 钉扎已损坏 %@", store.path)
            return nil
        }
        return pins
    }

    private static func devCodeHashStoreURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("CanopyDeck/dev-cdhash-pins.json")
    }
}
