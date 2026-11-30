import Foundation

public enum CachePolicy {
    case networkOnly
    case cacheOnly
    case cacheElseNetwork
    case networkElseCache
}

final class QueryCache {
    private static var store: [String: (ts: TimeInterval, data: [Any])] = [:]
    private static let maxEntries = 50
    private static let lock = NSLock()

    static func clear() {
        lock.lock()
        store.removeAll()
        lock.unlock()
    }

    static func get(_ key: String, maxAgeMs: Int) -> [Any]? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = store[key] else { return nil }
        let age = Int((Date().timeIntervalSince1970 - entry.ts) * 1000)
        if age > maxAgeMs {
            store.removeValue(forKey: key)
            return nil
        }
        return entry.data
    }

    static func put(_ key: String, data: [Any]) {
        lock.lock()
        defer { lock.unlock() }
        if store.count >= maxEntries, let oldest = store.min(by: { $0.value.ts < $1.value.ts })?.key {
            store.removeValue(forKey: oldest)
        }
        store[key] = (Date().timeIntervalSince1970, data)
    }
}

public final class FreelyQuery<T: FreelyObject> {
    private let type: T.Type
    private let tableName: String
    private var andConditions: [[String: Any]] = []
    private var orConditions: [[String: Any]] = []
    private var orderByField: String?
    private var skipValue = 0
    private var limitValue = 100
    private var keys: [String]?
    private var includeFields: [String]?
    private var related: (field: String, parent: FreelyObject)?
    private var policy: CachePolicy = .networkOnly
    private var maxAgeMs = 5 * 60 * 1000

    public init(_ type: T.Type = T.self) {
        self.type = type
        self.tableName = type.init().tableName
    }

    @discardableResult
    public func equalTo(_ field: String, _ value: Any?) -> FreelyQuery<T> { and(field, "eq", value) }
    @discardableResult
    public func notEqualTo(_ field: String, _ value: Any?) -> FreelyQuery<T> { and(field, "ne", value) }
    @discardableResult
    public func greaterThan(_ field: String, _ value: Any?) -> FreelyQuery<T> { and(field, "gt", value) }
    @discardableResult
    public func greaterThanOrEqual(_ field: String, _ value: Any?) -> FreelyQuery<T> { and(field, "gte", value) }
    @discardableResult
    public func lessThan(_ field: String, _ value: Any?) -> FreelyQuery<T> { and(field, "lt", value) }
    @discardableResult
    public func lessThanOrEqual(_ field: String, _ value: Any?) -> FreelyQuery<T> { and(field, "lte", value) }

    @discardableResult
    public func exists(_ field: String) -> FreelyQuery<T> { and(field, "exists", nil) }
    @discardableResult
    public func notExists(_ field: String) -> FreelyQuery<T> { and(field, "nexists", nil) }

    @discardableResult
    public func contains(_ field: String, _ value: String) -> FreelyQuery<T> { and(field, "contains", value) }
    @discardableResult
    public func startsWith(_ field: String, _ value: String) -> FreelyQuery<T> { and(field, "startswith", value) }
    @discardableResult
    public func endsWith(_ field: String, _ value: String) -> FreelyQuery<T> { and(field, "endswith", value) }
    @discardableResult
    public func matches(_ field: String, _ regex: String) -> FreelyQuery<T> { and(field, "regex", regex) }

    @discardableResult
    public func containedIn(_ field: String, _ values: [Any]) -> FreelyQuery<T> { and(field, "in", values) }
    @discardableResult
    public func notContainedIn(_ field: String, _ values: [Any]) -> FreelyQuery<T> { and(field, "nin", values) }

    @discardableResult
    public func atTime(_ field: String, _ date: Date) -> FreelyQuery<T> { and(field, "eq", FBDate.string(date)) }
    @discardableResult
    public func notAtTime(_ field: String, _ date: Date) -> FreelyQuery<T> { and(field, "ne", FBDate.string(date)) }
    @discardableResult
    public func before(_ field: String, _ date: Date) -> FreelyQuery<T> { and(field, "lt", FBDate.string(date)) }
    @discardableResult
    public func beforeOrAt(_ field: String, _ date: Date) -> FreelyQuery<T> { and(field, "lte", FBDate.string(date)) }
    @discardableResult
    public func after(_ field: String, _ date: Date) -> FreelyQuery<T> { and(field, "gt", FBDate.string(date)) }
    @discardableResult
    public func afterOrAt(_ field: String, _ date: Date) -> FreelyQuery<T> { and(field, "gte", FBDate.string(date)) }

    @discardableResult
    public func between(_ field: String, _ from: Date, _ to: Date) -> FreelyQuery<T> {
        _ = and(field, "gte", FBDate.string(from))
        _ = and(field, "lte", FBDate.string(to))
        return self
    }

