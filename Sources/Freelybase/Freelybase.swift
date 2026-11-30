import Foundation

/// Freelybase SDK 入口。使用前调用 `Freelybase.initialize(appKey:)`。
public final class Freelybase {
    public static let shared = Freelybase()

    public static let defaultBaseURL = "https://www.freelybase.com/api"
    public static let defaultWebSocketURL = "wss://www.freelybase.com"

    public private(set) var baseUrl: String = defaultBaseURL
    public private(set) var wsBaseUrl: String = defaultWebSocketURL
    public private(set) var appKey: String = ""
    public private(set) var enableEncryption: Bool = true

    public static var debug: Bool {
        get { shared.debugEnabledStorage }
        set { shared.debugEnabledStorage = newValue }
    }

    var debugEnabledStorage: Bool = false
    static var debugEnabled: Bool { shared.debugEnabledStorage }

    private let lock = NSLock()
    private var initialized = false
    private var tokenValue: String?
    private let defaults = UserDefaults.standard

    static let tokenKey = "freelybase_session.token"
    static let userJSONKey = "freelybase_session.user_json"
    static let userCacheTimeKey = "freelybase_session.user_cache_time"

    private init() {
        tokenValue = UserDefaults.standard.string(forKey: Self.tokenKey)
    }

    public static func initialize(
        appKey: String,
        enableEncryption: Bool = true,
        baseUrl: String = defaultBaseURL,
        wsBaseUrl: String = defaultWebSocketURL
    ) {
        shared.configure(
            appKey: appKey,
            enableEncryption: enableEncryption,
            baseUrl: baseUrl,
            wsBaseUrl: wsBaseUrl
        )
    }

    public static func isLoggedIn() -> Bool { shared.isLoggedIn() }
    public static func getToken() -> String? { shared.currentToken() }
    public static func setToken(_ token: String?) { shared.setToken(token) }
    public static func clearToken() { shared.clearToken() }
    public static func clearQueryCache() { QueryCache.clear() }

    public static func getServerTime() -> FreelyCall<String> {
        freelyCall {
            let response = try await HttpClient.get("/public/server-time")
            let time = FBValue.string(response["server_time"])
            if time.isEmpty {
                throw FreelyException("获取服务器时间失败")
            }
            return time
        }
    }

    public static func ensureEncryptionReady() async throws {
        if !shared.enableEncryption || CryptoManager.isReady() { return }
        try await CryptoManager.fetchPublicKey()
    }

    public static func batchSave<T: FreelyObject>(_ items: [T]) -> FreelyCall<[T]> {
        FreelyObject.saveAll(items)
    }

    public static func batchUpdate<T: FreelyObject>(_ items: [T]) -> FreelyCall<[T]> {
        FreelyObject.updateAll(items)
    }

    public static func batchDelete(_ items: [FreelyObject]) -> FreelyCall<Void> {
        FreelyObject.deleteAll(items)
    }

    @discardableResult
    public static func subscribeWebhook(
        endpointPath: String = FreelyWebhookClient.allEndpoints,
        includeTest: Bool = false,
        onEvent: @escaping (FreelyWebhookEvent) -> Void
    ) -> WebhookSubscription {
        FreelyWebhookClient.subscribe(endpointPath: endpointPath, includeTest: includeTest, onEvent: onEvent)
    }

    public static func listWebhookLogs(
        endpointPath: String? = nil,
        status: String? = nil,
        limit: Int = 50,
        skip: Int = 0,
        sinceLogId: Int64? = nil
    ) -> FreelyCall<[FreelyWebhookEvent]> {
        FreelyWebhookClient.listLogs(
            endpointPath: endpointPath,
            status: status,
            limit: limit,
            skip: skip,
            sinceLogId: sinceLogId
        )
    }

    public static func getWebhookLog(_ logId: Int64) -> FreelyCall<FreelyWebhookEvent> {
        FreelyWebhookClient.getLog(logId)
    }

