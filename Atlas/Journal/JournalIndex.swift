import Foundation

struct PlaceGroup: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let regionID: String
    let visits: [Visit]
}

struct JournalIndex {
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
        visitsByJourney = Dictionary(grouping: timeline.filter { $0.journeyID != nil }, by: { $0.journeyID! })
            .mapValues { Array($0.reversed()) }
        let grouped = visitsByJourney
        journeyByID = Dictionary(uniqueKeysWithValues: journeys.map { ($0.id, $0) })
        orderedJourneys = journeys.sorted {
            let a = grouped[$0.id]?.first?.arrival ?? $0.createdAt
            let b = grouped[$1.id]?.first?.arrival ?? $1.createdAt
            return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
        }
        years = Set(timeline.map { AtlasDates.year($0.arrival) }).sorted(by: >)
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

    private static func order(_ a: PlaceGroup, _ b: PlaceGroup) -> Bool {
        if a.visits.count != b.visits.count { return a.visits.count > b.visits.count }
        if a.visits.first?.arrival != b.visits.first?.arrival {
            return (a.visits.first?.arrival ?? .distantPast) > (b.visits.first?.arrival ?? .distantPast)
        }
        return a.id < b.id
    }
}
