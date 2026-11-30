import Foundation

/// 数据表实时监听。服务端推送整表事件，过滤在客户端完成。
public final class FreelyLiveQuery<T: FreelyObject> {
    public enum Event: String {
        case created = "table.data.created"
        case updated = "table.data.updated"
        case deleted = "table.data.deleted"
    }

    private let type: T.Type
    private let tableName: String
    private var filters: [String: [String: Any]] = [:]
    private var onCreatedHandler: ((T) -> Void)?
    private var onUpdatedHandler: ((T) -> Void)?
    private var onDeletedHandler: ((T) -> Void)?
    private var onConnectedHandler: (() -> Void)?
    private var onDisconnectedHandler: (() -> Void)?
    private var onErrorHandler: ((Error) -> Void)?
    private var socket: FBWebSocket?
    private var active = false
    private var reconnectWork: DispatchWorkItem?
    private let reconnectDelay: TimeInterval
    private let queue = DispatchQueue(label: "freelybase.livequery")

    public init(_ type: T.Type = T.self, reconnectDelayMs: Int = 3000) {
        self.type = type
        self.tableName = type.init().tableName
        self.reconnectDelay = Double(reconnectDelayMs) / 1000
    }

    @discardableResult
    public func equalTo(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> {
        filters[field] = ["op": "eq", "value": value ?? NSNull()]
        return self
    }

    @discardableResult
    public func notEqualTo(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> {
        filters[field] = ["op": "ne", "value": value ?? NSNull()]
        return self
    }

    @discardableResult
    public func greaterThan(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> {
        filters[field] = ["op": "gt", "value": value ?? NSNull()]
        return self
    }

    @discardableResult
    public func greaterThanOrEqual(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> {
        filters[field] = ["op": "gte", "value": value ?? NSNull()]
        return self
    }

    @discardableResult
    public func lessThan(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> {
        filters[field] = ["op": "lt", "value": value ?? NSNull()]
        return self
    }

    @discardableResult
    public func lessThanOrEqual(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> {
        filters[field] = ["op": "lte", "value": value ?? NSNull()]
        return self
    }

    @discardableResult
    public func contains(_ field: String, _ value: String) -> FreelyLiveQuery<T> {
        filters[field] = ["op": "contains", "value": value]
        return self
    }

    @discardableResult
    public func whereEqualTo(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> { equalTo(field, value) }
    @discardableResult
    public func whereNotEqualTo(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> { notEqualTo(field, value) }
    @discardableResult
    public func whereGreaterThan(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> { greaterThan(field, value) }
    @discardableResult
    public func whereGreaterThanOrEqual(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> { greaterThanOrEqual(field, value) }
    @discardableResult
    public func whereLessThan(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> { lessThan(field, value) }
    @discardableResult
    public func whereLessThanOrEqual(_ field: String, _ value: Any?) -> FreelyLiveQuery<T> { lessThanOrEqual(field, value) }
    @discardableResult
    public func whereContains(_ field: String, _ value: String) -> FreelyLiveQuery<T> { contains(field, value) }

    @discardableResult
    public func on(_ event: Event, _ handler: @escaping (T) -> Void) -> FreelyLiveQuery<T> {
        switch event {
        case .created: onCreatedHandler = handler
        case .updated: onUpdatedHandler = handler
        case .deleted: onDeletedHandler = handler
        }
        return self
    }

    @discardableResult
    public func onConnected(_ handler: @escaping () -> Void) -> FreelyLiveQuery<T> {
        onConnectedHandler = handler
        return self
    }

    @discardableResult
    public func onDisconnected(_ handler: @escaping () -> Void) -> FreelyLiveQuery<T> {
        onDisconnectedHandler = handler
        return self
    }

    @discardableResult
    public func onError(_ handler: @escaping (Error) -> Void) -> FreelyLiveQuery<T> {
        onErrorHandler = handler
        return self
    }

    public func subscribe() {
        do {
            try Freelybase.shared.requireInitialized()
        } catch {
            dispatchError(error)
            return
        }
        active = true
        connect()
    }

    public func unsubscribe() {
        active = false
        reconnectWork?.cancel()
        reconnectWork = nil
        socket?.close()
        socket = nil
    }

    private func connect() {
        guard active else { return }
        let base = Freelybase.shared.webSocketBase()
        guard let url = URL(string: "\(base)/ws/apps/\(Freelybase.shared.appKey)/tables") else {
            dispatchError(FreelyException("WebSocket 地址无效", statusCode: FreelyException.INVALID_PARAMETER))
            return
        }
        FBLog.debug("LiveQuery connecting to: \(url.absoluteString)")
        let socket = FBWebSocket()
        socket.onOpen = { [weak self] in
            FBLog.debug("LiveQuery connected")
            self?.dispatchMain { self?.onConnectedHandler?() }
        }
        socket.onMessage = { [weak self] text in
            self?.handle(text)
        }
        socket.onTerminal = { [weak self] error in
            guard let self, self.active else { return }
            if let error {
                FBLog.error("LiveQuery failure: \(error.localizedDescription)")
                self.dispatchError(error)
            }
            self.dispatchMain { self.onDisconnectedHandler?() }
            self.scheduleReconnect()
        }
        self.socket = socket
        socket.connect(url)
    }

    private func scheduleReconnect() {
        guard active else { return }
        reconnectWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.connect()
        }
        reconnectWork = work
        queue.asyncAfter(deadline: .now() + reconnectDelay, execute: work)
    }

    private func handle(_ text: String) {
        FBLog.debug("LiveQuery message: \(text.prefix(200))")
        guard let data = text.data(using: .utf8),
              let message = FBJSON.object(from: data) as? [String: Any] else {
            return
        }
        let event = FBValue.string(message["event"])
        guard let payload = message["data"] as? [String: Any] else { return }
        let table = FBValue.string(payload["table_name"])
        if !table.isEmpty, table != tableName { return }
        switch event {
        case Event.created.rawValue:
            guard let object = build(payload), matches(object) else { return }
            dispatchMain { self.onCreatedHandler?(object) }
        case Event.updated.rawValue:
            guard let object = build(payload), matches(object) else { return }
            dispatchMain { self.onUpdatedHandler?(object) }
        case Event.deleted.rawValue:
            let object = type.init()
            object.objectId = FBValue.string(payload["object_id"])
            guard !object.objectId.isEmpty else { return }
            dispatchMain { self.onDeletedHandler?(object) }
        default:
            break
        }
    }

    private func build(_ data: [String: Any]) -> T? {
        let object = type.init()
        var wrapped: [String: Any] = [:]
        if let id = data["object_id"] { wrapped["object_id"] = id }
        if let created = data["created_at"] { wrapped["created_at"] = created }
        if let updated = data["updated_at"] { wrapped["updated_at"] = updated }
        wrapped["data"] = (data["data"] as? [String: Any]) ?? [:]
        object.fillFromResponse(wrapped)
        return object
    }

    private func matches(_ object: T) -> Bool {
        if filters.isEmpty { return true }
        let data = object.toDataMap()
        for (field, filter) in filters {
            let actual = data[field]
            let op = FBValue.string(filter["op"])
            let expected = filter["value"]
            switch op {
            case "eq":
                if !same(actual, expected) { return false }
            case "ne":
                if same(actual, expected) { return false }
            case "gt":
                guard let left = FBValue.double(actual), let right = FBValue.double(expected), left > right else { return false }
            case "gte":
                guard let left = FBValue.double(actual), let right = FBValue.double(expected), left >= right else { return false }
            case "lt":
                guard let left = FBValue.double(actual), let right = FBValue.double(expected), left < right else { return false }
            case "lte":
                guard let left = FBValue.double(actual), let right = FBValue.double(expected), left <= right else { return false }
            case "contains":
                if !FBValue.string(actual).contains(FBValue.string(expected)) { return false }
            default:
                return false
            }
        }
        return true
    }

    private func same(_ lhs: Any?, _ rhs: Any?) -> Bool {
        if FBValue.isNull(lhs) && FBValue.isNull(rhs) { return true }
        if FBValue.isNull(lhs) || FBValue.isNull(rhs) { return false }
        if let left = FBValue.double(lhs), let right = FBValue.double(rhs), lhs is NSNumber || lhs is Int || lhs is Double,
           rhs is NSNumber || rhs is Int || rhs is Double {
            return left == right
        }
        return FBValue.string(lhs) == FBValue.string(rhs)
    }

    private func dispatchError(_ error: Error) {
        dispatchMain { self.onErrorHandler?(error) }
    }

    private func dispatchMain(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }
}

public typealias FBLiveQuery<T: FreelyObject> = FreelyLiveQuery<T>
