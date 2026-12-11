import Foundation

/// WGS 84 degrees. The explicit labels at every call site keep the two axes unambiguous.
struct GeoPoint: Hashable, Codable, Sendable {
    let longitude: Double
    let latitude: Double
}

enum GeoRegionKind: String, Codable, Sendable {
    case country, prefecture
}

struct GeoPolygon: Sendable {
    let rings: [[GeoPoint]]
    let bounds: GeoBounds

    init(rings: [[GeoPoint]]) {
        self.rings = rings
        self.bounds = GeoBounds(points: rings.first ?? [])
    }

    func contains(_ point: GeoPoint) -> Bool {
        guard bounds.contains(point), let exterior = rings.first,
              Self.encloses(exterior, point) else { return false }
        return !rings.dropFirst().contains { Self.encloses($0, point) }
    }

    private static func encloses(_ ring: [GeoPoint], _ point: GeoPoint) -> Bool {
        guard var previous = ring.last else { return false }
        var inside = false
        for current in ring {
            if (current.latitude > point.latitude) != (previous.latitude > point.latitude) {
                let fraction = (point.latitude - current.latitude) / (previous.latitude - current.latitude)
                let cross = current.longitude + fraction * (previous.longitude - current.longitude)
                if point.longitude < cross { inside.toggle() }
            }
            previous = current
        }
        return inside
    }
}

struct GeoBounds: Sendable {
    let west: Double
    let east: Double
    let south: Double
    let north: Double

    init(points: [GeoPoint]) {
        var west = 180.0, east = -180.0, south = 90.0, north = -90.0
        for point in points {
            west = min(west, point.longitude)
            east = max(east, point.longitude)
            south = min(south, point.latitude)
            north = max(north, point.latitude)
        }
        self.west = west
        self.east = east
        self.south = south
        self.north = north
    }

    func contains(_ point: GeoPoint) -> Bool {
        west <= point.longitude && point.longitude <= east && south <= point.latitude && point.latitude <= north
    }
}

struct GeoRegion: Identifiable, Sendable {
    let id: String
    let name: String
    let englishName: String
    let countryID: String
    let continent: String
    let center: GeoPoint
    let kind: GeoRegionKind
    let subdivision: String?
    let polygons: [GeoPolygon]
    let coarsePolygons: [GeoPolygon]
}

struct GeoPlace: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let englishName: String
    let countryID: String
    let countryName: String
    let regionID: String
    let cityName: String?
    let coordinate: GeoPoint
    let continent: String
    let subdivision: String?

    var catalogCityID: String? {
        guard cityName?.isEmpty == false, id.hasPrefix("NE-") || id.hasPrefix("CN-") else { return nil }
        return id
    }
}
