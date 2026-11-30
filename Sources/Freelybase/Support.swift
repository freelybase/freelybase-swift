import Foundation
import ObjectiveC
import Darwin

enum FBLog {
    static func debug(_ message: String) {
        guard Freelybase.debugEnabled else { return }
        print("[Freelybase] \(message)")
    }

    static func error(_ message: String) {
        guard Freelybase.debugEnabled else { return }
        print("[Freelybase] ERROR \(message)")
    }
}

enum FBJSON {
    static func data(from object: Any) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw FreelyException("请求体不是有效 JSON", statusCode: FreelyException.INVALID_PARAMETER)
        }
        return try JSONSerialization.data(withJSONObject: object)
    }

    static func string(from object: Any) throws -> String {
        let data = try self.data(from: object)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    static func object(from data: Data) -> Any? {
        guard !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    static func dictionary(from data: Data) -> [String: Any] {
        (object(from: data) as? [String: Any]) ?? [:]
    }

    static func stable(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return String(describing: object)
        }
        return text
    }

    static func stringify(_ value: Any) -> String {
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: value)
    }
}

enum FBValue {
    static func string(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return String(describing: value)
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    static func int64(_ value: Any?) -> Int64? {
        if let number = value as? Int64 { return number }
        if let number = value as? Int { return Int64(number) }
        if let number = value as? NSNumber { return number.int64Value }
        if let text = value as? String { return Int64(text) }
        return nil
    }

    static func double(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? Float { return Double(number) }
        if let number = value as? Int { return Double(number) }
        if let number = value as? Int64 { return Double(number) }
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    static func bool(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return text == "true" || text == "1" }
        return false
    }

    static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    static func array(_ value: Any?) -> [Any]? {
        value as? [Any]
    }

    static func isNull(_ value: Any?) -> Bool {
        value == nil || value is NSNull
    }
}

enum FBDate {
    private static let lock = NSLock()
    private static let iso: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return formatter
    }()

    static func string(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return iso.string(from: date)
    }

    static func parse(_ text: String) -> Date? {
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
            "yyyy-MM-dd'T'HH:mm:ss'Z'",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss"
        ]
        lock.lock()
        defer { lock.unlock() }
        let original = iso.dateFormat
        defer { iso.dateFormat = original }
        for format in formats {
            iso.dateFormat = format
            if let date = iso.date(from: text) { return date }
        }
        return nil
    }
}

enum ClassLookup {
    private static let lock = NSLock()
    private static var cache: [String: AnyClass] = [:]

    static func find(_ name: String) -> AnyClass? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        if let cached = cache[trimmed] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        if let direct = NSClassFromString(trimmed) {
            store(trimmed, direct)
            return direct
        }
        let short = trimmed.split(separator: ".").last.map(String.init) ?? trimmed
        if short != trimmed, let direct = NSClassFromString(short) {
            store(trimmed, direct)
            return direct
        }

        var count: UInt32 = 0
        guard let list = objc_copyClassList(&count) else { return nil }
        defer { free(UnsafeMutableRawPointer(list)) }
        for index in 0..<Int(count) {
            let cls: AnyClass = list[index]
            let full = NSStringFromClass(cls)
            if full == trimmed || full == short || full.hasSuffix(".\(short)") {
                store(trimmed, cls)
                return cls
            }
        }
        return nil
    }

    static func freelyType(_ name: String) -> FreelyObject.Type? {
        guard let cls = find(name) else { return nil }
        return asFreelyType(cls)
    }

    static func asFreelyType(_ cls: AnyClass) -> FreelyObject.Type? {
        var current: AnyClass? = cls
        while let type = current {
            if type == FreelyObject.self {
                return cls as? FreelyObject.Type
            }
            current = class_getSuperclass(type)
        }
        return nil
    }

    private static func store(_ name: String, _ cls: AnyClass) {
        lock.lock()
        cache[name] = cls
        lock.unlock()
    }
}

enum FieldKind {
    case file
    case geo
    case relation
    case pointer(String)
    case objectArray(String)
    case plain
}

enum FieldType {
    static func kind(of value: Any) -> FieldKind {
        let described = String(reflecting: Mirror(reflecting: value).subjectType)
        return kind(described: described)
    }

    static func kind(described raw: String) -> FieldKind {
        let name = stripOptional(raw)
        if isNamed(name, "FreelyFile") { return .file }
        if isNamed(name, "FreelyGeoPoint") { return .geo }
        if isNamed(name, "FreelyRelation") { return .relation }
        if name.hasPrefix("Swift.Array<"), name.hasSuffix(">") {
            let inner = stripOptional(String(name.dropFirst("Swift.Array<".count).dropLast()))
            if isNamed(inner, "FreelyFile") || isNamed(inner, "FreelyGeoPoint") || isNamed(inner, "FreelyRelation") {
                return .plain
            }
            if inner.hasPrefix("Swift.") { return .plain }
            if ClassLookup.freelyType(inner) != nil || inner.contains("Freely") {
                return .objectArray(inner)
            }
            if !inner.contains(".") {
                return .plain
            }
            return .objectArray(inner)
        }
        if name.hasPrefix("Swift.") { return .plain }
        if ClassLookup.freelyType(name) != nil {
            return .pointer(name)
        }
        return .plain
    }

    private static func stripOptional(_ name: String) -> String {
        var text = name
        let prefix = "Swift.Optional<"
        while text.hasPrefix(prefix), text.hasSuffix(">") {
            text = String(text.dropFirst(prefix.count).dropLast())
        }
        return text
    }

    private static func isNamed(_ name: String, _ type: String) -> Bool {
        name == type || name.hasSuffix(".\(type)")
    }
}

func fbUnwrap(_ value: Any) -> Any? {
    let mirror = Mirror(reflecting: value)
    guard mirror.displayStyle == .optional else { return value }
    return mirror.children.first?.value
}

func fbMirrorChildren(_ object: Any) -> [(String, Any)] {
    var result: [(String, Any)] = []
    var mirror: Mirror? = Mirror(reflecting: object)
    while let current = mirror {
        let typeName = String(reflecting: current.subjectType)
        if typeName == "Swift.NSObject" || typeName.hasSuffix(".NSObject") {
            break
        }
        for child in current.children {
            if let label = child.label {
                result.append((label, child.value))
            }
        }
        mirror = current.superclassMirror
    }
    return result
}
