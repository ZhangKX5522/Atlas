import Foundation

enum AtlasResources {
    #if SWIFT_PACKAGE
    static let bundle = Bundle.module
    #else
    static let bundle = Bundle.main
    #endif

    static func geographyURL(_ name: String, _ ext: String, in bundle: Bundle = bundle) throws -> URL {
        for folder in [nil, "Geography", "Resources/Geography"] as [String?] {
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: folder) { return url }
        }
        throw GeoCatalogError.missingResource(name + "." + ext)
    }
}

enum GeoCatalogError: LocalizedError {
    case missingResource(String)
    case incompatible
    case invalidData

    var errorDescription: String? {
        switch self {
        case .missingResource(let file): "离线地图缺少资源 \(file)。请重新安装 Atlas。"
        case .incompatible: "此版本的 Atlas 无法读取这套地图。"
        case .invalidData: "离线地图未通过完整性校验。请从安装包恢复应用。"
        }
    }
}

private struct RegionRecord: Decodable {
    let id: String
    let name: String
    let englishName: String
    let countryID: String
    let continent: String
    let kind: GeoRegionKind
    let center: GeoPoint
    let subdivision: String?
    let rank: Int
    let terms: [String]
}

private struct CityRecord: Decodable {
    let id: String
    let name: String
    let englishName: String
    let countryID: String
    let regionID: String
    let coordinate: GeoPoint
    let subdivision: String?
    let rank: Int
    let terms: [String]
}

private struct Gazetteer: Decodable {
    let version: Int
    let regions: [RegionRecord]
    let cities: [CityRecord]
}

/// Immutable once loaded. Call load off the main actor; lookups and rendering share the same copy.
final class GeoCatalog: Sendable {
    static let mapCredit = "Natural Earth · CTAmap v2 © Cheng, Xiao, Wang & Hu (2026) · CC BY 4.0 · adapted"
    static let mapCreditDetail = """
    World boundaries and populated places: Natural Earth (public domain), https://www.naturalearthdata.com/about/terms-of-use/.
    Mainland administrative boundaries: Cheng, R., Xiao, C., Wang, Y. & Hu, Y. (2026). CTAmap v2, https://doi.org/10.5281/zenodo.22179207.
    Licensed under CC BY 4.0, https://creativecommons.org/licenses/by/4.0/. Atlas clipped and simplified this January 2026 snapshot.
    """

    let countries: [GeoRegion]
    let prefectures: [GeoRegion]
    let regionsByID: [String: GeoRegion]

    private let citiesByPosition: [CityPosition: String]
    private let searchEntries: [SearchEntry]
    private let countryIndex: PolygonIndex
    private let prefectureIndex: PolygonIndex

    static func load(bundle: Bundle = AtlasResources.bundle) throws -> GeoCatalog {
        let index = try AtlasResources.geographyURL("AtlasGazetteer", "json", in: bundle)
        let boundary = try AtlasResources.geographyURL("AtlasBoundaries", "atlasgeo", in: bundle)
        return try GeoCatalog(metadata: Data(contentsOf: index, options: .mappedIfSafe),
                              geometry: Data(contentsOf: boundary, options: .mappedIfSafe))
    }

    init(metadata: Data, geometry: Data) throws {
        let gazetteer = try JSONDecoder().decode(Gazetteer.self, from: metadata)
        guard gazetteer.version == 1 else { throw GeoCatalogError.incompatible }
        let regions = try geometry.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [GeoRegion] in
            var reader = BoundaryReader(bytes: bytes)
            try reader.readHeader(expectedCount: gazetteer.regions.count)
            var resolved: [GeoRegion] = []
            resolved.reserveCapacity(gazetteer.regions.count)
            for record in gazetteer.regions {
                try reader.readIdentifier(record.id)
                let detailed = try reader.polygons()
                let coarse = try reader.polygons()
                resolved.append(GeoRegion(id: record.id, name: record.name, englishName: record.englishName,
                                          countryID: record.countryID, continent: record.continent, center: record.center,
                                          kind: record.kind, subdivision: record.subdivision,
                                          polygons: detailed, coarsePolygons: coarse))
            }
            guard reader.isAtEnd else { throw GeoCatalogError.invalidData }
            return resolved
        }

        var byID: [String: GeoRegion] = [:]
        for region in regions {
            guard region.center.isGeographic, byID.updateValue(region, forKey: region.id) == nil else {
                throw GeoCatalogError.invalidData
            }
        }
        let countries = regions.filter { $0.kind == .country }
        let prefectures = regions.filter { $0.kind == .prefecture }
        self.countries = countries
        self.prefectures = prefectures
        self.regionsByID = byID
        countryIndex = PolygonIndex(regions: countries)
        prefectureIndex = PolygonIndex(regions: prefectures)

