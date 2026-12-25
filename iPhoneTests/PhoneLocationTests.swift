import CoreLocation
import SwiftUI
import XCTest
import UserNotifications
@testable import Atlas

/// The real service never starts and no system authorization prompt is issued.
private final class TestLocationManager: CLLocationManager {
    var authorization: CLAuthorizationStatus = .notDetermined
    var requests = 0
    var running = false
    var alwaysRequests = 0
    var listening = false
    var starts = 0
    override func requestAlwaysAuthorization() { alwaysRequests += 1 }
    override func startMonitoringVisits() { listening = true; starts += 1 }
    override func stopMonitoringVisits() { listening = false }
    override var authorizationStatus: CLAuthorizationStatus { authorization }
    override func requestWhenInUseAuthorization() { requests += 1 }
    override func startUpdatingLocation() { running = true }
    override func stopUpdatingLocation() { running = false }
}

@MainActor
private final class TestArrivalNotices: ArrivalNotices {
    var authorized = true
    var requests = 0
    var posted: [PhoneArrival] = []
    var removed: [String] = []
    var fail = false
    func allowed(request: Bool) async -> Bool {
        if request { requests += 1 }
        return authorized
    }
    func post(_ arrival: PhoneArrival, place: GeoPlace) async throws {
        if fail { throw LibraryError.message("通知未能送达") }
        posted.append(arrival)
    }
    func remove(_ ids: [String]) { removed += ids }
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
        let discovery = PhoneLocation(catalog: try GeoCatalog.load(), defaults: try preferences(), makeManager: { manager })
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
        let discovery = PhoneLocation(catalog: catalog, defaults: defaults, makeManager: { manager })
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

    private final class ChapterFrameProbe: NSObject {
        var times: [Double] = []
        @objc func sample(_ link: CADisplayLink) {times.append(link.timestamp)}
    }

