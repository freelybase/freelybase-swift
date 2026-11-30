import Foundation
import Security
import CryptoKit

enum DERError: Error {
    case invalid
}

enum DER {
    static func parse(_ data: Data) throws -> (tag: UInt8, value: Data, consumed: Int) {
        guard data.count >= 2 else { throw DERError.invalid }
        let tag = data[data.startIndex]
        let lengthByte = data[data.index(data.startIndex, offsetBy: 1)]
        var index = 2
        let length: Int
        if lengthByte < 0x80 {
            length = Int(lengthByte)
        } else {
            let count = Int(lengthByte & 0x7F)
            guard count > 0, data.count >= 2 + count else { throw DERError.invalid }
            var value = 0
            for offset in 0..<count {
                value = (value << 8) | Int(data[data.index(data.startIndex, offsetBy: 2 + offset)])
            }
            length = value
            index = 2 + count
        }
        guard data.count >= index + length else { throw DERError.invalid }
        let start = data.index(data.startIndex, offsetBy: index)
        let end = data.index(start, offsetBy: length)
        return (tag, Data(data[start..<end]), index + length)
    }

    static func pkcs1PublicKey(from der: Data) throws -> Data {
        let outer = try parse(der)
        guard outer.tag == 0x30 else { throw DERError.invalid }
        let first = try parse(outer.value)
        if first.tag == 0x02 {
            return der
        }
        guard first.tag == 0x30 else { throw DERError.invalid }
        let restStart = outer.value.index(outer.value.startIndex, offsetBy: first.consumed)
        let rest = Data(outer.value[restStart...])
        let bitString = try parse(rest)
        guard bitString.tag == 0x03, bitString.value.count > 1 else { throw DERError.invalid }
        return Data(bitString.value.dropFirst())
    }

    static func modulusBitLength(pkcs1: Data) throws -> Int {
        let sequence = try parse(pkcs1)
        guard sequence.tag == 0x30 else { throw DERError.invalid }
        let modulus = try parse(sequence.value)
        guard modulus.tag == 0x02 else { throw DERError.invalid }
        var bytes = modulus.value
        if bytes.first == 0x00 {
            bytes = bytes.dropFirst()
        }
        return bytes.count * 8
    }
}

/// RSA-OAEP SHA-256 + AES-256-GCM，与 Kotlin `CryptoManager` 对齐。
enum CryptoManager {
    private static let lock = NSLock()
    private static var publicKey: SecKey?

    static func isReady() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return publicKey != nil
    }

    static func reset() {
        lock.lock()
        publicKey = nil
        lock.unlock()
    }

    static func setPublicKeyPem(_ pem: String) throws {
        let der = try decodePEM(pem)
        let pkcs1 = try DER.pkcs1PublicKey(from: der)
        let bits = try DER.modulusBitLength(pkcs1: pkcs1)
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: bits
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, &error) else {
            let message = error?.takeRetainedValue().localizedDescription ?? "公钥解析失败"
            throw FreelyException(message, statusCode: FreelyException.OPERATION_FAILED, detail: message)
        }
        lock.lock()
        publicKey = key
        lock.unlock()
    }

    static func fetchPublicKey() async throws {
        let pem = try await RawHttp.getPublicKeyPem()
        try setPublicKeyPem(pem)
    }

    static func encryptRequest(_ plainJSON: String, method: String, path: String) throws -> (envelope: [String: String], aesKey: SymmetricKey) {
        lock.lock()
        let key = publicKey
        lock.unlock()
        guard let key else {
            throw FreelyException("加密公钥未就绪", statusCode: FreelyException.NOT_INITIALIZED, detail: "加密公钥未就绪")
        }
        var keyBytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, keyBytes.count, &keyBytes)
        guard status == errSecSuccess else {
            throw FreelyException("生成 AES 密钥失败", statusCode: FreelyException.OPERATION_FAILED)
        }
        var ivBytes = [UInt8](repeating: 0, count: 12)
        let ivStatus = SecRandomCopyBytes(kSecRandomDefault, ivBytes.count, &ivBytes)
        guard ivStatus == errSecSuccess else {
            throw FreelyException("生成 IV 失败", statusCode: FreelyException.OPERATION_FAILED)
        }
        let aesKey = SymmetricKey(data: Data(keyBytes))
        let nonce = try AES.GCM.Nonce(data: Data(ivBytes))
        let aad = Data("\(method):\(path)".utf8)
        let sealed = try AES.GCM.seal(Data(plainJSON.utf8), using: aesKey, nonce: nonce, authenticating: aad)
        let ciphertext = sealed.ciphertext + sealed.tag
        let encryptedKey = try rsaEncrypt(Data(keyBytes), publicKey: key)
        let envelope = [
            "ek": encryptedKey.base64EncodedString(),
            "iv": Data(ivBytes).base64EncodedString(),
            "ct": ciphertext.base64EncodedString()
        ]
        return (envelope, aesKey)
    }

    static func decryptResponse(_ envelope: [String: String], aesKey: SymmetricKey, method: String, path: String) throws -> String {
        guard let ivText = envelope["iv"], let ctText = envelope["ct"],
              let iv = Data(base64Encoded: ivText),
              let combined = Data(base64Encoded: ctText) else {
            throw FreelyException("加密响应缺少 iv/ct", statusCode: FreelyException.OPERATION_FAILED)
        }
        guard combined.count >= 16 else {
            throw FreelyException("密文过短", statusCode: FreelyException.OPERATION_FAILED)
        }
        let tag = Data(combined.suffix(16))
        let data = Data(combined.prefix(combined.count - 16))
        let nonce = try AES.GCM.Nonce(data: iv)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: data, tag: tag)
        let aad = Data("\(method):\(path):resp".utf8)
        let plain = try AES.GCM.open(box, using: aesKey, authenticating: aad)
        return String(data: plain, encoding: .utf8) ?? ""
    }

    private static func rsaEncrypt(_ data: Data, publicKey: SecKey) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let encrypted = SecKeyCreateEncryptedData(publicKey, .rsaEncryptionOAEPSHA256, data as CFData, &error) as Data? else {
            let message = error?.takeRetainedValue().localizedDescription ?? "RSA 加密失败"
            throw FreelyException(message, statusCode: FreelyException.OPERATION_FAILED, detail: message)
        }
        return encrypted
    }

    private static func decodePEM(_ pem: String) throws -> Data {
        let body = pem
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN RSA PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END RSA PUBLIC KEY-----", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let der = Data(base64Encoded: body), !der.isEmpty else {
            throw FreelyException("公钥 PEM 无法解码", statusCode: FreelyException.OPERATION_FAILED)
        }
        return der
    }
}

enum RawHttp {
    static func getPublicKeyPem() async throws -> String {
        let base = Freelybase.shared.baseUrl
        guard let url = URL(string: "\(base)/crypto/public-key") else {
            throw FreelyException("公钥地址无效", statusCode: FreelyException.INVALID_PARAMETER)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw FreelyException("获取公钥失败: \(status)", statusCode: status, detail: "获取公钥失败: \(status)")
        }
        let json = FBJSON.dictionary(from: data)
        let pem = FBValue.string(json["public_key_pem"])
        guard !pem.isEmpty else {
            throw FreelyException("公钥响应格式错误", statusCode: FreelyException.OPERATION_FAILED)
        }
        return pem
    }
}