    @discardableResult
    public func notBetween(_ field: String, _ from: Date, _ to: Date) -> FreelyQuery<T> {
        _ = orWhere(field, "lt", FBDate.string(from))
        _ = orWhere(field, "gt", FBDate.string(to))
        return self
    }

    @discardableResult
    public func near(_ field: String, _ point: FreelyGeoPoint) -> FreelyQuery<T> {
        and(field, "near", point.toMap())
    }

    @discardableResult
    public func withinKilometers(_ field: String, _ point: FreelyGeoPoint, _ maxKm: Double) -> FreelyQuery<T> {
        and(field, "within_km", ["point": point.toMap(), "distance": maxKm])
    }

    @discardableResult
    public func withinMiles(_ field: String, _ point: FreelyGeoPoint, _ maxMiles: Double) -> FreelyQuery<T> {
        and(field, "within_miles", ["point": point.toMap(), "distance": maxMiles])
    }

    @discardableResult
    public func withinGeoBox(_ field: String, _ southwest: FreelyGeoPoint, _ northeast: FreelyGeoPoint) -> FreelyQuery<T> {
        and(field, "within_box", ["southwest": southwest.toMap(), "northeast": northeast.toMap()])
    }

    public func matchesQuery<S: FreelyObject>(_ field: String, _ subQuery: FreelyQuery<S>) async throws -> FreelyQuery<T> {
        let rows = try await subQuery.select("objectId").find().awaitResult().getOrThrow()
        let ids = rows.map(\.objectId).filter { !$0.isEmpty }
        return containedIn(field, ids)
    }

    public func doesNotMatchQuery<S: FreelyObject>(_ field: String, _ subQuery: FreelyQuery<S>) async throws -> FreelyQuery<T> {
        let rows = try await subQuery.select("objectId").find().awaitResult().getOrThrow()
        let ids = rows.map(\.objectId).filter { !$0.isEmpty }
        return notContainedIn(field, ids)
    }

    @discardableResult
    public func or(_ block: (FreelyQuery<T>) -> Void) -> FreelyQuery<T> {
        let sub = FreelyQuery(type)
        block(sub)
        orConditions.append(contentsOf: sub.andConditions)
        return self
    }

    @discardableResult
    public func or(_ queries: [FreelyQuery<T>]) -> FreelyQuery<T> {
        for query in queries {
            orConditions.append(contentsOf: query.andConditions)
            orConditions.append(contentsOf: query.orConditions)
        }
        return self
    }

    @discardableResult
    public func and(_ queries: [FreelyQuery<T>]) -> FreelyQuery<T> {
        for query in queries {
            andConditions.append(contentsOf: query.andConditions)
            orConditions.append(contentsOf: query.orConditions)
        }
        return self
    }

    @discardableResult
    public func order(_ field: String) -> FreelyQuery<T> {
        orderByField = field
        return self
    }

    @discardableResult
    public func skip(_ count: Int) -> FreelyQuery<T> {
        skipValue = count
        return self
    }

    @discardableResult
    public func limit(_ count: Int) -> FreelyQuery<T> {
        limitValue = count
        return self
    }

    @discardableResult
    public func page(_ page: Int, _ pageSize: Int = 20) -> FreelyQuery<T> {
        limitValue = pageSize
        skipValue = max(0, page - 1) * pageSize
        return self
    }

    @discardableResult
    public func select(_ fields: String...) -> FreelyQuery<T> {
        keys = fields
        return self
    }

    @discardableResult
    public func select(_ fields: [String]) -> FreelyQuery<T> {
        keys = fields
        return self
    }

    @discardableResult
    public func include(_ fields: String...) -> FreelyQuery<T> {
        includeFields = fields
        return self
    }

    @discardableResult
    public func include(_ fields: [String]) -> FreelyQuery<T> {
        includeFields = fields
        return self
    }

    @discardableResult
    public func relatedTo(_ field: String, _ parent: FreelyObject) -> FreelyQuery<T> {
        related = (field, parent)
        return self
    }

    @discardableResult
    public func cachePolicy(_ policy: CachePolicy) -> FreelyQuery<T> {
        self.policy = policy
        return self
    }

    @discardableResult
    public func maxCacheAge(_ ms: Int) -> FreelyQuery<T> {
        maxAgeMs = ms
        return self
    }

    public func find() -> FreelyCall<[T]> {
        freelyCall { try await self.findInternal() }
    }