    func testEditionChaptersOnPhone() async throws {
        let scene = try await activeMapTestScene()
        let catalog = try GeoCatalog.load()
        let defaults = try preferences()
        let library = library()
        let manager = TestLocationManager()
        let discovery = PhoneLocation(catalog: catalog, defaults: defaults, makeManager: { manager })
        let state = PhoneState()
        let journey = Journey(name: "初夏，沿海向西")
        try library.save(journey)
        for query in ["Tokyo", "Paris"] {
            let city = try XCTUnwrap(catalog.search(query).first)
            var visit = Visit()
            visit.countryID = city.countryID
            visit.countryName = city.countryName
            visit.placeName = city.name
            visit.regionID = city.regionID
            visit.longitude = city.coordinate.longitude
            visit.latitude = city.coordinate.latitude
            visit.journeyID = journey.id
            try library.save(visit)
        }
        let root = UIHostingController(rootView: PhoneTabs(catalog:catalog,library:library,state:state,location:discovery)
            .environment(\.scenePhase, .active).environment(\.colorScheme,.light).defaultAppStorage(defaults))
        let window = UIWindow(windowScene:scene)
        window.rootViewController = root
        window.windowLevel = .normal + 1
        window.isHidden = false
        defer {window.isHidden = true; window.rootViewController = nil;discovery.setActive(false)}
        for label in ["Contents","Book","Annual","Map"] {
            switch label {
            case "Contents": state.contents = true
            case "Book": state.tab = .journal
            case "Annual": state.tab = .year
            default: state.tab = .map
            }
            try await Task.sleep(for:.milliseconds(1050))
            let screenshot = UIGraphicsImageRenderer(bounds:window.bounds).image { _ in
                window.drawHierarchy(in:window.bounds, afterScreenUpdates:true)
            }
            let image = XCTAttachment(image:screenshot)
            image.name = label
            image.lifetime = .keepAlways
            add(image)
        }
        let probe = ChapterFrameProbe()
        let link = CADisplayLink(target: probe, selector:#selector(ChapterFrameProbe.sample(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum:60,maximum:60,preferred:60)
        link.add(to:.main,forMode:.common)
        defer {link.invalidate()}
        for target in [PhoneState.Tab.journal, .year, .map, .year, .journal, .map] {
            state.contents = true
            try await Task.sleep(for:.milliseconds(420))
            state.tab = target
            try await Task.sleep(for:.milliseconds(550))
        }
        let gaps = zip(probe.times,probe.times.dropFirst()).map { ($1-$0)*1000 }.sorted()
        XCTAssertGreaterThan(gaps.count, 20)
        if gaps.count > 20 {
            print("ATLAS_PHONE_EDITION callbacks=\(gaps.count) p95=\(gaps[gaps.count*95/100]) max=\(gaps.last!) above25ms=\(gaps.filter{$0>25}.count)")
        }
        XCTAssertEqual(library.visits.count,2)
        XCTAssertNil(state.routeID)
    }

    func testMapWaitsForSelectionAndShowsTheNativeArrivalPrompt() async throws {
        let scene = try await activeMapTestScene()
        let catalog = try GeoCatalog.load()
        let defaults = try preferences()
        let library = library()
        let manager = TestLocationManager()
        manager.authorization = .authorizedWhenInUse
        let discovery = PhoneLocation(catalog: catalog, defaults: defaults, makeManager: { manager })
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

extension PhoneLocationTests {
    private func waitForPermission(_ service: PhoneLocation) async throws {
        for _ in 0..<50 where service.backgroundState == .preparing {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotEqual(service.backgroundState, .preparing)
    }

    func testNoLocationUntilOptInAndNoContinuousLocationOutsideForeground() async throws {
        let manager = TestLocationManager()
        manager.authorization = .authorizedWhenInUse
        let notices = TestArrivalNotices()
        let defaults = try preferences()
        let catalog = try GeoCatalog.load()
        let service = PhoneLocation(catalog: catalog, defaults: defaults, library: library(), notices: notices,
                                    refreshAvailable: { true }, makeManager: { manager })
        await service.restoreBackground()
        service.setActive(true)
        service.setBackground(true)
        XCTAssertFalse(service.backgroundEnabled)
        XCTAssertFalse(manager.running || manager.listening)
        service.setEnabled(true)
        XCTAssertTrue(manager.running)
        XCTAssertFalse(manager.listening)
        service.setActive(false)
        XCTAssertFalse(manager.running || manager.listening)
        XCTAssertEqual(manager.alwaysRequests + notices.requests, 0)
        service.setActive(true)
        service.setBackground(true)
        try await waitForPermission(service)
        XCTAssertEqual(notices.requests, 1)
        XCTAssertEqual(manager.alwaysRequests, 1)
        XCTAssertFalse(manager.listening)
        manager.authorization = .authorizedAlways
        service.locationManagerDidChangeAuthorization(manager)
        XCTAssertTrue(manager.listening)
        service.setActive(false)
        XCTAssertFalse(manager.running)
        XCTAssertTrue(manager.listening)
        XCTAssertTrue(PhoneLocation.wantsBackground(in: defaults))
        service.setActive(true)
        service.setBackground(false)
        XCTAssertFalse(manager.listening)
        XCTAssertTrue(manager.running)
        service.setActive(false)
        XCTAssertFalse(manager.running || manager.listening)
        XCTAssertFalse(PhoneLocation.wantsBackground(in: defaults))
        await service.acceptVisit(shanghai)
        XCTAssertTrue(notices.posted.isEmpty)
    }

    func testColdStartNotificationActionSavesOnlyOnceAndRetainsArrivalDay() async throws {
        let manager = TestLocationManager()
        manager.authorization = .authorizedAlways
        let notices = TestArrivalNotices()
        let defaults = try preferences()
        let catalog = try GeoCatalog.load()
        let records = library()
        func restored(_ manager: TestLocationManager) -> PhoneLocation {
            PhoneLocation(catalog: catalog, defaults: defaults, library: records, notices: notices,
                          refreshAvailable: { true }, makeManager: { manager })
        }
        let service = restored(manager)
        service.setActive(true)
        service.setEnabled(true)
        service.setBackground(true, at: Date.now.addingTimeInterval(-90_000))
        try await waitForPermission(service)
        await service.acceptVisit(shanghai)
        XCTAssertTrue(notices.posted.isEmpty)
        service.setActive(false)
        let today = Calendar.current.startOfDay(for: Date())
        let now = today.addingTimeInterval(300)
        let reading = CLLocation(coordinate: shanghai.coordinate, altitude: 0, horizontalAccuracy: 100,
                                 verticalAccuracy: -1, timestamp: today.addingTimeInterval(-300))
        await service.acceptVisit(reading, now: now)
        await service.acceptVisit(reading, now: now)
        XCTAssertEqual(notices.posted.count, 1)
        XCTAssertTrue(records.visits.isEmpty)
        let note = try XCTUnwrap(notices.posted.first)
        let oldDay = try XCTUnwrap(TravelDay.calendar.date(byAdding: .day, value: -1, to: TravelDay.today))
        XCTAssertEqual(note.day, oldDay)
        let wake = TestLocationManager()
        wake.authorization = .authorizedAlways
        let relaunched = restored(wake)
        await relaunched.restoreBackground()
        XCTAssertTrue(wake.listening)
        XCTAssertFalse(wake.running)
        XCTAssertEqual(wake.requests + wake.alwaysRequests, 0)
        XCTAssertEqual(notices.requests, 1)
        try relaunched.respond(id: "unknown", action: SystemArrivalNotices.record, now: now)
        XCTAssertTrue(records.visits.isEmpty)
        try relaunched.respond(id: note.id, action: SystemArrivalNotices.record, now: now)
        try relaunched.respond(id: note.id, action: SystemArrivalNotices.record, now: now)
        await relaunched.acceptVisit(reading, now: now)
        XCTAssertEqual(records.visits.count, 1)
        let visit = try XCTUnwrap(TravelLibrary(directory: records.directory).visits.first)
        XCTAssertEqual(visit.arrival, oldDay)
        XCTAssertNil(visit.departure)
        XCTAssertEqual(visit.regionID, "CN-310000")
        XCTAssertEqual(visit.latitude, catalog.regionsByID[visit.regionID]?.center.latitude)
        XCTAssertNotEqual(visit.longitude, shanghai.coordinate.longitude)
        XCTAssertEqual(notices.posted.count, 1)
        XCTAssertTrue(notices.removed.contains(note.id))
        XCTAssertNil(defaults.data(forKey: "atlas.arrivalInbox"))
    }

    func testBackgroundPermissionFailureRevocationAndCancellation() async throws {
        let manager = TestLocationManager()
        manager.authorization = .authorizedAlways
        let notices = TestArrivalNotices()
        notices.authorized = false
        let defaults = try preferences()
        var canRefresh = false
        let service = PhoneLocation(catalog: try GeoCatalog.load(), defaults: defaults, library: library(),
                                    notices: notices, refreshAvailable: { canRefresh }, makeManager: { manager })
        service.setActive(true)
        service.setEnabled(true)
        service.setBackground(true)
        try await waitForPermission(service)
        XCTAssertEqual(service.backgroundState, .needsNotifications)
        XCTAssertFalse(manager.listening)
        notices.authorized = true
        await service.restoreBackground()
        XCTAssertEqual(service.backgroundState, .refreshUnavailable)
        XCTAssertFalse(manager.listening)
        canRefresh = true
        await service.restoreBackground()
        XCTAssertTrue(manager.listening)
        manager.authorization = .authorizedWhenInUse
        service.locationManagerDidChangeAuthorization(manager)
        XCTAssertFalse(manager.listening)
        XCTAssertEqual(manager.alwaysRequests, 0)
        service.setBackground(false)
        service.setBackground(true)
        service.setEnabled(false)
        await Task.yield()
        XCTAssertFalse(manager.listening || manager.running || service.backgroundEnabled)
        XCTAssertEqual(notices.requests, 1, "A cancelled opt-in must not ask for notification permission.")
        XCTAssertFalse(PhoneLocation.wantsBackground(in: defaults))
    }

    func testVisitNotificationReviewSkipExpiryAndTurningOffClearUnconfirmedPlaces() async throws {
        let manager = TestLocationManager()
        manager.authorization = .authorizedAlways
        let notices = TestArrivalNotices()
        let defaults = try preferences()
        let records = library()
        let catalog = try GeoCatalog.load()
        let service = PhoneLocation(catalog: catalog, defaults: defaults, library: records, notices: notices,
                                    refreshAvailable: { true }, makeManager: { manager })
        service.setActive(true)
        service.setEnabled(true)
        service.setBackground(true, at: Date.now.addingTimeInterval(-60))
        try await waitForPermission(service)
        service.setActive(false)
        await service.acceptVisit(shanghai, now: shanghai.timestamp.addingTimeInterval(48_000))
        await service.acceptVisit(CLLocation(latitude: 0, longitude: 0))
        XCTAssertTrue(notices.posted.isEmpty)
        notices.fail = true
        await service.acceptVisit(tokyo)
        XCTAssertNil(defaults.data(forKey: "atlas.arrivalInbox"))
        notices.fail = false
        await service.acceptVisit(tokyo)
        let note = try XCTUnwrap(notices.posted.last)
        let region = try XCTUnwrap(catalog.regionsByID["JPN"])
        let request = SystemArrivalNotices.request(for: note, place: catalog.place(for: region))
        XCTAssertEqual(request.identifier, note.id)
        XCTAssertTrue(request.content.userInfo.isEmpty)
        XCTAssertEqual(request.content.categoryIdentifier, SystemArrivalNotices.visitCategory.identifier)
        XCTAssertTrue(SystemArrivalNotices.visitCategory.actions[0].options.contains(.authenticationRequired))
        try service.respond(id: note.id, action: UNNotificationDefaultActionIdentifier)
        XCTAssertEqual(service.reviewing, note)
        XCTAssertTrue(records.visits.isEmpty)
        try service.respond(id: note.id, action: SystemArrivalNotices.skip)
        XCTAssertNil(service.reviewing)
        await service.acceptVisit(tokyo)
        XCTAssertEqual(notices.posted.count, 1)
        await service.acceptVisit(shanghai)
        let next = try XCTUnwrap(notices.posted.last)
        try service.respond(id: next.id, action: SystemArrivalNotices.record, now: next.issued.addingTimeInterval(86_401))
        XCTAssertTrue(records.visits.isEmpty)
        await service.acceptVisit(shanghai)
        let final = try XCTUnwrap(notices.posted.last)
        service.setEnabled(false)
        try service.respond(id: final.id, action: SystemArrivalNotices.record)
        XCTAssertTrue(records.visits.isEmpty)
        XCTAssertTrue(notices.removed.contains(final.id))
        XCTAssertFalse(manager.running || manager.listening)
        XCTAssertNil(defaults.data(forKey: "atlas.arrivalInbox"))
    }
}

extension PhoneLocationTests {
    func testColdStartRevokesInheritedRegistrationAndIgnoresPreOptInVisits() async throws {
        let manager = TestLocationManager()
        manager.authorization = .authorizedAlways
        let notices = TestArrivalNotices()
        let defaults = try preferences()
        let catalog = try GeoCatalog.load()
        let records = library()
        func makeService() -> PhoneLocation {
            PhoneLocation(catalog: catalog, defaults: defaults, library: records, notices: notices,
                          refreshAvailable: { true }, makeManager: { manager })
        }
        let original = makeService()
        original.setActive(true)
        original.setEnabled(true)
        original.setBackground(true, at: shanghai.timestamp.addingTimeInterval(1))
        try await waitForPermission(original)
        original.setActive(false)
        XCTAssertTrue(manager.listening)
        await original.acceptVisit(shanghai)
        XCTAssertTrue(notices.posted.isEmpty)
        notices.authorized = false
        let next = makeService()
        next.setActive(false)
        await next.restoreBackground()
        XCTAssertFalse(manager.listening)
        XCTAssertEqual(next.backgroundState, .needsNotifications)
        XCTAssertEqual(notices.requests, 1)
        manager.listening = true
        let revoked = makeService()
        revoked.setEnabled(false)
        XCTAssertFalse(manager.listening)
        XCTAssertFalse(PhoneLocation.wantsBackground(in: defaults))
    }
}

private final class TestShanghaiVisit: CLVisit {
    override var arrivalDate: Date { Date.now.addingTimeInterval(-1200) }
    override var departureDate: Date { .distantFuture }
    override var coordinate: CLLocationCoordinate2D { .init(latitude: 31.2304, longitude: 121.4737) }
    override var horizontalAccuracy: CLLocationAccuracy { 95 }
}

extension PhoneLocationTests {
    func testVisitDelegateDeliversReminderAndRendersOptInControls() async throws {
        let scene = try await activeMapTestScene()
        let manager = TestLocationManager()
        manager.authorization = .authorizedAlways
        let notices = TestArrivalNotices()
        let records = library()
        let defaults = try preferences()
        let service = PhoneLocation(catalog: try GeoCatalog.load(), defaults: defaults, library: records,
                                    notices: notices, refreshAvailable: { true }, makeManager: { manager })
        service.setActive(true)
        service.setEnabled(true)
        service.setBackground(true, at: Date.now.addingTimeInterval(-3600))
        try await waitForPermission(service)
        service.setActive(false)
        service.locationManager(manager, didVisit: TestShanghaiVisit())
        for _ in 0..<40 where notices.posted.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let reminder = try XCTUnwrap(notices.posted.first)
        XCTAssertEqual(reminder.regionID, "CN-310000")
        XCTAssertFalse(manager.running)
        XCTAssertTrue(records.visits.isEmpty)
        service.setActive(true)
        service.locationManager(manager, didUpdateLocations: [shanghai])
        XCTAssertEqual(service.pendingArrival(for: try XCTUnwrap(PhoneRegionLookup.place(at: shanghai, in: service.catalog))), reminder)
        let screen = NavigationStack {
            List { PhoneLocationSection(library: records, saved: { _ in }) }
                .scrollContentBackground(.hidden).background(PhoneInk.paper)
                .navigationTitle("到访提醒").navigationBarTitleDisplayMode(.inline)
        }
        .environmentObject(service)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .xxLarge)
        .tint(PhoneInk.accent)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: screen)
        window.windowLevel = .normal + 1
        window.isHidden = false
        defer { service.setEnabled(false); window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(500))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Background-visit-preferences-XXL"
        attachment.lifetime = .keepAlways
        add(attachment)
        try service.respond(id: reminder.id, action: UNNotificationDefaultActionIdentifier)
        XCTAssertEqual(service.reviewing, reminder)
        service.dismissReview()
        XCTAssertFalse(service.shouldSuggest(try XCTUnwrap(PhoneRegionLookup.place(at: shanghai, in: service.catalog)), visits: []))
        XCTAssertTrue(records.visits.isEmpty)
    }
}
