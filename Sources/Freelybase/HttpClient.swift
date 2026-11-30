import Foundation
import CryptoKit

enum HttpClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private static let uploadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    private static let writeMethods: Set<String> = ["POST", "PUT", "PATCH", "DELETE"]
    private static let skipEncryptPrefixes = ["/crypto/", "/token"]

    static func get(_ path: String, params: [String: String] = [:]) async throws -> [String: Any] {
        try await request(method: "GET", path: path, params: params, body: nil)
    }

    static func post(_ path: String, body: Any? = nil) async throws -> [String: Any] {
        try await request(method: "POST", path: path, params: [:], body: body)
    }

    static func put(_ path: String, body: Any? = nil) async throws -> [String: Any] {
        try await request(method: "PUT", path: path, params: [:], body: body)
    }

    static func delete(_ path: String, body: Any? = nil) async throws -> [String: Any] {
        try await request(method: "DELETE", path: path, params: [:], body: body)
    }

    static func upload(data: Data, filename: String, mimeType: String) async throws -> [String: Any] {
        let fb = Freelybase.shared
        try fb.requireInitialized()
        let safeName = filename.replacingOccurrences(of: "\"", with: "_")
        let boundary = "freelybase.boundary.\(UUID().uuidString)"
        let url = try buildURL(base: fb.baseUrl, path: "/public/apps/\(fb.appKey)/files", params: [:])
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = fb.currentToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        var body = Data()
        body.appendUTF8("--\(boundary)\r\n")
        body.appendUTF8("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n")
        body.appendUTF8("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        body.appendUTF8("\r\n--\(boundary)--\r\n")
        request.httpBody = body
        FBLog.debug("HTTP Request: POST \(url.absoluteString) [file \(safeName)]")
        return try await send(request, method: "POST", path: "/public/apps/\(fb.appKey)/files", session: uploadSession, aesKey: nil)
    }

    private static func request(
        method: String,
        path: String,
        params: [String: String],
        body: Any?
    ) async throws -> [String: Any] {
        let fb = Freelybase.shared
        try fb.requireInitialized()
        let url = try buildURL(base: fb.baseUrl, path: path, params: params)
        let upper = method.uppercased()
        let bodyObject: Any?
        if let body {
            bodyObject = body
        } else if upper == "POST" || upper == "PUT" {
            bodyObject = [String: Any]()
        } else {
            bodyObject = nil
        }
        let bodyJSON: String?
        if let bodyObject {
            bodyJSON = try FBJSON.string(from: bodyObject)
        } else {
            bodyJSON = nil
        }
        let encrypt = try await shouldEncrypt(method: upper, path: path, hasBody: bodyJSON != nil)
        FBLog.debug("HTTP Request: \(upper) \(url.absoluteString)")
        if let bodyJSON, !encrypt {
            FBLog.debug("Request Body: \(bodyJSON)")
        } else if encrypt {
            FBLog.debug("Request Body: [encrypted]")
        }

        var aesKey: SymmetricKey?
        var request = URLRequest(url: url)
        request.httpMethod = upper
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = fb.currentToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let bodyJSON {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if encrypt {
                let sealed = try CryptoManager.encryptRequest(bodyJSON, method: upper, path: path)
                aesKey = sealed.aesKey
                request.httpBody = try FBJSON.data(from: sealed.envelope)
                request.setValue("1", forHTTPHeaderField: "x-enc")
            } else {
                request.httpBody = Data(bodyJSON.utf8)
            }
        }
        return try await send(request, method: upper, path: path, session: session, aesKey: aesKey)
    }

    private static func shouldEncrypt(method: String, path: String, hasBody: Bool) async throws -> Bool {
        guard Freelybase.shared.enableEncryption, hasBody, writeMethods.contains(method) else { return false }
        if skipEncryptPrefixes.contains(where: { path.hasPrefix($0) }) { return false }
        if CryptoManager.isReady() { return true }
        do {
            try await CryptoManager.fetchPublicKey()
        } catch {
            FBLog.error("fetchPublicKey failed: \(error.localizedDescription)")
        }
        return CryptoManager.isReady()
    }

    private static func send(
        _ request: URLRequest,
        method: String,
        path: String,
        session: URLSession,
        aesKey: SymmetricKey?
    ) async throws -> [String: Any] {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .timedOut {
                throw FreelyException(error.localizedDescription, statusCode: FreelyException.TIMEOUT, detail: error.localizedDescription)
            }
            if error.code == .cancelled {
                throw FreelyException("请求已取消", statusCode: FreelyException.OPERATION_FAILED, detail: "请求已取消")
            }
            throw FreelyException(error.localizedDescription, statusCode: FreelyException.NETWORK_ERROR, detail: error.localizedDescription)
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let urlText = request.url?.absoluteString ?? path
        var plain = data
        if http?.value(forHTTPHeaderField: "x-enc") == "1", let aesKey {
            let envelope = FBJSON.dictionary(from: data).reduce(into: [String: String]()) { partial, item in
                partial[item.key] = FBValue.string(item.value)
            }
            let text = try CryptoManager.decryptResponse(envelope, aesKey: aesKey, method: method, path: path)
            plain = Data(text.utf8)
        }
        FBLog.debug("HTTP Response: \(status) \(urlText)")
        if !(200...299).contains(status) {
            let raw = String(data: plain, encoding: .utf8) ?? ""
            FBLog.error("Response Error: \(raw)")
            throw parseError(data: plain, status: status, method: method, url: urlText)
        }
        if plain.isEmpty { return [:] }
        if let text = String(data: plain, encoding: .utf8), !text.isEmpty {
            let preview = text.count > 200 ? String(text.prefix(200)) + "..." : text
            FBLog.debug("Response Body: \(preview)")
        }
        if let dict = FBJSON.object(from: plain) as? [String: Any] {
            return dict
        }
        return ["_raw": String(data: plain, encoding: .utf8) ?? ""]
    }

    private static func parseError(data: Data, status: Int, method: String, url: String) -> FreelyException {
        let map = FBJSON.dictionary(from: data)
        let code = map["code"].map { FBValue.string($0) }.flatMap { $0.isEmpty ? nil : $0 }
        let message = (map["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let detailRaw = map["detail"]
        let detail: String
        if let text = detailRaw as? String, !text.isEmpty {
            detail = text
        } else if let message, !message.isEmpty {
            detail = message
        } else if let detailRaw, !(detailRaw is NSNull) {
            detail = FBJSON.stringify(detailRaw)
        } else {
            let raw = String(data: data, encoding: .utf8) ?? ""
            detail = raw.isEmpty ? "\(method) \(url)" : raw
        }
        return FreelyException("\(method) \(url)", statusCode: status, detail: detail, code: code)
    }

    static func buildURL(base: String, path: String, params: [String: String]) throws -> URL {
        let root = trimSlash(base)
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        guard var components = URLComponents(string: "\(root)\(suffix)") else {
            throw FreelyException("URL 无效: \(root)\(suffix)", statusCode: FreelyException.INVALID_PARAMETER)
        }
        if !params.isEmpty {
            components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else {
            throw FreelyException("URL 无效: \(root)\(suffix)", statusCode: FreelyException.INVALID_PARAMETER)
        }
        return url
    }

    static func trimSlash(_ text: String) -> String {
        var value = text
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

extension Data {
    mutating func appendUTF8(_ text: String) {
        if let data = text.data(using: .utf8) {
            append(data)
        }
    }
}