    public func count() -> FreelyCall<Int> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(self.tableName)/query",
                body: self.buildBody(countOnly: true)
            )
            return FBValue.int(response["count"]) ?? 0
        }
    }

    public func first() -> FreelyCall<T?> {
        freelyCall {
            let savedLimit = self.limitValue
            let savedSkip = self.skipValue
            self.limitValue = 1
            self.skipValue = 0
            defer {
                self.limitValue = savedLimit
                self.skipValue = savedSkip
            }
            return try await self.findInternal().first
        }
    }

    public func getObject(_ objectId: String) -> FreelyCall<T> {
        freelyCall {
            let response = try await HttpClient.get(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(self.tableName)/\(objectId)",
                params: self.getParams()
            )
            let object = self.type.init()
            object.fillFromResponse(response)
            return object
        }
    }

    func buildBody(countOnly: Bool = false) -> [String: Any] {
        var body: [String: Any] = [
            "skip": skipValue,
            "limit": limitValue,
            "count": countOnly
        ]
        if !andConditions.isEmpty { body["where"] = andConditions }
        if !orConditions.isEmpty { body["or_"] = orConditions }
        if let orderByField { body["order_by"] = orderByField }
        if let keys { body["keys"] = keys }
        if let includeFields { body["include"] = includeFields }
        return body
    }

    private func and(_ field: String, _ op: String, _ value: Any?) -> FreelyQuery<T> {
        var condition: [String: Any] = ["field": field, "op": op]
        if let value, let normalized = normalize(value) {
            condition["value"] = normalized
        }
        andConditions.append(condition)
        return self
    }

    private func orWhere(_ field: String, _ op: String, _ value: Any?) -> FreelyQuery<T> {
        var condition: [String: Any] = ["field": field, "op": op]
        if let value, let normalized = normalize(value) {
            condition["value"] = normalized
        }
        orConditions.append(condition)
        return self
    }

    private func normalize(_ value: Any) -> Any? {
        if let object = value as? FreelyObject {
            return object.objectId.isEmpty ? nil : object.objectId
        }
        if let list = value as? [Any] {
            return list.compactMap { item -> Any? in
                if let object = item as? FreelyObject {
                    return object.objectId.isEmpty ? nil : object.objectId
                }
                return item
            }
        }
        return value
    }

    private func findInternal() async throws -> [T] {
        if let related {
            return try await findRelated(related.field, parent: related.parent)
        }
        let key = "\(tableName):\(FBJSON.stable(buildBody()))"
        switch policy {
        case .cacheOnly:
            guard let cached = QueryCache.get(key, maxAgeMs: maxAgeMs) else {
                throw FreelyException("缓存未命中", statusCode: FreelyException.CACHE_MISS)
            }
            return parse(cached)
        case .cacheElseNetwork:
            if let cached = QueryCache.get(key, maxAgeMs: maxAgeMs) {
                return parse(cached)
            }
            return try await fetchAndCache(key)
        case .networkElseCache:
            do {
                return try await fetchAndCache(key)
            } catch {
                if let cached = QueryCache.get(key, maxAgeMs: Int.max) {
                    return parse(cached)
                }
                throw error
            }
        case .networkOnly:
            return try await fetchAndCache(key)
        }
    }

    private func findRelated(_ field: String, parent: FreelyObject) async throws -> [T] {
        if parent.objectId.isEmpty {
            throw FreelyException("objectId 为空", statusCode: FreelyException.INVALID_PARAMETER)
        }
        let response = try await HttpClient.get(
            "/public/apps/\(Freelybase.shared.appKey)/classes/\(parent.tableName)/\(parent.objectId)",
            params: ["include": field]
        )
        let data = response["data"] as? [String: Any] ?? [:]
        let raw = data[field]
        var all: [T] = []
        if let list = raw as? [Any] {
            for item in list {
                if let text = item as? String, !text.isEmpty {
                    let object = type.init()
                    object.objectId = text
                    all.append(object)
                } else if let map = item as? [String: Any] {
                    let object = type.init()
                    object.fillFromResponse(FreelyObject.wrapObject(map))
                    all.append(object)
                }
            }
        }
        let from = max(0, skipValue)
        let to = min(all.count, from + limitValue)
        if from >= to { return [] }
        return Array(all[from..<to])
    }

    private func fetchAndCache(_ key: String) async throws -> [T] {
        let response = try await HttpClient.post(
            "/public/apps/\(Freelybase.shared.appKey)/classes/\(tableName)/query",
            body: buildBody()
        )
        let raw = response["results"] as? [Any] ?? []
        QueryCache.put(key, data: raw)
        return parse(raw)
    }

    private func parse(_ raw: [Any]) -> [T] {
        raw.compactMap { item in
            guard let map = item as? [String: Any] else { return nil }
            let object = type.init()
            object.fillFromResponse(map)
            return object
        }
    }

    private func getParams() -> [String: String] {
        var params: [String: String] = [:]
        if let includeFields { params["include"] = includeFields.joined(separator: ",") }
        if let keys { params["keys"] = keys.joined(separator: ",") }
        return params
    }
}

public typealias FBQuery<T: FreelyObject> = FreelyQuery<T>
