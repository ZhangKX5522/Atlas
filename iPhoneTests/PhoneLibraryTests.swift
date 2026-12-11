import XCTest
import UIKit
@testable import Atlas

final class PhoneLibraryTests: XCTestCase {
    @MainActor
    func testOnlyExplicitJournalReplayCanLeaveARouteOnThePhoneMap() {
        let trip = Journey(name: "春天")
        let state = PhoneState()
        XCTAssertNil(state.routeID)
        state.openJourney(trip)
        XCTAssertEqual(state.tab, .journal)
        XCTAssertEqual(state.openJourneyID, trip.id)
        XCTAssertNil(state.routeID)
        state.replay(trip)
        XCTAssertEqual(state.tab, .map)
        XCTAssertEqual(state.routeID, trip.id.uuidString)
        XCTAssertEqual(state.mapRequest?.action, .playRoute(trip.id.uuidString))
        state.closeReplay()
        XCTAssertNil(state.routeID)
        XCTAssertEqual(state.mapRequest?.action, .stop)
        state.replay(trip)
        state.tab = .places
        state.tab = .map
        XCTAssertNil(state.routeID)
        XCTAssertNil(state.mapRequest)
        state.replay(trip)
        state.locate(Visit(placeName: "东京", regionID: "JPN"))
        XCTAssertNil(state.routeID)
        XCTAssertEqual(state.selected?.name, "东京")
    }

    @MainActor
    func testTravelArchivePreservesOriginalPhotosAndCityHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = TravelLibrary(directory: directory)
        let catalog = try GeoCatalog.load()
        let city = try XCTUnwrap(catalog.search("Shanghai").first)
        let trip = Journey(name: "海边手记")
        try library.save(trip)
        var visit = Visit(placeName: city.name, countryID: city.countryID, countryName: city.countryName, regionID: city.regionID,
                          city: city.cityName ?? city.name, cityID: city.id, latitude: city.coordinate.latitude, longitude: city.coordinate.longitude,
                          notes: "黄浦江", tags: ["夜航"], journeyID: trip.id)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let original = try XCTUnwrap(image.pngData())
        let photo = VisitPhoto(id: PhotoAsset.digest(original), filename: "岸边.png")
        visit.photos = [photo]
        let first = try await library.saveFromEditor(visit, newPhotos: [PreparedPhoto(photo: photo, data: original)])
        var second = first
        second.id = UUID()
        second.arrival = TravelDay.calendar.date(byAdding: .day, value: 5, to: first.arrival)!
        _ = try library.save(second)
        XCTAssertThrowsError(try library.save(Visit(placeName: "")))
        let archive = directory.appendingPathComponent("trip.atlasarchive")
        try await library.transferArchive(at: archive, restoring: false)
        let attachment = XCTAttachment(contentsOfFile: archive)
        attachment.name = "iPhone-export.atlasarchive"
        attachment.lifetime = .keepAlways
        add(attachment)
        try library.deleteVisit(first.id)
        let trimmed = JournalIndex(visits: library.visits, journeys: library.journeys, catalog: catalog)
        XCTAssertEqual(trimmed.visitedIDs, [city.regionID])
        try await library.transferArchive(at: archive, restoring: true)
        let reopened = TravelLibrary(directory: directory)
        XCTAssertEqual(reopened.visits.count, 2)
        XCTAssertEqual(try reopened.imageData(for: photo), original)
        XCTAssertNotNil(reopened.thumbnail(for: photo))
        XCTAssertEqual(reopened.journeys.first?.id, trip.id)
        let broken = directory.appendingPathComponent("damaged.atlasarchive")
        try Data("damaged".utf8).write(to: broken)
        do { try await reopened.transferArchive(at: broken, restoring: true); XCTFail("Damaged archive accepted") }
        catch { XCTAssertEqual(reopened.visits.count, 2) }
        try await reopened.transferArchive(at: reopened.recoveryURL, restoring: true)
        XCTAssertEqual(reopened.visits.map(\.id), [second.id])
    }

    @MainActor
    func testMacProducedArchiveRestoresInTheIPhoneLibrary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = TravelLibrary(directory: directory)
        let bundle = Bundle(for: Self.self)
        let archive = try XCTUnwrap(bundle.url(forResource: "Mac-v2", withExtension: "atlasarchive") ??
                                    bundle.url(forResource: "Mac-v2", withExtension: "atlasarchive", subdirectory: "Fixtures"))
        try await library.transferArchive(at: archive, restoring: true)
        let stop = try XCTUnwrap(library.visits.first)
        XCTAssertEqual(stop.regionID, "CN-310000")
        XCTAssertEqual(stop.tags, ["跨平台"])
        XCTAssertEqual(library.journeys.first?.name, "海岸线测试")
        let photo = try XCTUnwrap(stop.photos.first)
        XCTAssertEqual(PhotoAsset.digest(try library.imageData(for: photo)), photo.id)
        XCTAssertNotNil(library.thumbnail(for: photo))
    }

    func testMapCanFollowAContinuousPacificCrossing() throws {
        let route = AtlasRoute(id: "route", title: "Pacific", stops: [
            AtlasRouteStop(name: "Suva", latitude: -18.14, longitude: 178.44),
            AtlasRouteStop(name: "Apia", latitude: -13.83, longitude: -171.75),
            AtlasRouteStop(name: "Honolulu", latitude: 21.31, longitude: -157.86)
        ])
        let drawing = AtlasRouteDrawing(route)
        XCTAssertEqual(drawing.legs.count, 2)
        for leg in drawing.legs {
            XCTAssertGreaterThan(leg.lengthKilometers, 100)
            XCTAssertLessThan(leg.bounds.width, 30)
            for (previous, next) in zip(leg.points, leg.points.dropFirst()) {
                XCTAssertLessThan(abs(previous.x - next.x), 1)
            }
        }
        XCTAssertEqual(drawing.position(at: drawing.duration)?.fraction, 1)
        XCTAssertEqual(drawing.position(at: drawing.duration)?.leg, 1)
    }
}
