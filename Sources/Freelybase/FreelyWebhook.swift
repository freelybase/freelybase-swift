import Foundation

public final class FreelyWebhookEvent {
    public let logId: Int64
    public let endpointId: Int
    public let endpointPath: String
    public let requestMethod: String
    public let requestPath: String
    public let requestHeaders: [String: Any]
    public let requestQuery: [String: Any]
    public let requestBody: Any?
    public let status: String
    public let errorMessage: String?
    public let storedObjectId: String?
    public let storedTableId: Int?
    public let ipAddress: String?
    public let userAgent: String?
    public let receivedAt: String?
    public let processedAt: String?
    public let isTest: Bool

    public var bodyAsMap: [String: Any] {
        requestBody as? [String: Any] ?? [:]
    }

    public var bodyAsString: String {
        guard let requestBody else { return "" }
        if let text = requestBody as? String { return text }
        if JSONSerialization.isValidJSONObject(requestBody),
           let data = try? JSONSerialization.data(withJSONObject: requestBody),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: requestBody)
    }

    public var isProcessed: Bool { status == "processed" }
    public var isFailed: Bool { status == "failed" }

    public var receivedAtDate: Date? {
        receivedAt.flatMap(FBDate.parse)
    }

    public var processedAtDate: Date? {
        processedAt.flatMap(FBDate.parse)
    }

    init(
        logId: Int64,
        endpointId: Int,
        endpointPath: String,
        requestMethod: String,
        requestPath: String,
        requestHeaders: [String: Any],
        requestQuery: [String: Any],
        requestBody: Any?,
        status: String,
        errorMessage: String?,
        storedObjectId: String?,
        storedTableId: Int?,
        ipAddress: String?,
        userAgent: String?,
        receivedAt: String?,
        processedAt: String?,
        isTest: Bool
    ) {
        self.logId = logId
        self.endpointId = endpointId
        self.endpointPath = endpointPath
        self.requestMethod = requestMethod
        self.requestPath = requestPath
        self.requestHeaders = requestHeaders
        self.requestQuery = requestQuery
        self.requestBody = requestBody
        self.status = status
        self.errorMessage = errorMessage
        self.storedObjectId = storedObjectId
        self.storedTableId = storedTableId
        self.ipAddress = ipAddress
        self.userAgent = userAgent
        self.receivedAt = receivedAt
        self.processedAt = processedAt
        self.isTest = isTest
    }

    public static func fromMap(_ data: [String: Any]) -> FreelyWebhookEvent {
        let log = FBValue.int64(data["log_id"]) ?? FBValue.int64(data["id"]) ?? -1
        let endpoint = FBValue.int(data["endpoint_id"]) ?? -1
        let storedTable = FBValue.int(data["stored_table_id"])
        return FreelyWebhookEvent(
            logId: log,
            endpointId: endpoint,
            endpointPath: FBValue.string(data["endpoint_path"]),
            requestMethod: {
                let method = FBValue.string(data["request_method"])
                return method.isEmpty ? "UNKNOWN" : method
            }(),
            requestPath: FBValue.string(data["request_path"]),
            requestHeaders: data["request_headers"] as? [String: Any] ?? [:],
            requestQuery: data["request_query"] as? [String: Any] ?? [:],
            requestBody: data["request_body"],
            status: {
                let value = FBValue.string(data["status"])
                return value.isEmpty ? "unknown" : value
            }(),
            errorMessage: data["error_message"].map { FBValue.string($0) }.flatMap { $0.isEmpty ? nil : $0 },
            storedObjectId: data["stored_object_id"].map { FBValue.string($0) }.flatMap { $0.isEmpty ? nil : $0 },
            storedTableId: storedTable,
            ipAddress: data["ip_address"].map { FBValue.string($0) }.flatMap { $0.isEmpty ? nil : $0 },
            userAgent: data["user_agent"].map { FBValue.string($0) }.flatMap { $0.isEmpty ? nil : $0 },
            receivedAt: data["received_at"].map { FBValue.string($0) }.flatMap { $0.isEmpty ? nil : $0 },
            processedAt: data["processed_at"].map { FBValue.string($0) }.flatMap { $0.isEmpty ? nil : $0 },
            isTest: FBValue.bool(data["is_test"])
        )
    }
}

public final class WebhookSubscription {
    public let endpointPath: String
    private let onRelease: () -> Void
    private let lock = NSLock()
    private var listeners: [(includeTest: Bool, onEvent: (FreelyWebhookEvent) -> Void)] = []
    private var connectedHandler: (() -> Void)?
    private var disconnectedHandler: (() -> Void)?
    private var errorHandler: ((Error) -> Void)?

    init(endpointPath: String, onRelease: @escaping () -> Void) {
        self.endpointPath = endpointPath
        self.onRelease = onRelease
    }

    func addListener(includeTest: Bool, onEvent: @escaping (FreelyWebhookEvent) -> Void) {
        lock.lock()
        listeners.append((includeTest, onEvent))
        lock.unlock()
    }

    @discardableResult
    public func onConnected(_ handler: @escaping () -> Void) -> WebhookSubscription {
        connectedHandler = handler
        return self
    }

    @discardableResult
    public func onDisconnected(_ handler: @escaping () -> Void) -> WebhookSubscription {
        disconnectedHandler = handler
        return self
    }

    @discardableResult
    public func onError(_ handler: @escaping (Error) -> Void) -> WebhookSubscription {
        errorHandler = handler
        return self
    }

    public func unsubscribe() {
        lock.lock()
        listeners.removeAll()
        lock.unlock()
        onRelease()
    }

