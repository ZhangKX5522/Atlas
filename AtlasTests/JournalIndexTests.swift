import XCTest

@testable import Atlas

final class JournalIndexTests: XCTestCase {
    private func sample(
        _ name: String, region: String, country: String, city: String, journey: UUID?, order: Int
    ) -> Visit {
        var v = Visit()
        v.placeName = name
        v.countryID = country
        v.countryName = country
        v.regionID = region
        v.city = city
        v.journeyID = journey
        v.arrival = Date(timeIntervalSince1970: 1_720_000_000)
        v.createdAt = v.arrival.addingTimeInterval(Double(order))
        return v
    }
    func testRepeatedVisitsKeepTerritoryUntilLastRecordAndPlaybackOrderIsStable() throws {
        let j = Journey(name: "East Asia")
        let a = sample("Shanghai", region: "CN-310000", country: "CHN", city: "上海市", journey: j.id, order: 1)
        let b = sample("Seoul", region: "KOR", country: "KOR", city: "首尔", journey: j.id, order: 3)
        let c = sample(
            "Shanghai return", region: "CN-310000", country: "CHN", city: "上海市", journey: j.id, order: 4)
        let geo = try GeoCatalog.load()
        let full = JournalIndex(visits: [b, c, a], journeys: [j], catalog: geo)
        XCTAssertEqual(full.countries.count, 2)
        XCTAssertEqual(full.cities.count, 2)
        XCTAssertEqual(full.mainlandCities, 1)
        XCTAssertEqual(full.timeline.map(\.id), [c.id, b.id, a.id])
        XCTAssertEqual(full.routes.first?.stops.map(\.name), ["Shanghai", "Seoul", "Shanghai return"])
        let after = JournalIndex(visits: [b, c], journeys: [j], catalog: geo)
        XCTAssertEqual(after.visitedIDs, full.visitedIDs)
        XCTAssertFalse(
            JournalIndex(visits: [b], journeys: [j], catalog: geo).visitedIDs.contains("CN-310000"))
    }

    func testSeparateVisitCoordinatesAndLegacyDocumentShareCatalogCity() throws {
        let catalog = try GeoCatalog.load()
        let place = try XCTUnwrap(catalog.search("Paris").first)
        var a = sample(
            place.name, region: place.regionID, country: place.countryID, city: place.cityName ?? "",
            journey: nil, order: 0)
        a.latitude = place.coordinate.latitude
        a.longitude = place.coordinate.longitude
        var b = a
        b.id = UUID()
        b.cityID = place.id
        b.longitude += 0.04
        XCTAssertEqual(JournalIndex(visits: [a, b], catalog: catalog).cities.count, 1)
    }

    func testHomonymousCitiesAreDisambiguated() {
        var a = sample(
            "Springfield", region: "USA", country: "USA", city: "Springfield", journey: nil, order: 0)
        var b = a
        b.id = UUID()
        a.latitude = 40
        b.latitude = 44
        XCTAssertEqual(JournalIndex(visits: [a, b]).cities.count, 2)
    }

    func testPortableGeoJSONKeepsCoordinatesAndCivilDates() throws {
        let trip = Journey(name: "Pacific")
        let collection = Journey(name: "Islands")
        var stop = sample(
            "Honolulu", region: "USA", country: "USA", city: "Honolulu", journey: trip.id, order: 0)
        stop.journeyIDs.insert(collection.id)
        stop.longitude = -157.8583
        stop.latitude = 21.3069
        stop.tags = ["ocean"]
        stop.arrival = Date(timeIntervalSince1970: 86_400)
        let data = try GeoJSONExport.data([stop], journeys: [trip, collection])
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["type"] as? String, "FeatureCollection")
        XCTAssertEqual((root["features"] as? [[String: Any]])?.count, 1)
        let item = try XCTUnwrap((root["features"] as? [[String: Any]])?.first)
        let g = try XCTUnwrap(item["geometry"] as? [String: Any])
        let props = try XCTUnwrap(item["properties"] as? [String: Any])
        XCTAssertEqual(g["coordinates"] as? [Double], [-157.8583, 21.3069])
        XCTAssertEqual(props["arrival"] as? String, "1970-01-02")
        XCTAssertEqual(props["journey"] as? String, "Pacific")
        XCTAssertEqual(props["journey_ids"] as? [String], [trip.id.uuidString, collection.id.uuidString])
        XCTAssertEqual(props["journeys"] as? [String], ["Pacific", "Islands"])
        stop.journeyID = collection.id
        XCTAssertEqual(stop.journeyIDs, [trip.id, collection.id])
        stop.journeyID = nil
        XCTAssertTrue(stop.journeyIDs.isEmpty)
    }

    func testTimestampAndTravelDayAtShanghaiMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-07T17:00:00Z"))
        XCTAssertEqual(AtlasDates.timestamp(instant, zone: zone), "2026年12月8日")
        XCTAssertEqual(AtlasDates.string(instant), "2026年12月7日")
    }

    func testIndexOnLargeLibrary() {
        var data = [Visit]()
        for i in 0..<10_000 {
            data.append(sample("地点 \(i)", region: "FRA", country: "FRA", city: "巴黎", journey: nil, order: i))
        }
        let start = Date()
        let index = JournalIndex(visits: data)
        XCTAssertEqual(index.timeline.count, 10_000)
        XCTAssertEqual(index.cities.count, 1)
        print("Atlas journal index, 10,000 visits: \(Date().timeIntervalSince(start)) seconds")
    }
}
