import Foundation

/// 数据表对应的对象。自定义模型继承此类，字段使用 `@objc dynamic`，才能在保存和读取时被识别。
///
/// ```swift
/// final class Post: FreelyObject {
///     override class var defaultTableName: String { "Post" }
///     @objc dynamic var title: String = ""
/// }
/// ```
open class FreelyObject: NSObject {
    open class var defaultTableName: String { "" }

    public let tableName: String
    public var objectId: String = ""
    public internal(set) var createdAt: String = ""
    public internal(set) var updatedAt: String = ""
    public var data: [String: Any] = [:]

    static let baseFieldNames: Set<String> = [
        "objectId", "createdAt", "updatedAt", "tableName", "data", "password"
    ]

    public required override init() {
        let custom = Self.defaultTableName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tableName = custom.isEmpty ? String(describing: Self.self) : custom
        super.init()
    }

    public init(_ tableName: String) {
        self.tableName = tableName
        super.init()
    }

    @discardableResult
    public func save<T: FreelyObject>() -> FreelyCall<T> {
        freelyCall {
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(self.tableName)",
                body: ["data": self.toDataMap()]
            )
            self.fillFromResponse(response)
            guard let saved = self as? T else {
                throw FreelyException("对象类型不匹配", statusCode: FreelyException.INVALID_PARAMETER)
            }
            return saved
        }
    }

    @discardableResult
    public func fetch<T: FreelyObject>() -> FreelyCall<T> {
        freelyCall {
            if self.objectId.isEmpty {
                throw FreelyException(
                    "objectId 为空，请先调用 save() 或通过查询获取对象",
                    statusCode: FreelyException.INVALID_PARAMETER
                )
            }
            let response = try await HttpClient.get(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(self.tableName)/\(self.objectId)"
            )
            self.fillFromResponse(response)
            guard let fetched = self as? T else {
                throw FreelyException("对象类型不匹配", statusCode: FreelyException.INVALID_PARAMETER)
            }
            return fetched
        }
    }

    @discardableResult
    public func update<T: FreelyObject>() -> FreelyCall<T> {
        freelyCall {
            if self.objectId.isEmpty {
                throw FreelyException(
                    "objectId 为空，请先调用 save() 或通过查询获取对象",
                    statusCode: FreelyException.INVALID_PARAMETER
                )
            }
            var snapshot: [String: Any]?
            if self.hasRelationValue() {
                let current = try await HttpClient.get(
                    "/public/apps/\(Freelybase.shared.appKey)/classes/\(self.tableName)/\(self.objectId)"
                )
                snapshot = current["data"] as? [String: Any]
            }
            let response = try await HttpClient.put(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(self.tableName)/\(self.objectId)",
                body: ["data": self.toDataMap(relationSnapshot: snapshot)]
            )
            self.fillFromResponse(response)
            guard let updated = self as? T else {
                throw FreelyException("对象类型不匹配", statusCode: FreelyException.INVALID_PARAMETER)
            }
            return updated
        }
    }

    public func delete() -> FreelyCall<Void> {
        freelyCall {
            if self.objectId.isEmpty {
                throw FreelyException(
                    "objectId 为空，请先调用 save() 或通过查询获取对象",
                    statusCode: FreelyException.INVALID_PARAMETER
                )
            }
            _ = try await HttpClient.delete(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(self.tableName)/\(self.objectId)"
            )
            self.objectId = ""
        }
    }

    public static func saveAll<T: FreelyObject>(_ items: [T]) -> FreelyCall<[T]> {
        freelyCall {
            try Freelybase.shared.requireInitialized()
            if items.isEmpty { return [] }
            let table = items[0].tableName
            guard items.allSatisfy({ $0.tableName == table }) else {
                throw FreelyException("saveAll 仅支持同一张表的对象列表", statusCode: FreelyException.INVALID_PARAMETER)
            }
            let payload = items.map { ["data": $0.toDataMap()] }
            let response = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(table)/batch/create",
                body: ["items": payload]
            )
            let rows = (response["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            for index in 0..<min(items.count, rows.count) {
                items[index].fillFromResponse(rows[index])
            }
            return items
        }
    }

    public static func updateAll<T: FreelyObject>(_ items: [T]) -> FreelyCall<[T]> {
        freelyCall {
            try Freelybase.shared.requireInitialized()
            if items.isEmpty { return [] }
            let table = items[0].tableName
            guard items.allSatisfy({ $0.tableName == table }) else {
                throw FreelyException("updateAll 仅支持同一张表的对象列表", statusCode: FreelyException.INVALID_PARAMETER)
            }
            for item in items where item.objectId.isEmpty {
                throw FreelyException(
                    "objectId 为空，请先调用 save() 或通过查询获取对象",
                    statusCode: FreelyException.INVALID_PARAMETER
                )
            }
            let payload = items.map { ["object_id": $0.objectId, "data": $0.toDataMap()] as [String: Any] }
            let response = try await HttpClient.put(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(table)/batch/update",
                body: ["items": payload]
            )
            let rows = (response["items"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            var rowMap: [String: [String: Any]] = [:]
            for row in rows {
                let id = FBValue.string(row["object_id"])
                if !id.isEmpty { rowMap[id] = row }
            }
            for item in items {
                if let row = rowMap[item.objectId] {
                    item.fillFromResponse(row)
                }
            }
            return items
        }
    }

    public static func deleteAll(_ items: [FreelyObject]) -> FreelyCall<Void> {
        freelyCall {
            try Freelybase.shared.requireInitialized()
            if items.isEmpty { return }
            let table = items[0].tableName
            guard items.allSatisfy({ $0.tableName == table }) else {
                throw FreelyException("deleteAll 仅支持同一张表的对象列表", statusCode: FreelyException.INVALID_PARAMETER)
            }
            for item in items where item.objectId.isEmpty {
                throw FreelyException(
                    "objectId 为空，请先调用 save() 或通过查询获取对象",
                    statusCode: FreelyException.INVALID_PARAMETER
                )
            }
            _ = try await HttpClient.post(
                "/public/apps/\(Freelybase.shared.appKey)/classes/\(table)/batch/delete",
                body: ["object_ids": items.map(\.objectId)]
            )
            items.forEach { $0.objectId = "" }
        }
    }

    func toDataMap(relationSnapshot: [String: Any]? = nil) -> [String: Any] {
        var map: [String: Any] = [:]
        for (name, raw) in fbMirrorChildren(self) {
            if Self.baseFieldNames.contains(name) || name.hasPrefix("_") { continue }
            let kind = FieldType.kind(of: raw)
            guard let value = fbUnwrap(raw) else { continue }
            if let encoded = encode(value, kind: kind, name: name, snapshot: relationSnapshot) {
                map[name] = encoded
            }
        }
        for (key, value) in data {
            if map[key] != nil || Self.baseFieldNames.contains(key) { continue }
            if let encoded = encodePlain(value) {
                map[key] = encoded
            }
        }
        return map
    }

    func fillFromResponse(_ response: [String: Any]) {
        if response["object_id"] != nil {
            objectId = FBValue.string(response["object_id"])
        }
        if response["created_at"] != nil {
            createdAt = FBValue.string(response["created_at"])
        }
        if response["updated_at"] != nil {
            updatedAt = FBValue.string(response["updated_at"])
        }
        guard let dataMap = response["data"] as? [String: Any] else { return }
        data = dataMap
        var fields: [String: Any] = [:]
        for (name, value) in fbMirrorChildren(self) {
            fields[name] = value
        }
        for (key, raw) in dataMap {
            guard let current = fields[key] else { continue }
            assign(key, raw: raw, current: current)
        }
    }

    private func hasRelationValue() -> Bool {
        fbMirrorChildren(self).contains { fbUnwrap($0.1) is FreelyRelation }
    }

    private func encode(_ value: Any, kind: FieldKind, name: String, snapshot: [String: Any]?) -> Any? {
        switch kind {
        case .file:
            return (value as? FreelyFile)?.path
        case .geo:
            return (value as? FreelyGeoPoint)?.toMap()
        case .relation:
            guard let relation = value as? FreelyRelation else { return nil }
            return relation.resolvedIds(useSnapshot: snapshot != nil, existing: snapshot?[name])
        case .pointer:
            guard let object = value as? FreelyObject else { return nil }
            return object.objectId.isEmpty ? NSNull() : object.objectId
        case .objectArray:
            return collectionObjectIds(value)
        case .plain:
            return encodePlain(value)
        }
    }

    private func encodePlain(_ value: Any) -> Any? {
        if value is NSNull { return nil }
        if let file = value as? FreelyFile { return file.path }
        if let geo = value as? FreelyGeoPoint { return geo.toMap() }
        if let relation = value as? FreelyRelation {
            return relation.resolvedIds(useSnapshot: false, existing: nil)
        }
        if let object = value as? FreelyObject {
            return object.objectId.isEmpty ? nil : object.objectId
        }
        if let date = value as? Date { return FBDate.string(date) }
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .collection {
            return mirror.children.compactMap { encodePlain($0.value) }
        }
        if mirror.displayStyle == .dictionary {
            var dict: [String: Any] = [:]
            for child in mirror.children {
                let pair = Mirror(reflecting: child.value)
                let parts = pair.children.map(\.value)
                if parts.count == 2, let key = parts[0] as? String, let encoded = encodePlain(parts[1]) {
                    dict[key] = encoded
                }
            }
            return dict
        }
        return value
    }

    private func collectionObjectIds(_ value: Any) -> [String] {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .collection else { return [] }
        var ids: [String] = []
        for child in mirror.children {
            if let object = child.value as? FreelyObject {
                if !object.objectId.isEmpty { ids.append(object.objectId) }
            } else if let file = child.value as? FreelyFile {
                ids.append(file.path)
            }
        }
        return ids
    }

    private func assign(_ key: String, raw: Any, current: Any) {
        switch FieldType.kind(of: current) {
        case .file:
            let path = FBValue.string(raw)
            if !path.isEmpty { setField(key, FreelyFile.fromPath(path), current: current) }
        case .geo:
            if let map = raw as? [String: Any], let point = FreelyGeoPoint.fromMap(map) {
                setField(key, point, current: current)
            } else if let text = raw as? String, let point = FreelyGeoPoint.fromString(text) {
                setField(key, point, current: current)
            }
        case .relation:
            let relation = (fbUnwrap(current) as? FreelyRelation) ?? FreelyRelation()
            relation.replaceItems(parseObjects(raw, type: relation.itemType))
            setField(key, relation, current: current)
        case .pointer(let typeName):
            guard let type = ClassLookup.freelyType(typeName) else { return }
            if let text = raw as? String {
                if let existing = fbUnwrap(current) as? FreelyObject {
                    existing.objectId = text
                    setField(key, existing, current: current)
                } else {
                    let created = type.init()
                    created.objectId = text
                    setField(key, created, current: current)
                }
            } else if let map = raw as? [String: Any] {
                let object = (fbUnwrap(current) as? FreelyObject) ?? type.init()
                object.fillFromResponse(Self.wrapObject(map))
                setField(key, object, current: current)
            }
        case .objectArray(let typeName):
            guard let type = ClassLookup.freelyType(typeName) else { return }
            setField(key, parseObjects(raw, type: type), current: current)
        case .plain:
            if raw is NSNull {
                setField(key, nil, current: current)
            } else {
                setField(key, raw, current: current)
            }
        }
    }

    private func parseObjects(_ raw: Any, type: FreelyObject.Type) -> [FreelyObject] {
        guard let list = raw as? [Any] else { return [] }
        var objects: [FreelyObject] = []
        for item in list {
            if let text = item as? String, !text.isEmpty {
                let object = type.init()
                object.objectId = text
                objects.append(object)
            } else if let map = item as? [String: Any] {
                let object = type.init()
                object.fillFromResponse(Self.wrapObject(map))
                objects.append(object)
            }
        }
        return objects
    }

    static func wrapObject(_ map: [String: Any]) -> [String: Any] {
        if map["data"] is [String: Any] { return map }
        var wrapped: [String: Any] = [:]
        if let id = map["object_id"] { wrapped["object_id"] = id }
        if let created = map["created_at"] { wrapped["created_at"] = created }
        if let updated = map["updated_at"] { wrapped["updated_at"] = updated }
        var payload: [String: Any] = [:]
        for (key, value) in map where !["object_id", "created_at", "updated_at"].contains(key) {
            payload[key] = value
        }
        wrapped["data"] = payload
        return wrapped
    }

    private func setField(_ key: String, _ value: Any?, current: Any) {
        let setterName = "set\(key.prefix(1).uppercased())\(key.dropFirst()):"
        guard responds(to: NSSelectorFromString(setterName)) else { return }
        if value == nil {
            let described = String(reflecting: Mirror(reflecting: current).subjectType)
            guard described.hasPrefix("Swift.Optional<") else { return }
            setValue(nil, forKey: key)
            return
        }
        if let number = value as? Int {
            setValue(NSNumber(value: number), forKey: key)
            return
        }
        if let number = value as? Int64 {
            setValue(NSNumber(value: number), forKey: key)
            return
        }
        if let number = value as? Double {
            setValue(NSNumber(value: number), forKey: key)
            return
        }
        if let flag = value as? Bool {
            setValue(NSNumber(value: flag), forKey: key)
            return
        }
        setValue(value, forKey: key)
    }
}
