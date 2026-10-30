import CryptoKit
import Foundation

// 与应用内更新同一套校验：先对 zip 做 SHA256，再用 Ed25519 验签。
// 公钥由安装脚本传入。权威出处是 AppUpdateSignature.PUBLIC_KEY_BASE64。
let arguments = CommandLine.arguments
guard arguments.count == 5 else {
    fputs("用法: verify-release <zip> <sha256> <签名> <公钥>\n", stderr)
    exit(1)
}

let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
guard digest.caseInsensitiveCompare(arguments[2]) == .orderedSame else {
    fputs("校验失败\n", stderr)
    exit(1)
}
let signatureText = arguments[3].trimmingCharacters(in: .whitespacesAndNewlines)
let keyText = arguments[4].trimmingCharacters(in: .whitespacesAndNewlines)
guard let signature = Data(base64Encoded: signatureText),
      let keyData = Data(base64Encoded: keyText),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
      key.isValidSignature(signature, for: data) else {
    fputs("校验失败\n", stderr)
    exit(1)
}
