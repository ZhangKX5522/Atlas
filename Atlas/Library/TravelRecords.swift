import Foundation

struct Journey: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name = ""
    var notes = ""
    var createdAt = Date()
    var updatedAt = Date()
}

struct VisitPhoto: Identifiable, Codable, Hashable, Sendable {
    /// SHA-256 of the original file. The same original can be shared by several visits.
    var id: String
    var filename: String
}

struct Visit: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var placeName = ""
    var countryID = ""
    var countryName = ""
    var regionID = ""
    var city = ""
    /// The confirmed city stays the same when the user refines the position of an individual stop.
    var cityID: String?
    var latitude = 0.0
    var longitude = 0.0
    var arrival = TravelDay.today
    var departure: Date?
    var notes = ""
    var tags: [String] = []
    /// Keep the original journey first for existing editors and single-journey exports.
    var journeyID: UUID? {
        didSet {
            guard let journeyID else {
                additionalJourneyIDs = nil
                return
            }
            guard var others = additionalJourneyIDs, others.remove(journeyID) != nil else { return }
            if let oldValue { others.insert(oldValue) }
            additionalJourneyIDs = others.isEmpty ? nil : others
        }
    }
    private(set) var additionalJourneyIDs: Set<UUID>?
    var photos: [VisitPhoto] = []
    var createdAt = Date()
    var updatedAt = Date()

    var journeyIDs: Set<UUID> {
        get {
            var ids = additionalJourneyIDs ?? []
            if let journeyID { ids.insert(journeyID) }
            return ids
        }
        set {
            var others = newValue
            if let current = journeyID, others.remove(current) != nil {
                additionalJourneyIDs = others.isEmpty ? nil : others
                return
            }
            journeyID = others.min()
            if let journeyID { others.remove(journeyID) }
            additionalJourneyIDs = others.isEmpty ? nil : others
        }
    }

    static func chronological(_ lhs: Visit, _ rhs: Visit) -> Bool {
        if lhs.arrival != rhs.arrival { return lhs.arrival < rhs.arrival }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    var locationSummary: String {
        let parts = [countryName, city].filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }

    func duplicates(_ other: Visit) -> Bool {
        (journeyID == other.journeyID || !journeyIDs.isDisjoint(with: other.journeyIDs)) &&
        regionID == other.regionID &&
        placeName.localizedCaseInsensitiveCompare(other.placeName) == .orderedSame &&
        city.localizedCaseInsensitiveCompare(other.city) == .orderedSame &&
        latitude == other.latitude && longitude == other.longitude &&
        arrival == other.arrival && departure == other.departure &&
        notes == other.notes && Set(tags) == Set(other.tags) &&
        Set(photos.map(\.id)) == Set(other.photos.map(\.id))
    }
}

enum TravelDay {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    static var today: Date {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        var values = local.dateComponents([.year, .month, .day], from: Date())
        values.hour = 12
        return calendar.date(from: values) ?? Date()
    }

    static func normalized(_ value: Date) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: value)
        parts.hour = 12
        return calendar.date(from: parts) ?? value
    }
}

enum LibraryError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case let .message(text): return text }
    }
}

struct PreparedPhoto: Sendable {
    let photo: VisitPhoto
    let data: Data
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum RecordValidation {
    static func visit(_ value: Visit) throws -> Visit {
        var v = value
        if let additional = v.additionalJourneyIDs {
            guard let primary = v.journeyID, !additional.contains(primary), !additional.isEmpty else {
                throw LibraryError.message("到访记录的旅行归属无效。")
            }
        }
        v.placeName = v.placeName.trimmed
        v.regionID = v.regionID.trimmed
        v.countryID = v.countryID.trimmed
        v.countryName = v.countryName.trimmed
        v.city = v.city.trimmed
        v.cityID = v.city.isEmpty ? nil : v.cityID?.trimmed
        if v.cityID == "" { v.cityID = nil }
        guard (v.cityID?.count ?? 0) <= 100 else { throw LibraryError.message("城市编号过长。") }
        guard !v.placeName.isEmpty, !v.countryID.isEmpty, !v.countryName.isEmpty, !v.regionID.isEmpty else {
            throw LibraryError.message("请从地点目录或地图明确选择所属区域，并填写地点名称。")
        }
        guard [v.placeName, v.countryName, v.city].allSatisfy({ $0.count <= 200 }),
              v.countryID.count <= 40, v.regionID.count <= 100,
              v.notes.count <= 100_000 else { throw LibraryError.message("地点名称或手记过长。") }
        // Current country keys and mainland administrative keys have explicit authorities.
        // A retired key remains a historical identifier; never infer a replacement from its name.
        let asciiUpper = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let countryKey = v.regionID.count == 3 && v.regionID.allSatisfy(asciiUpper.contains)
        if (countryKey && v.regionID != v.countryID) || (v.regionID.hasPrefix("CN-") && v.countryID != "CHN") {
            throw LibraryError.message("区域编号与所属国家不一致，请核对备份或重新选择地点。")
        }
        guard (-90...90).contains(v.latitude), (-180...180).contains(v.longitude) else {
            throw LibraryError.message("经纬度超出有效范围。")
        }
        guard validDate(v.arrival), v.departure.map(validDate) ?? true,
              validDate(v.createdAt), validDate(v.updatedAt) else { throw LibraryError.message("记录日期超出支持的范围。") }
        v.arrival = TravelDay.normalized(v.arrival)
        v.departure = v.departure.map(TravelDay.normalized)
        if let end = v.departure, end < v.arrival { throw LibraryError.message("离开日期应在到访日期当天或之后。") }
        var seen = Set<String>()
        v.tags = v.tags.map(\.trimmed).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        guard v.tags.count <= 40, v.tags.allSatisfy({ $0.count <= 80 }) else { throw LibraryError.message("每次到访最多保留 40 个标签，每个标签最长 80 字。") }
        guard v.photos.count <= PhotoAsset.maximumCount,
              Set(v.photos.map(\.id)).count == v.photos.count else { throw LibraryError.message("照片数量超出限制，或同一张照片被重复加入。") }
        let hex = Set("0123456789abcdef")
        guard v.photos.allSatisfy({ $0.id.count == 64 && $0.id.allSatisfy(hex.contains) &&
            !$0.filename.trimmed.isEmpty && $0.filename.count <= 256 }) else {
            throw LibraryError.message("照片索引无效。")
        }
        return v
    }

    static func journey(_ value: Journey) throws -> Journey {
        var journey = value
        journey.name = journey.name.trimmed
        guard !journey.name.isEmpty, journey.name.count <= 200 else { throw LibraryError.message("请填写不超过 200 字的旅行名称。") }
        guard journey.notes.count <= 100_000, validDate(journey.createdAt), validDate(journey.updatedAt) else {
            throw LibraryError.message("旅行手记或记录日期无效。")
        }
        return journey
    }

    static func validDate(_ date: Date) -> Bool {
        date.timeIntervalSince1970.isFinite && (-62_135_596_800...253_402_300_799).contains(date.timeIntervalSince1970)
    }
}
