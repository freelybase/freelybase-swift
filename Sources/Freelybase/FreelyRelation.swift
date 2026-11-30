import Foundation

/// 多对多关联的增量容器。`add` / `remove` 会在 `update()` 时与服务端已有 id 合并。
/// 直接替换整个列表时，使用 `[FreelyObject]` 数组字段即可。
public final class FreelyRelation: NSObject {
    public let itemType: FreelyObject.Type
    public private(set) var items: [FreelyObject]
    var adds: [FreelyObject] = []
    var removes: [FreelyObject] = []

    public init(itemType: FreelyObject.Type = FreelyObject.self) {
        self.itemType = itemType
        self.items = []
        super.init()
    }

    public func add(_ item: FreelyObject) {
        adds.append(item)
    }

    public func remove(_ item: FreelyObject) {
        removes.append(item)
    }

    public func getItems() -> [FreelyObject] {
        items
    }

    func replaceItems(_ list: [FreelyObject]) {
        items = list
        adds.removeAll()
        removes.removeAll()
    }

    func resolvedIds(useSnapshot: Bool, existing raw: Any?) -> [String] {
        var ordered: [String] = []
        var seen = Set<String>()
        func append(_ id: String) {
            guard !id.isEmpty, !seen.contains(id) else { return }
            seen.insert(id)
            ordered.append(id)
        }
        func remove(_ id: String) {
            guard !id.isEmpty else { return }
            seen.remove(id)
            ordered.removeAll { $0 == id }
        }

        if useSnapshot {
            if let raw {
                for id in Self.ids(from: raw) {
                    append(id)
                }
            }
        } else {
            for item in items {
                append(item.objectId)
            }
        }
        for item in adds {
            append(item.objectId)
        }
        for item in removes {
            remove(item.objectId)
        }
        return ordered
    }

    static func ids(from raw: Any) -> [String] {
        guard let list = raw as? [Any] else { return [] }
        var ids: [String] = []
        for item in list {
            if let text = item as? String, !text.isEmpty {
                ids.append(text)
            } else if let map = item as? [String: Any] {
                let id = FBValue.string(map["object_id"])
                if !id.isEmpty { ids.append(id) }
            }
        }
        return ids
    }
}
