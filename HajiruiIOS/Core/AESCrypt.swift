import Foundation
import CommonCrypto

/// 复刻 protocol/crypto/PasswordCrypto：
/// plaintext = password + "|" + random，AES/CBC/PKCS5Padding，key=random，iv=iv，输出 Base64
enum AESCrypt {
    enum CryptoError: LocalizedError {
        case badKey(Int)
        case badIV(Int)
        case failed(Int32)

        var errorDescription: String? {
            switch self {
            case .badKey(let n): return "random 必须是 16/24/32 字节，实际 \(n)"
            case .badIV(let n): return "iv 必须是 16 字节，实际 \(n)"
            case .failed(let s): return "AES 失败：\(s)"
            }
        }
    }

    static func encrypt(password: String, random: String, iv: String) throws -> String {
        let keyData = Data(random.utf8)
        let ivData = Data(iv.utf8)
        guard [16, 24, 32].contains(keyData.count) else { throw CryptoError.badKey(keyData.count) }
        guard ivData.count == 16 else { throw CryptoError.badIV(ivData.count) }

        let plain = password + "|" + random
        let plainData = Data(plain.utf8)

        var out = Data(count: plainData.count + kCCBlockSizeAES128)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outBuf -> Int32 in
            guard let outPtr = outBuf.baseAddress else { return -1 }
            return keyData.withUnsafeBytes { keyBuf in
                ivData.withUnsafeBytes { ivBuf in
                    plainData.withUnsafeBytes { plainBuf in
                        CCCrypt(CCOperation(kCCEncrypt),
                                CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                keyBuf.baseAddress, keyData.count,
                                ivBuf.baseAddress,
                                plainBuf.baseAddress, plainData.count,
                                outPtr, outBuf.count, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw CryptoError.failed(status) }
        return out.prefix(moved).base64EncodedString()
    }
}

/// 复刻 protocol/lion/ControlPassword：RSA/ECB/PKCS1Padding 加密 6 位车控密码
enum RSA {
    enum RSAError: LocalizedError {
        case badPEM
        case badKey
        case encryptFailed

        var errorDescription: String? {
            switch self {
            case .badPEM: return "公钥格式异常"
            case .badKey: return "无法构造 RSA 公钥"
            case .encryptFailed: return "RSA 加密失败"
            }
        }
    }

    static func encrypt(_ plain: String, publicKeyPEM: String) throws -> String {
        let der = try derFromPEM(publicKeyPEM)
        var error: Unmanaged<CFError>?
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ]
        var key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &error)
        if key == nil {
            // 服务端给的是 X.509 SubjectPublicKeyInfo，必要时退到 PKCS#1 裸模数
            let raw = stripSPKI(der)
            key = SecKeyCreateWithData(raw as CFData, attrs as CFDictionary, &error)
        }
        guard let secKey = key else { throw RSAError.badKey }
        guard let cipher = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1,
                                                     Data(plain.utf8) as CFData, &error) else {
            throw RSAError.encryptFailed
        }
        return (cipher as Data).base64EncodedString()
    }

    static func derFromPEM(_ pem: String) throws -> Data {
        let body = pem
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "\\n", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let data = Data(base64Encoded: body) else { throw RSAError.badPEM }
        return data
    }

    /// SPKI: 30 82 xx xx 30 0d 06 09 2a 86 48 86 f7 0d 01 01 01 05 00 03 82 xx xx 00
    /// 末尾的 00 之后就是 PKCS#1 RSAPublicKey
    private static func stripSPKI(_ der: Data) -> Data {
        let bytes = [UInt8](der)
        guard bytes.count > 24, bytes[0] == 0x30, bytes[4] == 0x30 else { return der }
        if let bitStringIndex = bytes.firstIndex(of: 0x03),
           bytes.count > bitStringIndex + 2 {
            let start = bitStringIndex + 3   // 跳过 03 82 xx xx 00
            if start < bytes.count { return der.subdata(in: start..<der.count) }
        }
        return der
    }

    static let isPinFormat: (String) -> Bool = { pin in
        pin.count == 6 && pin.allSatisfy { $0.isNumber }
    }
}
