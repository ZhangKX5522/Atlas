import AppKit
import Foundation
import UniformTypeIdentifiers

/// An interoperable record of dated stops; archive files also preserve photo originals.
enum GeoJSONExport {
    static func data(_ visits: [Visit], journeys: [Journey]) throws -> Data {
        let names = Dictionary(uniqueKeysWithValues: journeys.map { ($0.id, $0.name) })
        let features: [[String: Any]] = visits.sorted(by: Visit.chronological).map { v in
            var attributes: [String: Any] = [
                "name": v.placeName, "country": v.countryName, "country_id": v.countryID,
                "region_id": v.regionID, "city": v.city, "arrival": civilDate(v.arrival),
                "notes": v.notes, "tags": v.tags, "photo_count": v.photos.count,
            ]
            if let cityID = v.cityID { attributes["city_id"] = cityID }
            if let date = v.departure { attributes["departure"] = civilDate(date) }
            if let id = v.journeyID {
                attributes["journey_id"] = id.uuidString
                attributes["journey"] = names[id]
                let ids = [id] + (v.additionalJourneyIDs ?? []).sorted()
                attributes["journey_ids"] = ids.map(\.uuidString)
                attributes["journeys"] = ids.compactMap { names[$0] }
            }
            return [
                "type": "Feature", "id": v.id.uuidString,
                "geometry": ["type": "Point", "coordinates": [v.longitude, v.latitude]],
                "properties": attributes,
            ]
        }
        return try JSONSerialization.data(
            withJSONObject: ["type": "FeatureCollection", "features": features],
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func civilDate(_ date: Date) -> String {
        let parts = TravelDay.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    @MainActor static func chooseDestination(for library: TravelLibrary) {
        let panel = NSSavePanel()
        panel.title = "导出到访地点"
        panel.nameFieldStringValue = "Atlas-Visits.geojson"
        panel.allowedContentTypes = [UTType(filenameExtension: "geojson") ?? .json]
        panel.message = "导出坐标、日期、旅行名称、标签与手记。照片原件可通过完整备份导出。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let visits = library.visits
        let journeys = library.journeys
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    try data(visits, journeys: journeys).write(to: url, options: .atomic)
                }.value
            } catch { library.errorMessage = error.localizedDescription }
        }
    }
}
