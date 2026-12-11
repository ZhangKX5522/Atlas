import Foundation

/// Frames are counted before allocation. Little-endian signed coordinates have a 10⁻⁵ degree unit.
struct BoundaryReader {
    let bytes: UnsafeRawBufferPointer
    private var cursor = 0
    var isAtEnd: Bool { cursor == bytes.count }

    init(bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

    mutating func readHeader(expectedCount: Int) throws {
        guard try string(length: 8) == "ATLASG01" else { throw GeoCatalogError.incompatible }
        guard try count(maximum: 10_000) == expectedCount, expectedCount > 0 else { throw GeoCatalogError.invalidData }
    }

    mutating func readIdentifier(_ expected: String) throws {
        guard cursor < bytes.count else { throw GeoCatalogError.invalidData }
        let length = Int(bytes[cursor])
        cursor += 1
        guard try string(length: length) == expected else { throw GeoCatalogError.invalidData }
    }

    mutating func polygons() throws -> [GeoPolygon] {
        let count = try count(maximum: 100_000)
        var polygons: [GeoPolygon] = []
        for _ in 0..<count {
            let ringCount = try self.count(maximum: 20_000)
            var rings: [[GeoPoint]] = []
            for _ in 0..<ringCount {
                let pointCount = try self.count(maximum: 1_000_000)
                guard pointCount >= 4, pointCount <= (bytes.count - cursor) / 8 else { throw GeoCatalogError.invalidData }
                var points: [GeoPoint] = []
                points.reserveCapacity(pointCount)
                for _ in 0..<pointCount {
                    let longitude = Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor, as: Int32.self))
                    let latitude = Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor + 4, as: Int32.self))
                    cursor += 8
                    guard (-18_000_000...18_000_000).contains(longitude), (-9_000_000...9_000_000).contains(latitude) else {
                        throw GeoCatalogError.invalidData
                    }
                    points.append(GeoPoint(longitude: Double(longitude) / 100_000, latitude: Double(latitude) / 100_000))
                }
                guard points.first == points.last else { throw GeoCatalogError.invalidData }
                rings.append(points)
            }
            polygons.append(GeoPolygon(rings: rings))
        }
        return polygons
    }

    private mutating func count(maximum: Int) throws -> Int {
        guard bytes.count - cursor >= 4 else { throw GeoCatalogError.invalidData }
        let result = Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)))
        cursor += 4
        guard (1...maximum).contains(result) else { throw GeoCatalogError.invalidData }
        return result
    }

    private mutating func string(length: Int) throws -> String {
        guard length > 0, bytes.count - cursor >= length,
              let text = String(bytes: bytes[cursor..<(cursor + length)], encoding: .utf8) else {
            throw GeoCatalogError.invalidData
        }
        cursor += length
        return text
    }
}
