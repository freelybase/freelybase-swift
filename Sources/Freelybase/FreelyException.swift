import Foundation

/// Freelybase SDK 异常。`statusCode` 为 HTTP 状态码或客户端错误码，`code` 为服务端业务码。
public final class FreelyException: Error, CustomStringConvertible {
    public let statusCode: Int
    public let detail: String
    public let code: String?

    public init(_ message: String, statusCode: Int = 0, detail: String? = nil, code: String? = nil) {
        self.statusCode = statusCode
        self.detail = detail ?? message
        self.code = code
    }

    public var message: String { detail }

    public var description: String {
        if let code, !code.isEmpty {
            return "FreelybaseException[\(statusCode)/\(code)]: \(detail)"
        }
        return "FreelybaseException[\(statusCode)]: \(detail)"
    }

    public static let BAD_REQUEST = 400
    public static let UNAUTHORIZED = 401
    public static let FORBIDDEN = 403
    public static let NOT_FOUND = 404
    public static let TOO_MANY_REQUESTS = 429
    public static let INTERNAL_SERVER_ERROR = 500
    public static let BAD_GATEWAY = 502
    public static let SERVICE_UNAVAILABLE = 503

    public static let INVALID_PARAMETER = 9001
    public static let RESOURCE_NOT_FOUND = 9002
    public static let PERMISSION_DENIED = 9003
    public static let ALREADY_EXISTS = 9004
    public static let VALIDATION_FAILED = 9005
    public static let OPERATION_FAILED = 9006
    public static let NETWORK_ERROR = 9007
    public static let TIMEOUT = 9008
    public static let NOT_INITIALIZED = 9009
    public static let NOT_LOGGED_IN = 9010
    public static let INVALID_CODE = 9011
    public static let INVALID_PASSWORD = 9012
    public static let USER_NOT_FOUND = 9013
    public static let USER_ALREADY_EXISTS = 9014
    public static let INVALID_TOKEN = 9015
    public static let APP_NOT_FOUND = 9016
    public static let INVALID_APP_KEY = 9017
    public static let FILE_UPLOAD_FAILED = 9018
    public static let FILE_TOO_LARGE = 9019
    public static let AI_QUOTA_EXCEEDED = 9020
    public static let AI_SERVICE_ERROR = 9021
    public static let CACHE_MISS = 9022
    public static let LIVE_QUERY_NOT_ENABLED = 9023
}
