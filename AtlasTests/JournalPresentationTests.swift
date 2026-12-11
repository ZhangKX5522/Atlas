import XCTest
@testable import Atlas

final class JournalPresentationTests: XCTestCase {
    func testJournalImprintFollowsTheShortCrossingAndKeepsStopOrder() {
        let coordinates = [
            GeoPoint(longitude: 175, latitude: 54),
            GeoPoint(longitude: -176, latitude: 56),
            GeoPoint(longitude: -167, latitude: 61),
        ]
        let trace = JourneyTrace(coordinates: coordinates)
        XCTAssertEqual(trace.stops.count, 3)
        for (stop, longitude) in zip(trace.stops, [175.0, 184.0, 193.0]) {
            XCTAssertEqual(Double(stop.x), longitude, accuracy: 1e-9)
        }
        XCTAssertLessThan(trace.bounds.width, 19)
        XCTAssertTrue(zip(trace.points, trace.points.dropFirst()).allSatisfy { abs($0.x - $1.x) < 2 })
        XCTAssertEqual(trace.stops.last?.y, -AtlasProjection.northing(61))
    }

    func testSinglePlaceAndReturnToSameSpotStayInTheFieldOfView() {
        let point = GeoPoint(longitude: 139.69, latitude: 35.69)
        let once = JourneyTrace(coordinates: [point])
        let again = JourneyTrace(coordinates: [point, point])
        XCTAssertEqual(once.stops.count, 1)
        XCTAssertEqual(again.stops.count, 2)
        XCTAssertEqual(again.bounds.width, 0, accuracy: 1e-7)
        XCTAssertEqual(again.bounds.height, 0, accuracy: 1e-7)
        XCTAssertTrue(JourneyTrace(coordinates: []).bounds.isNull)
    }

    @MainActor func testJourneyDatesIncludeEveryStayAndTheYearAtNewYear() throws {
        var first = Visit()
        first.arrival = try XCTUnwrap(EditorCalendar.parse("2026-12-30"))
        first.departure = try XCTUnwrap(EditorCalendar.parse("2027-01-03"))
        var second = Visit()
        second.arrival = try XCTUnwrap(EditorCalendar.parse("2027-01-01"))
        XCTAssertEqual(JournalDates.range([first, second]), AtlasDates.string(first.arrival) + " – " + AtlasDates.string(try XCTUnwrap(first.departure)))
        XCTAssertEqual(JournalDates.range([second]), AtlasDates.string(second.arrival))
        XCTAssertEqual(JournalDates.range([]), "")
    }
}