        var entries: [SearchEntry] = []
        entries.reserveCapacity(regions.count + gazetteer.cities.count)
        for (region, record) in zip(regions, gazetteer.regions) {
            guard let country = byID[region.countryID], country.kind == .country else { throw GeoCatalogError.invalidData }
            let place = Self.place(for: region, countryName: country.name)
            entries.append(SearchEntry(place: place, terms: record.terms, rank: record.rank,
                                       country: country))
        }
        for city in gazetteer.cities {
            guard let country = byID[city.countryID], byID[city.regionID]?.countryID == country.id,
                  city.coordinate.isGeographic else { throw GeoCatalogError.invalidData }
            let place = GeoPlace(id: city.id, name: city.name, englishName: city.englishName,
                                 countryID: city.countryID, countryName: country.name, regionID: city.regionID,
                                 cityName: city.name, coordinate: city.coordinate, continent: country.continent,
                                 subdivision: city.subdivision)
            entries.append(SearchEntry(place: place, terms: city.terms, rank: city.rank, country: country))
        }
        var legacyIDs: [CityPosition: String] = [:]
        var ambiguous = Set<CityPosition>()
        for entry in entries {
            let place = entry.place
            guard let city = place.cityName else { continue }
            let key = CityPosition(country: place.countryID, name: city, coordinate: place.coordinate)
            if let previous = legacyIDs[key], previous != place.id { ambiguous.insert(key) }
            legacyIDs[key] = place.id
        }
        for key in ambiguous { legacyIDs.removeValue(forKey: key) }
        citiesByPosition = legacyIDs
        self.searchEntries = entries.sorted {
            ($0.rank, $0.place.englishName, $0.place.id) < ($1.rank, $1.place.englishName, $1.place.id)
        }
    }

    /// Reconciles older visit documents only when country, name and coordinate all match.
    func legacyCityID(country: String, name: String, coordinate: GeoPoint) -> String? {
        citiesByPosition[CityPosition(country: country, name: name, coordinate: coordinate)]
    }

    func place(for region: GeoRegion) -> GeoPlace {
        Self.place(for: region, countryName: regionsByID[region.countryID]?.name ?? region.countryID)
    }

    private static func place(for region: GeoRegion, countryName: String) -> GeoPlace {
        GeoPlace(id: region.id, name: region.name, englishName: region.englishName, countryID: region.countryID,
                 countryName: countryName, regionID: region.id, cityName: region.kind == .prefecture ? region.name : nil,
                 coordinate: region.center, continent: region.continent, subdivision: region.subdivision)
    }

    /// Exact terms, prefixes and substring matches are returned as candidates for explicit confirmation.
    /// Multi-word searches can include a state, province or country to distinguish homonyms.
    func search(_ query: String, limit: Int = 40) -> [GeoPlace] {
        guard limit > 0 else { return [] }
        let words = query.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" })
            .map { Self.fold(String($0)) }.filter { !$0.isEmpty }
        if words.isEmpty {
            return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? searchEntries.prefix(limit).map(\.place) : []
        }
        let joined = words.joined()
        var buckets = Array(repeating: [GeoPlace](), count: 4)
        for entry in searchEntries {
            let score: Int
            if entry.terms.contains(joined) { score = 0 }
            else if entry.terms.contains(where: { $0.hasPrefix(joined) }) { score = 1 }
            else if words.count > 1, words.contains(where: { entry.hasTerm(containing: $0) }),
                    words.allSatisfy({ entry.hasTerm(containing: $0) || entry.context.contains($0) }) { score = 2 }
            else if entry.hasTerm(containing: joined) { score = 3 }
            else { continue }
            if buckets[score].count < limit { buckets[score].append(entry.place) }
        }
        return Array(buckets.joined().prefix(limit))
    }

    func region(at point: GeoPoint, includingPrefectures: Bool = true) -> GeoRegion? {
        guard point.isGeographic else { return nil }
        if includingPrefectures, let match = prefectureIndex.region(at: point) { return match }
        return countryIndex.region(at: point)
    }

    fileprivate static func fold(_ value: String) -> String {
        let clean = value.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return clean.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

extension GeoPoint {
    var isGeographic: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

private struct SearchEntry: Sendable {
    let place: GeoPlace
    let terms: [String]
    let context: String
    let rank: Int

    init(place: GeoPlace, terms: [String], rank: Int, country: GeoRegion) {
        self.place = place
        self.terms = terms
        self.rank = rank
        let labels = [country.name, country.englishName, country.id, place.subdivision ?? ""]
        self.context = labels.map(GeoCatalog.fold).joined(separator: "|")
    }

    func hasTerm(containing text: String) -> Bool {
        terms.contains { $0.contains(text) }
    }
}

/// A five-degree cell maps to individual polygon parts rather than national bounding boxes. This
/// keeps e.g. overseas islands from making France a candidate for every hover across the Atlantic.
private struct PolygonIndex: Sendable {
    struct Part: Sendable {
        let region: Int
        let polygon: Int
    }

    let regions: [GeoRegion]
    let cells: [Int: [Part]]

    init(regions: [GeoRegion]) {
        self.regions = regions
        var cells: [Int: [Part]] = [:]
        for (regionIndex, region) in regions.enumerated() {
            for (polygonIndex, polygon) in region.polygons.enumerated() {
                let b = polygon.bounds
                let part = Part(region: regionIndex, polygon: polygonIndex)
                for y in Self.row(b.south)...Self.row(b.north) {
                    for x in Self.column(b.west)...Self.column(b.east) {
                        cells[y * 72 + x, default: []].append(part)
                    }
                }
            }
        }
        self.cells = cells
    }

    func region(at point: GeoPoint) -> GeoRegion? {
        let cell = Self.row(point.latitude) * 72 + Self.column(point.longitude)
        var result: Int?
        for part in cells[cell] ?? [] where regions[part.region].polygons[part.polygon].contains(point) {
            if let result, result != part.region { return nil }
            result = part.region
        }
        return result.map { regions[$0] }
    }

    static func column(_ longitude: Double) -> Int { min(71, max(0, Int(floor((longitude + 180) / 5)))) }
    static func row(_ latitude: Double) -> Int { min(35, max(0, Int(floor((latitude + 90) / 5)))) }
}

private struct CityPosition: Hashable, Sendable {
    let country: String
    let name: String
    let longitude: Int
    let latitude: Int

    init(country: String, name: String, coordinate: GeoPoint) {
        self.country = country
        self.name = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        longitude = Int((coordinate.longitude * 100_000).rounded())
        latitude = Int((coordinate.latitude * 100_000).rounded())
    }
}