    public var debug: Bool {
        get { debugEnabledStorage }
        set { debugEnabledStorage = newValue }
    }

    public var token: String? { currentToken() }

    func configure(appKey: String, enableEncryption: Bool, baseUrl: String, wsBaseUrl: String) {
        lock.lock()
        self.appKey = appKey
        self.enableEncryption = enableEncryption
        self.baseUrl = HttpClient.trimSlash(baseUrl)
        self.wsBaseUrl = HttpClient.trimSlash(wsBaseUrl)
        self.tokenValue = defaults.string(forKey: Self.tokenKey)
        initialized = true
        lock.unlock()
        CryptoManager.reset()
        FBLog.debug("initialize: appKey=\(appKey), enableEncryption=\(enableEncryption)")
        guard enableEncryption else { return }
        Task {
            do {
                try await CryptoManager.fetchPublicKey()
                FBLog.debug("fetchPublicKey: success")
            } catch {
                FBLog.error("fetchPublicKey: failed - \(error.localizedDescription)")
            }
        }
    }

    public func requireInitialized() throws {
        lock.lock()
        let ready = initialized && !appKey.isEmpty
        lock.unlock()
        if !ready {
            throw FreelyException(
                "Freelybase 未初始化，请先调用 Freelybase.initialize()",
                statusCode: FreelyException.NOT_INITIALIZED,
                detail: "Freelybase 未初始化，请先调用 Freelybase.initialize()"
            )
        }
    }

    public func setToken(_ token: String?) {
        lock.lock()
        tokenValue = token
        lock.unlock()
        if let token {
            defaults.set(token, forKey: Self.tokenKey)
        } else {
            defaults.removeObject(forKey: Self.tokenKey)
        }
    }

    public func clearToken() {
        lock.lock()
        tokenValue = nil
        lock.unlock()
        defaults.removeObject(forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.userJSONKey)
        defaults.removeObject(forKey: Self.userCacheTimeKey)
        FBLog.debug("clearToken")
    }

    public func isLoggedIn() -> Bool {
        let token = currentToken() ?? ""
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func currentToken() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return tokenValue
    }

    func saveUserJSON(_ json: String) {
        defaults.set(json, forKey: Self.userJSONKey)
        defaults.set(Date().timeIntervalSince1970 * 1000, forKey: Self.userCacheTimeKey)
    }

    func loadUserJSON() -> String? {
        defaults.string(forKey: Self.userJSONKey)
    }

    func loadUserCacheTime() -> TimeInterval? {
        guard defaults.object(forKey: Self.userCacheTimeKey) != nil else { return nil }
        return defaults.double(forKey: Self.userCacheTimeKey)
    }

    public func clearQueryCache() {
        QueryCache.clear()
    }

    public func getServerTime() -> FreelyCall<String> {
        Freelybase.getServerTime()
    }

    public func get(_ path: String, params: [String: String] = [:]) async throws -> [String: Any] {
        try await HttpClient.get(path, params: params)
    }

    public func post(_ path: String, body: Any? = nil) async throws -> [String: Any] {
        try await HttpClient.post(path, body: body)
    }

    public func put(_ path: String, body: Any? = nil) async throws -> [String: Any] {
        try await HttpClient.put(path, body: body)
    }

    public func delete(_ path: String) async throws -> [String: Any] {
        try await HttpClient.delete(path)
    }

    func webSocketBase() -> String {
        let configured = HttpClient.trimSlash(wsBaseUrl)
        if !configured.isEmpty { return configured }
        var http = HttpClient.trimSlash(baseUrl)
        if http.hasSuffix("/api") {
            http = String(http.dropLast(4))
        }
        if http.hasPrefix("https://") {
            return "wss://" + http.dropFirst("https://".count)
        }
        if http.hasPrefix("http://") {
            return "ws://" + http.dropFirst("http://".count)
        }
        return http
    }
}
