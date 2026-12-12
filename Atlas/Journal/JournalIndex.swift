import Foundation

extension Visit {
    func journeySummary(in journeys: [Journey]) -> String? {
        journeySummary(primaryName: journeys.first { $0.id == journeyID }?.name)
    }

    fileprivate func journeySummary(primaryName: String?) -> String? {
        guard let primaryName else { return nil }
        let count = journeyIDs.count
        return count > 1 ? "\(primaryName) 等 \(count) 段旅行" : primaryName
    }
}

struct PlaceGroup: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let regionID: String
    let visits: [Visit]
}

/// Build once per library revision. Scrubbing only combines up to twelve small sets.
struct AtlasMonth {
    var count = 0
    var latest: Visit?
    var regions: Set<String> = []
}

struct JournalIndex {
    let calendarMonths: [Int: [Int: AtlasMonth]]
    func through(year: Int, month: Int) -> AtlasMonth {
        guard let months = calendarMonths[year] else { return AtlasMonth() }
        var result = AtlasMonth()
        for m in stride(from: min(12, month), through: 1, by: -1) {
            guard let bucket = months[m] else { continue }
            result.count += bucket.count
            if result.latest == nil { result.latest = bucket.latest }
            result.regions.formUnion(bucket.regions)
        }
        return result
    }

    let timeline: [Visit]
    let visitedIDs: Set<String>
    let countries: [PlaceGroup]
    let cities: [PlaceGroup]
    let mainlandCities: Int
    let continents: [String: Int]
    let visitsByJourney: [UUID: [Visit]]
    let visitsByRegion: [String: [Visit]]
    let orderedJourneys: [Journey]
    let journeyByID: [UUID: Journey]
    let years: [Int]
    let routes: [AtlasRoute]
    let photosCount: Int

    init(visits: [Visit] = [], journeys: [Journey] = [], catalog: GeoCatalog? = nil) {
        timeline = visits.sorted { Visit.chronological($1, $0) }
        visitedIDs = Set(visits.map(\.regionID))
        visitsByRegion = Dictionary(grouping: timeline, by: \.regionID)
        let byCountry = Dictionary(grouping: timeline, by: \.countryID)
        countries = byCountry.compactMap { id, list in
            guard let v = list.first else { return nil }
            return PlaceGroup(
                id: id, name: v.countryName, subtitle: catalog?.regionsByID[id]?.continent ?? "",
                regionID: id, visits: list)
        }.sorted(by: Self.order)
        let cityGroups = Dictionary(grouping: timeline.filter { !$0.city.isEmpty }) { visit in
            if visit.countryID == "CHN", visit.regionID != "CHN" { return visit.regionID }
            let position = GeoPoint(longitude: visit.longitude, latitude: visit.latitude)
            if let cityID = visit.cityID
                ?? catalog?.legacyCityID(country: visit.countryID, name: visit.city, coordinate: position)
            {
                return visit.countryID + "|" + cityID
            }
            // For unlisted, manually entered places only, retain geographic disambiguation.
            return [
                visit.countryID,
                visit.city.folding(
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: Locale(identifier: "en_US_POSIX")),
                String(Int((visit.latitude * 10_000).rounded())),
                String(Int((visit.longitude * 10_000).rounded())),
            ].joined(separator: "|")
        }
        cities = cityGroups.compactMap { id, list in
            guard let v = list.first else { return nil }
            return PlaceGroup(
                id: id, name: v.city, subtitle: v.countryName, regionID: v.regionID, visits: list)
        }.sorted(by: Self.order)
        mainlandCities =
            Set(visits.filter { catalog?.regionsByID[$0.regionID]?.kind == .prefecture }.map(\.regionID))
            .count
        continents = Dictionary(grouping: countries.filter { !$0.subtitle.isEmpty }, by: \.subtitle)
            .mapValues(\.count)
        // A stop can be in more than one journal. Only expand the membership
        // here, after computing the timeline and regional statistics once.
        var grouped: [UUID: [Visit]] = [:]
        for visit in timeline.reversed() {
            for id in visit.journeyIDs { grouped[id, default: []].append(visit) }
        }
        visitsByJourney = grouped
        journeyByID = Dictionary(uniqueKeysWithValues: journeys.map { ($0.id, $0) })
        orderedJourneys = journeys.sorted {
            let a = grouped[$0.id]?.first?.arrival ?? $0.createdAt
            let b = grouped[$1.id]?.first?.arrival ?? $1.createdAt
            return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
        }
        var monthBuckets: [Int: [Int: AtlasMonth]] = [:]
        let calendar = AtlasDates.calendar
        for visit in timeline {
            let date = calendar.dateComponents([.year, .month], from: visit.arrival)
            guard let year = date.year, let month = date.month else { continue }
            if monthBuckets[year]?[month] == nil {
                monthBuckets[year, default: [:]][month] = AtlasMonth(latest: visit)
            }
            monthBuckets[year]?[month]?.count += 1
            monthBuckets[year]?[month]?.regions.insert(visit.regionID)
        }
        calendarMonths = monthBuckets
        years = monthBuckets.keys.sorted(by: >)
        routes = orderedJourneys.compactMap { journey in
            guard let visits = grouped[journey.id], visits.count > 1 else { return nil }
            return AtlasRoute(
                id: journey.id.uuidString, title: journey.name,
                stops: visits.map {
                    AtlasRouteStop(name: $0.placeName, latitude: $0.latitude, longitude: $0.longitude)
                })
        }
        photosCount = visits.reduce(0) { $0 + $1.photos.count }
    }

    func journeySummary(for visit: Visit) -> String? {
        visit.journeySummary(primaryName: visit.journeyID.flatMap { journeyByID[$0]?.name })
    }

    /// A missing or deleted itinerary always resolves to the footprint-only map.
    func mapRoute(_ id: String?) -> AtlasRoute? {
        guard let id else { return nil }
        return routes.first { $0.id == id }
    }

    private static func order(_ a: PlaceGroup, _ b: PlaceGroup) -> Bool {
        if a.visits.count != b.visits.count { return a.visits.count > b.visits.count }
        if a.visits.first?.arrival != b.visits.first?.arrival {
            return (a.visits.first?.arrival ?? .distantPast) > (b.visits.first?.arrival ?? .distantPast)
        }
        return a.id < b.id
    }
}
