import Foundation
import CryptoKit

/// 复刻 com.inkedus.hajirui.protocol.crypto.CherySign / VckSign
enum Sign {
    static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")

    /// SecureRandom.nextInt(62) 等价实现
    static func randomId(_ length: Int) -> String {
        var out = ""
        out.reserveCapacity(length)
        for _ in 0..<length {
            let i = Int.random(in: 0..<alphabet.count)
            out.append(alphabet[i])
        }
        return out
    }

    static func sha256Base64Upper(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return Data(digest).base64EncodedString().uppercased()
    }

    static func hmacSHA256Base64Upper(key: String, message: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8),
                                                  using: SymmetricKey(data: Data(key.utf8)))
        return Data(mac).base64EncodedString().uppercased()
    }

    /// kotlinx JsonElement.flatten：对象按 key 字典序、数组顺序拼接，字段间用 & 连接
    static func flatten(_ value: Any?) -> String {
        guard let value = value else { return "" }
        if value is NSNull { return "" }
        if let dict = value as? [String: Any] {
            return dict.keys.sorted().map { "\($0)=\(flatten(dict[$0]))" }.joined(separator: "&")
        }
        if let arr = value as? [Any] {
            return arr.map { flatten($0) }.joined(separator: "&")
        }
        if let bool = value as? Bool { return bool ? "true" : "false" }
        if let str = value as? String { return str }
        if let num = value as? NSNumber { return num.stringValue }
        return "\(value)"
    }
}

/// 云端 VCK 通道签名：sha256(appId=..&data=..&requestId=..&version=0100&secretKey=..) → base64 → 大写
struct VckSign {
    static let appId = "356309228802482809"
    static let version = "0100"

    func sign(data: String, requestId: String, secretKey: String) -> String {
        let pending = "appId=\(Self.appId)&data=\(data)&requestId=\(requestId)&version=\(Self.version)&secretKey=\(secretKey)"
        return Sign.sha256Base64Upper(pending)
    }
}

/// Lion 通道签名：参数按 key 排序 flush 后追加 secretKey/nonce/timestamp/x-App-Id，
/// HMAC-SHA256(secretKey) → base64 → 大写
struct LionSign {
    let secretKey: String
    let appId: String

    init(secretKey: String, appId: String = "chery") {
        self.secretKey = secretKey
        self.appId = appId
    }

    func canonical(body: [String: Any], nonce: String, timestamp: String) -> String {
        var parts: [String] = body.keys.sorted().compactMap { key in
            let v = body[key]
            if v is NSNull { return nil }
            return "\(key)=\(Sign.flatten(v))"
        }
        parts.append("secretKey=\(secretKey)")
        parts.append("nonce=\(nonce)")
        parts.append("timestamp=\(timestamp)")
        parts.append("x-App-Id=\(appId)")
        return parts.joined(separator: "&")
    }

    func sign(body: [String: Any], nonce: String, timestamp: String) -> String {
        Sign.hmacSHA256Base64Upper(key: secretKey,
                                   message: canonical(body: body, nonce: nonce, timestamp: timestamp))
    }
}
