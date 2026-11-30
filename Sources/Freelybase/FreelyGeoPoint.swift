import Foundation

public enum DistanceUnit {
    case kilometers
    case miles
    case radians
}

/// 地理坐标。纬度 -90...90，经度 -180...180。
public final class FreelyGeoPoint: NSObject, Equatable {
    public let latitude: Double
    public let longitude: Double

    public init(_ latitude: Double, _ longitude: Double) {
        precondition((-90.0...90.0).contains(latitude), "纬度必须在 -90.0 到 90.0 之间，当前值: \(latitude)")
        precondition((-180.0...180.0).contains(longitude), "经度必须在 -180.0 到 180.0 之间，当前值: \(longitude)")
        self.latitude = latitude
        self.longitude = longitude
        super.init()
    }

    public func distanceTo(_ other: FreelyGeoPoint, unit: DistanceUnit = .kilometers) -> Double {
        let radius: Double
        switch unit {
        case .kilometers: radius = 6371
        case .miles: radius = 3959
        case .radians: radius = 1
        }
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLat = (other.latitude - latitude) * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    public func toMap() -> [String: Double] {
        ["latitude": latitude, "longitude": longitude]
    }

    public override var description: String {
        "FreelyGeoPoint(lat=\(latitude), lon=\(longitude))"
    }

    public static func == (lhs: FreelyGeoPoint, rhs: FreelyGeoPoint) -> Bool {
        lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? FreelyGeoPoint else { return false }
        return latitude == other.latitude && longitude == other.longitude
    }

    public override var hash: Int {
        latitude.hashValue ^ longitude.hashValue
    }

    public static func fromMap(_ data: [String: Any]) -> FreelyGeoPoint? {
        guard let latitude = FBValue.double(data["latitude"]),
              let longitude = FBValue.double(data["longitude"]),
              (-90.0...90.0).contains(latitude),
              (-180.0...180.0).contains(longitude) else {
            return nil
        }
        return FreelyGeoPoint(latitude, longitude)
    }

    public static func fromString(_ text: String) -> FreelyGeoPoint? {
        let parts = text.split(separator: ",")
        guard parts.count == 2,
              let latitude = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let longitude = Double(parts[1].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        guard (-90.0...90.0).contains(latitude), (-180.0...180.0).contains(longitude) else {
            return nil
        }
        return FreelyGeoPoint(latitude, longitude)
    }
}

public typealias FBGeoPoint = FreelyGeoPoint