    func dispatch(_ event: FreelyWebhookEvent) {
        lock.lock()
        let snapshot = listeners
        lock.unlock()
        for listener in snapshot where listener.includeTest || !event.isTest {
            listener.onEvent(event)
        }
    }

    func notifyConnected() { connectedHandler?() }
    func notifyDisconnected() { disconnectedHandler?() }
    func notifyError(_ error: Error) { errorHandler?(error) }
}

public enum FreelyWebhookClient {
    public static let allEndpoints = "__ALL__"

    private static let lock = NSLock()
    private static var subscriptions: [String: WebhookSubscription] = [:]
    private static var sockets: [String: FBWebSocket] = [:]
    private static var active: [String: Bool] = [:]
    private static var reconnectWork: [String: DispatchWorkItem] = [:]

    @discardableResult
    public static func subscribe(
        endpointPath: String = allEndpoints,
        includeTest: Bool = false,
        onEvent: @escaping (FreelyWebhookEvent) -> Void
    ) -> WebhookSubscription {
        do {
            try Freelybase.shared.requireInitialized()
        } catch {
            let failed = WebhookSubscription(endpointPath: endpointPath) {}
            failed.addListener(includeTest: includeTest, onEvent: onEvent)
            DispatchQueue.main.async { failed.notifyError(error) }
            return failed
        }
        let path = endpointPath == allEndpoints ? "" : endpointPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        lock.lock()
        if let existing = subscriptions[path] {
            lock.unlock()
            existing.addListener(includeTest: includeTest, onEvent: onEvent)
            return existing
        }
        let subscription = WebhookSubscription(endpointPath: path) {
            release(path)
        }
        subscription.addListener(includeTest: includeTest, onEvent: onEvent)
        subscriptions[path] = subscription
        active[path] = true
        lock.unlock()
        connect(path)
        return subscription
    }

    public static func listLogs(
        endpointPath: String? = nil,
        status: String? = nil,
        limit: Int = 50,
        skip: Int = 0,
        sinceLogId: Int64? = nil
    ) -> FreelyCall<[FreelyWebhookEvent]> {
        freelyCall {
            var params: [String: String] = [
                "limit": String(min(max(limit, 1), 200)),
                "skip": String(max(skip, 0))
            ]
            if let status { params["status"] = status }
            let response = try await HttpClient.get(
                "/apps/\(Freelybase.shared.appKey)/webhook-logs",
                params: params
            )
            let items = (response["items"] as? [Any]) ?? []
            var events = items.compactMap { $0 as? [String: Any] }.map(FreelyWebhookEvent.fromMap)
            if let endpointPath {
                let path = endpointPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                events = events.filter { $0.endpointPath == path }
            }
            if let sinceLogId {
                events = events.filter { $0.logId > sinceLogId }
            }
            return events
        }
    }

    public static func getLog(_ logId: Int64) -> FreelyCall<FreelyWebhookEvent> {
        freelyCall {
            let response = try await HttpClient.get("/apps/\(Freelybase.shared.appKey)/webhook-logs/\(logId)")
            return FreelyWebhookEvent.fromMap(response)
        }
    }

    private static func connect(_ path: String) {
        let base = Freelybase.shared.webSocketBase()
        guard let url = URL(string: "\(base)/ws/apps/\(Freelybase.shared.appKey)/tables") else { return }
        FBLog.debug("Webhook WS connecting to: \(url.absoluteString) path=\(path)")
        let socket = FBWebSocket()
        socket.onOpen = {
            FBLog.debug("Webhook WS connected path=\(path)")
            DispatchQueue.main.async { subscription(path)?.notifyConnected() }
        }
        socket.onMessage = { text in
            handle(path, text)
        }
        socket.onTerminal = { error in
            guard isActive(path) else { return }
            if let error {
                FBLog.error("Webhook WS failed: \(error.localizedDescription)")
                DispatchQueue.main.async { subscription(path)?.notifyError(error) }
            }
            DispatchQueue.main.async { subscription(path)?.notifyDisconnected() }
            scheduleReconnect(path)
        }
        lock.lock()
        sockets[path] = socket
        lock.unlock()
        socket.connect(url)
    }

    private static func handle(_ path: String, _ text: String) {
        guard let data = text.data(using: .utf8),
              let message = FBJSON.object(from: data) as? [String: Any] else {
            return
        }
        guard FBValue.string(message["event"]) == "webhook.received",
              let payload = message["data"] as? [String: Any] else {
            return
        }
        let event = FreelyWebhookEvent.fromMap(payload)
        if !path.isEmpty, event.endpointPath != path { return }
        DispatchQueue.main.async {
            subscription(path)?.dispatch(event)
        }
    }

    private static func scheduleReconnect(_ path: String) {
        guard isActive(path) else { return }
        lock.lock()
        if reconnectWork[path] != nil {
            lock.unlock()
            return
        }
        let work = DispatchWorkItem {
            lock.lock()
            reconnectWork[path] = nil
            let should = active[path] == true
            lock.unlock()
            if should { connect(path) }
        }
        reconnectWork[path] = work
        lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: work)
    }

    private static func release(_ path: String) {
        lock.lock()
        active[path] = false
        subscriptions[path] = nil
        reconnectWork[path]?.cancel()
        reconnectWork[path] = nil
        let socket = sockets.removeValue(forKey: path)
        lock.unlock()
        socket?.close()
    }

    private static func subscription(_ path: String) -> WebhookSubscription? {
        lock.lock()
        defer { lock.unlock() }
        return subscriptions[path]
    }

    private static func isActive(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return active[path] == true
    }
}
