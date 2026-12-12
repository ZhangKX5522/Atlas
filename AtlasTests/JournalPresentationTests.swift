import XCTest
@testable import Atlas

final class JournalPresentationTests: XCTestCase {
    func testYearScrubberSeparatesYearsAndRetainsRepeatVisits() throws {
        let visits = try ["2025-12-31","2026-01-01","2026-02-01","2026-12-31"].enumerated().map { i, date in
            var visit = Visit()
            visit.arrival = try XCTUnwrap(EditorCalendar.parse(date))
            visit.regionID = i == 3 ? "FRA" : "JPN"
            return visit
        }
        let index = JournalIndex(visits: visits)
        XCTAssertEqual(index.through(year: 2025, month: 12).count, 1)
        XCTAssertEqual(index.through(year: 2026, month: 11).count, 2)
        XCTAssertEqual(index.through(year: 2026, month: 11).regions, ["JPN"])
        XCTAssertEqual(index.through(year: 2026, month: 12).regions, ["JPN","FRA"])
        XCTAssertEqual(index.through(year: 2026, month: 2).latest?.id, visits[2].id)
        XCTAssertNil(index.through(year: 2027, month: 1).latest)
    }

    func testCoverIsAStationMapAndNeverBuildsOrPlaysAnItinerary() throws {
        let places = [
            GeoPoint(longitude: 175, latitude: 54),
            GeoPoint(longitude: -176, latitude: 56),
            GeoPoint(longitude: -167, latitude: 61),
        ]
        let cover = JourneyTrace(coordinates: places, style: .cover)
        let detail = JourneyTrace(coordinates: places, style: .detail)
        XCTAssertEqual(cover.stops.count, detail.stops.count)
        for (a, b) in zip(cover.stops, detail.stops) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-9)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-9)
        }
        XCTAssertLessThan(cover.bounds.width, 19)
        XCTAssertTrue(cover.points.isEmpty)
        XCTAssertEqual(cover.duration, 0)
        let frame = try XCTUnwrap(cover.frame(at: 0))
        XCTAssertEqual(frame.station, 2)
        XCTAssertEqual(frame.pulse, 1)
        XCTAssertNil(frame.tip)
        XCTAssertFalse(detail.points.isEmpty)
        XCTAssertEqual(JourneyTrace(coordinates: places, style: .editor).points, detail.points)
    }

    func testJournalRevealPausesAtEachArrivalAndEndsWithoutLooping() throws {
        let coordinates = [
            GeoPoint(longitude: 175, latitude: 54),
            GeoPoint(longitude: -176, latitude: 56),
            GeoPoint(longitude: -167, latitude: 61),
        ]
        let trace = JourneyTrace(coordinates: coordinates)
        let first = try XCTUnwrap(trace.frame(at: 0))
        XCTAssertEqual(first.station, 0)
        XCTAssertEqual(first.pointIndex, 0)
        XCTAssertNil(first.tip)
        XCTAssertEqual(first.pulse, 0)
        let crossing = try XCTUnwrap(trace.frame(at: 0.85)?.tip)
        XCTAssertTrue((175.0..<184.0).contains(crossing.x))
        let arrival = try XCTUnwrap(trace.frame(at: 1.55))
        XCTAssertEqual(arrival.station, 1)
        XCTAssertEqual(trace.points[arrival.pointIndex], trace.stops[1])
        XCTAssertNil(arrival.tip)
        XCTAssertGreaterThan(arrival.pulse, 0)
        XCTAssertLessThan(arrival.pulse, 1)
        let onward = try XCTUnwrap(trace.frame(at: 2.2)?.tip)
        XCTAssertTrue((184.0..<193.0).contains(onward.x))
        for time in [trace.duration, trace.duration + 30] {
            let end = try XCTUnwrap(trace.frame(at: time))
            XCTAssertEqual(end.station, 2)
            XCTAssertEqual(end.pointIndex, trace.points.count - 1)
            XCTAssertNil(end.tip)
            XCTAssertEqual(end.pulse, 1)
        }
        XCTAssertNil(JourneyTrace(coordinates: []).frame(at: 0))
        let single = JourneyTrace(coordinates: [coordinates[0]])
        XCTAssertEqual(single.frame(at: 0)?.station, 0)
        XCTAssertEqual(single.frame(at: single.duration)?.pulse, 1)
        let many = JourneyTrace(coordinates: Array(repeating: coordinates[0], count: 100))
        XCTAssertLessThan(many.duration, 9)
        XCTAssertEqual(many.frame(at: many.duration)?.station, 99)
    }

    @MainActor func testPersonalMapOnlyPresentsTheExplicitReplayAndClearsItOnExit() throws {
        let spring = Journey(name: "春天"), summer = Journey(name: "夏天")
        var shared = Visit(placeName: "东京", regionID: "JPN", journeyID: spring.id)
        shared.journeyIDs = [spring.id, summer.id]
        let index = JournalIndex(visits: [
            shared, Visit(placeName: "首尔", regionID: "KOR", journeyID: spring.id),
            Visit(placeName: "上海", regionID: "CN-310000", journeyID: summer.id),
        ], journeys: [spring, summer])
        let state = AtlasState()
        XCTAssertEqual(index.routes.count, 2)
        XCTAssertEqual(index.visitedIDs, ["JPN", "KOR", "CN-310000"])
        XCTAssertNil(index.mapRoute(state.routeID))
        XCTAssertNil(index.mapRoute(UUID().uuidString))
        state.showJourney(summer.id)
        XCTAssertEqual(state.section, .journeys)
        XCTAssertEqual(state.openJourney, summer.id)
        XCTAssertNil(state.routeID)
        state.replay(summer)
        XCTAssertEqual(state.section, .map)
        XCTAssertEqual(state.mapRequest?.action, .playRoute(summer.id.uuidString))
        let route = try XCTUnwrap(index.mapRoute(state.routeID))
        XCTAssertEqual(Set(route.stops.map(\.name)), ["东京", "上海"])
        state.closeReplay()
        XCTAssertNil(index.mapRoute(state.routeID))
        XCTAssertEqual(state.mapRequest?.action, .stop)
        state.replay(spring)
        state.selectSection(.timeline)
        state.selectSection(.map)
        XCTAssertNil(state.routeID)
        XCTAssertNil(state.mapRequest)
        state.replay(spring)
        state.showRegion("JPN")
        XCTAssertNil(state.routeID)
        XCTAssertEqual(state.mapRequest?.action, .focus("JPN"))
    }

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
