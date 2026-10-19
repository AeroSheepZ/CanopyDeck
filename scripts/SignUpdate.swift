import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    fputs("用法: sign-update <zip> <私钥>\n", stderr)
    exit(1)
}

let zip = URL(fileURLWithPath: arguments[1])
let keyURL = URL(fileURLWithPath: arguments[2])
let saved = try String(contentsOf: keyURL, encoding: .utf8)
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard let keyData = Data(base64Encoded: saved) else {
    fputs("私钥不是 base64\n", stderr)
    exit(1)
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: keyData)
let data = try Data(contentsOf: zip)
let signature = try key.signature(for: data)
let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
print(digest)
print(signature.base64EncodedString())
