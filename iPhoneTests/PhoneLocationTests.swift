import CoreLocation
import SwiftUI
import XCTest
@testable import Atlas

/// The real service never starts and no system authorization prompt is issued.
private final class TestLocationManager: CLLocationManager {
    var authorization: CLAuthorizationStatus = .notDetermined
    var requests = 0
    var running = false
    override var authorizationStatus: CLAuthorizationStatus { authorization }
    override func requestWhenInUseAuthorization() { requests += 1 }
    override func startUpdatingLocation() { running = true }
    override func stopUpdatingLocation() { running = false }
}

@MainActor
final class PhoneLocationTests: XCTestCase {
    private let shanghai = CLLocation(latitude: 31.2304, longitude: 121.4737)
    private let tokyo = CLLocation(latitude: 35.6895, longitude: 139.6917)

    private func preferences() throws -> UserDefaults {
        let name = "atlas.location.tests." + UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func library() -> TravelLibrary {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return TravelLibrary(directory: folder)
    }

    func testUnsafeReadingsNeverSuggestARegion() throws {
        let catalog = try GeoCatalog.load()
        let now = Date.now
        func match(_ point: CLLocation, accuracy: Double, age: TimeInterval = 0) -> GeoPlace? {
            let reading = CLLocation(coordinate: point.coordinate, altitude: 0, horizontalAccuracy: accuracy,
                                     verticalAccuracy: -1, timestamp: now.addingTimeInterval(-age))
            return PhoneRegionLookup.place(at: reading, in: catalog, now: now)
        }
        XCTAssertEqual(match(shanghai, accuracy: 90)?.regionID, "CN-310000")
        XCTAssertEqual(match(tokyo, accuracy: 90)?.regionID, "JPN")
        XCTAssertNil(match(shanghai, accuracy: -1))
        XCTAssertNil(match(shanghai, accuracy: 10_001))
        XCTAssertNil(match(shanghai, accuracy: 80, age: 180))
        XCTAssertNil(match(shanghai, accuracy: 80, age: -15))
        XCTAssertNil(match(CLLocation(latitude: 0, longitude: 0), accuracy: 60))
        let vatican = CLLocation(latitude: 41.9029, longitude: 12.4534)
        XCTAssertEqual(catalog.region(at: GeoPoint(longitude: 12.4534, latitude: 41.9029))?.id, "VAT")
        XCTAssertNil(match(vatican, accuracy: 2_000), "The accuracy radius crosses a country boundary.")
    }

    func testPermissionAndForegroundControlMonitoring() throws {
        let manager = TestLocationManager()
        let discovery = PhoneLocation(catalog: try GeoCatalog.load(), defaults: try preferences()) { manager }
        discovery.setActive(true)
        XCTAssertFalse(manager.running)
        XCTAssertEqual(manager.requests, 0)
        discovery.setEnabled(true)
        XCTAssertEqual(manager.requests, 1)
        manager.authorization = .denied
        discovery.locationManagerDidChangeAuthorization(manager)
        XCTAssertEqual(discovery.status, .denied)
        manager.authorization = .authorizedWhenInUse
        discovery.locationManagerDidChangeAuthorization(manager)
        XCTAssertTrue(manager.running)
        discovery.setActive(false)
        XCTAssertFalse(manager.running)
        discovery.locationManager(manager, didUpdateLocations: [shanghai])
        XCTAssertEqual(discovery.status, .idle)
        manager.authorization = .notDetermined
        discovery.setActive(true)
        XCTAssertEqual(discovery.status, .needsPermission)
        XCTAssertEqual(manager.requests, 1, "An expired one-time grant needs another explicit action.")
        discovery.setEnabled(false)
        manager.authorization = .authorizedWhenInUse
        discovery.locationManagerDidChangeAuthorization(manager)
        XCTAssertFalse(manager.running)
    }

    func testOnlyConfirmedNewRegionsAreRecordedWithCatalogCoordinates() throws {
        let manager = TestLocationManager()
        manager.authorization = .authorizedWhenInUse
        let catalog = try GeoCatalog.load()
        let library = library()
        let defaults = try preferences()
        let discovery = PhoneLocation(catalog: catalog, defaults: defaults) { manager }
        discovery.setActive(true)
        discovery.setEnabled(true)
        let city = try XCTUnwrap(PhoneRegionLookup.place(at: shanghai, in: catalog))
        let country = try XCTUnwrap(PhoneRegionLookup.place(at: tokyo, in: catalog))
        discovery.locationManager(manager, didUpdateLocations: [shanghai])
        XCTAssertEqual(discovery.status, .found(city))
        XCTAssertTrue(library.visits.isEmpty)
        let now = Date.now
        discovery.skip(city, now: now)
        let reopened = PhoneLocation(catalog: catalog, defaults: defaults)
        XCTAssertFalse(reopened.shouldSuggest(city, visits: [], now: now.addingTimeInterval(60)))
        XCTAssertTrue(reopened.shouldSuggest(city, visits: [], now: now.addingTimeInterval(86_401)))
        XCTAssertTrue(reopened.shouldSuggest(country, visits: []))
        discovery.locationManager(manager, didUpdateLocations: [tokyo])
        XCTAssertThrowsError(try discovery.confirm(city, in: library))
        let abroad = try discovery.confirm(country, in: library)
        XCTAssertEqual(abroad.regionID, "JPN")
        XCTAssertEqual(abroad.city, "")
        XCTAssertEqual(abroad.latitude, try XCTUnwrap(catalog.regionsByID["JPN"]).center.latitude)
        XCTAssertNotEqual(abroad.longitude, tokyo.coordinate.longitude)
        XCTAssertThrowsError(try discovery.confirm(country, in: library))
        XCTAssertFalse(discovery.shouldSuggest(country, visits: library.visits))
        discovery.locationManager(manager, didUpdateLocations: [shanghai])
        let domestic = try discovery.confirm(city, in: library)
        XCTAssertEqual(domestic.cityID, "CN-310000")
        XCTAssertEqual(domestic.countryID, "CHN")
        XCTAssertEqual(domestic.arrival, TravelDay.today)
        XCTAssertNil(domestic.departure)
        XCTAssertEqual(TravelLibrary(directory: library.directory).visits.count, 2)
    }

    func testMapWaitsForSelectionAndShowsTheNativeArrivalPrompt() async throws {
        let scene = try await activeMapTestScene()
        let catalog = try GeoCatalog.load()
        let defaults = try preferences()
        let library = library()
        let manager = TestLocationManager()
        manager.authorization = .authorizedWhenInUse
        let discovery = PhoneLocation(catalog: catalog, defaults: defaults) { manager }
        let state = PhoneState()
        state.selected = try XCTUnwrap(PhoneRegionLookup.place(at: tokyo, in: catalog))
        let map = PhoneMapScreen(catalog: catalog, library: library, state: state)
            .environmentObject(discovery)
            .environment(\.scenePhase, .active)
            .environment(\.colorScheme, .dark)
            .defaultAppStorage(defaults)
        let root = UIHostingController(rootView: map)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.windowLevel = .normal + 1
        window.isHidden = false
        defer {
            discovery.setActive(false)
            window.isHidden = true
            window.rootViewController = nil
        }
        discovery.setActive(true)
        discovery.setEnabled(true)
        discovery.locationManager(manager, didUpdateLocations: [shanghai])
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertNil(root.presentedViewController)
        state.selected = nil
        state.mapRequest = AtlasMapRequest(action: .world)
        for _ in 0..<35 where root.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(state.mapRequest)
        let sheet = try XCTUnwrap(root.presentedViewController)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertTrue(sheet.view.window === window)
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        let image = renderer.image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Atlas-Shanghai-arrival"
        attachment.lifetime = .keepAlways
        add(attachment)
        discovery.setActive(false)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertNil(root.presentedViewController)
        XCTAssertTrue(library.visits.isEmpty)
    }
}
