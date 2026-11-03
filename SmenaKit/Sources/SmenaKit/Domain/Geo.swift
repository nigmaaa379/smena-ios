import Foundation

public enum Geo {
    public static let earthRadiusMeters = 6_371_000.0

    /// Расстояние по формуле гаверсинусов (та же формула, что на сервере), в метрах.
    public static func distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let radians = Double.pi / 180
        let dLat = (lat2 - lat1) * radians
        let dLon = (lon2 - lon1) * radians
        let a = pow(sin(dLat / 2), 2) + cos(lat1 * radians) * cos(lat2 * radians) * pow(sin(dLon / 2), 2)
        return 2 * earthRadiusMeters * asin(min(1, sqrt(a)))
    }
}
