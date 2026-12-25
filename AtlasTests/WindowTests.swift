import AppKit
import SwiftUI
import XCTest

@testable import Atlas

/// Renders the shipping NSViewRepresentable and SwiftUI pages on a real macOS window.
@MainActor
final class WindowTests: XCTestCase {
    func testWindowSizesAppearancesAndLibraryViews() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = TravelLibrary(directory: directory)
        let state = AtlasState()
        let preferences = try XCTUnwrap(
            UserDefaults(suiteName: "Atlas.WindowTest." + directory.lastPathComponent))
        preferences.set(true, forKey: "atlas.reduceMotion")
        let host = NSHostingController(
            rootView: AtlasWindow(library: library, state: state)
                .defaultAppStorage(preferences).environment(\.locale, Locale(identifier: "zh_CN"))
                .environment(\.measuresEditorControls, true))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 1180, height: 730))
        window.appearance = NSAppearance(named: .aqua)
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        let catalog = try GeoCatalog.load()
        for _ in 0..<60 {
            if findMap(in: host.view) != nil { break }
            try await Task.sleep(for: .milliseconds(80))
        }
        let map = try XCTUnwrap(findMap(in: host.view))
        XCTAssertGreaterThan(map.bounds.width, 760)
        let chartFrame = map.convert(map.bounds, to: host.view)
        XCTAssertEqual(chartFrame.height, host.view.bounds.height, accuracy: 2, "The chart fills the work area vertically.")
        XCTAssertEqual(chartFrame.maxX, host.view.bounds.maxX, accuracy: 2, "The chart meets the window edge.")
        try await capture(window, "Atlas-first-launch")
        let journey = Journey(name: "初夏，沿海向西", notes: "从太平洋西岸到塞纳河畔。")
        try library.save(journey)
        for (i, query) in ["Tokyo", "Seoul", "上海市", "Paris"].enumerated() {
            let place = try XCTUnwrap(catalog.search(query).first)
            var v = Visit()
            v.placeName = place.name
            v.regionID = place.regionID
            v.countryID = place.countryID
            v.countryName = place.countryName
            v.city = place.cityName ?? ""
            v.latitude = place.coordinate.latitude
            v.longitude = place.coordinate.longitude
            v.journeyID = journey.id
            v.arrival = TravelDay.normalized(Date(timeIntervalSince1970: 1_780_270_000 + Double(i) * 172_800))
            try library.save(v)
        }
        state.mapRequest = AtlasMapRequest(action: .world)
        try await capture(window, "Atlas-recorded-world")
        XCTAssertEqual(chartFrame.minX, host.view.bounds.minX, accuracy: 2)
        state.contents = true
        try await capture(window, "Atlas-contents")
        state.contents = false
        XCTAssertEqual(map.visitedIDs.count, 4)
        XCTAssertTrue(map.drawings.isEmpty)
        state.replay(journey)
        try await Task.sleep(for: .milliseconds(360))
        XCTAssertEqual(map.drawings.map { $0.route.id }, [journey.id.uuidString])
        XCTAssertEqual(map.drawings.first?.legs.count, 3)
        map.perform(.stop)
        try await Task.sleep(for: .milliseconds(360))
        XCTAssertNil(state.routeID)
        XCTAssertTrue(map.drawings.isEmpty)
        XCTAssertEqual(map.visitedIDs.count, 4)
        state.showRegion("CN-310000")
        try await capture(window, "Shanghai-boundary")
        window.setContentSize(NSSize(width: 900, height: 580))
        try await capture(window, "Atlas-compact")
        XCTAssertGreaterThan(map.bounds.width, 600)
        window.setContentSize(NSSize(width: 1180, height: 730))
        window.appearance = NSAppearance(named: .darkAqua)
        try await capture(window, "Atlas-night")
        window.appearance = NSAppearance(named: .aqua)
        for dest in [AtlasSection.journeys, .timeline, .places, .insights] {
            state.navigate(dest)
            if dest == .insights {try await Task.sleep(for: .seconds(1))}
            try await capture(window, "Atlas-section-" + String(dest.rawValue))
        }
        state.navigate(.journeys)
        state.openJourney = journey.id
        try await capture(window, "Atlas-journey-detail")
    }

    func testNavigationKeepsCameraDrillDownAndNativeSheet() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try XCTUnwrap(UserDefaults(suiteName: "Atlas.MotionTest." + directory.lastPathComponent))
        defer {
            try? FileManager.default.removeItem(at: directory)
            preferences.removePersistentDomain(forName: "Atlas.MotionTest." + directory.lastPathComponent)
        }
        let library = TravelLibrary(directory: directory)
        let journey = Journey(name: "江南初夏", notes: "沿着黄浦江散步。")
        try library.save(journey)
        var visit = Visit()
        visit.placeName = "上海市"
        visit.city = "上海市"
        visit.countryID = "CHN"
        visit.countryName = "中国"
        visit.cityID = "CN-310000"
        visit.regionID = "CN-310000"
        visit.latitude = 31.23
        visit.longitude = 121.47
        visit.arrival = try XCTUnwrap(EditorCalendar.parse("2026-06-06"))
        visit.departure = try XCTUnwrap(EditorCalendar.parse("2026-06-09"))
        visit.notes = "傍晚的轮渡经过外滩，风里带着水汽。"
        visit.journeyID = journey.id
        try library.save(visit)
        let state = AtlasState()
        let host = NSHostingController(rootView: AtlasWindow(library: library, state: state)
            .defaultAppStorage(preferences).environment(\.locale, Locale(identifier: "zh_CN"))
                .environment(\.measuresEditorControls, true))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 1180, height: 730))
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        for _ in 0..<80 {
            if findMap(in: host.view) != nil { break }
            try await Task.sleep(for: .milliseconds(60))
        }
        let map = try XCTUnwrap(findMap(in: host.view))
        state.mapRequest = AtlasMapRequest(action: .world)
        try await Task.sleep(for: .milliseconds(780))
        var finishRecording: (() async throws -> Void)?
        if #available(macOS 15, *),
           let path = ProcessInfo.processInfo.environment["ATLAS_NAVIGATION_MOVIE"] {
            let recording = InteractionRecording()
            try await recording.start(window: window, outputURL: URL(fileURLWithPath: path))
            finishRecording = { try await recording.stop() }
            try await Task.sleep(for: .milliseconds(680))
        }
        state.showRegion("CN-310000")
        try await Task.sleep(for: .milliseconds(1250))
        let camera = map.viewport.camera
        let mapSize = map.viewport.size
        state.selectSection(.journeys)
        state.openJourney = journey.id
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertFalse(map.acceptsFirstResponder)
        if finishRecording != nil { try await Task.sleep(for: .milliseconds(740)) }
        state.selectSection(.map)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertTrue(map === findMap(in: host.view))
        XCTAssertTrue(map.acceptsFirstResponder)
        XCTAssertEqual(map.viewport.camera, camera, "Returning to the map must preserve the exact camera.")
        XCTAssertEqual(map.viewport.size, mapSize)
        if finishRecording != nil { try await Task.sleep(for: .milliseconds(650)) }
        state.selectSection(.journeys)
        XCTAssertEqual(state.openJourney, journey.id)
        state.selectSection(.journeys)
        XCTAssertNil(state.openJourney)

        state.sheet = .detail(visit.id)
        for _ in 0..<45 {
            if window.attachedSheet != nil { break }
            try await Task.sleep(for: .milliseconds(60))
        }
        let sheet = try XCTUnwrap(window.attachedSheet)
        if finishRecording != nil { try await Task.sleep(for: .milliseconds(850)) }
        state.sheet = .visit(visit, nil, nil)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertTrue(window.attachedSheet === sheet)
        XCTAssertGreaterThan(sheet.frame.height, 490)
        if finishRecording != nil {
            let view = try XCTUnwrap(sheet.contentView)
            let anchor = try XCTUnwrap(findAnchor("visit.arrival", in: view))
            let rect = anchor.convert(anchor.bounds, to: nil)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            try click(point, in: sheet)
            try await Task.sleep(for: .milliseconds(1350))
        }
        state.sheet = nil
        for _ in 0..<45 {
            if window.attachedSheet == nil { break }
            try await Task.sleep(for: .milliseconds(60))
        }
        XCTAssertNil(window.attachedSheet)
        if let finishRecording {
            state.selectSection(.map)
            try await Task.sleep(for: .milliseconds(560))
            try await finishRecording()
        }
    }

    func testChartMenuOpensAtlasSources() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = TravelLibrary(directory: folder)
        let state = AtlasState()
        let controller = NSHostingController(rootView: AtlasWindow(library: library, state: state))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1080, height: 690))
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        for _ in 0..<60 {
            if findMap(in: controller.view) != nil { break }
            try await Task.sleep(for: .milliseconds(80))
        }
        try await Task.sleep(for: .milliseconds(350))
        let map = try XCTUnwrap(findMap(in: controller.view))
        let visible = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        try click(map.convert(CGPoint(x: 238, y: 32), to: nil), in: window)
        try await Task.sleep(for: .milliseconds(320))
        let menu = try XCTUnwrap(NSApp.windows.first { $0.isVisible && !visible.contains($0.windowNumber) })
        let menuView = try XCTUnwrap(menu.contentView)
        try click(CGPoint(x: menuView.bounds.midX, y: 26), in: menu)
        try await Task.sleep(for: .milliseconds(400))
        guard case .mapSources = state.sheet else { return XCTFail("地图菜单应打开地图资料。") }
        XCTAssertNotNil(window.attachedSheet)
        state.sheet = nil
    }

    func testFullBleedChartWithLongPlaceAtXXLarge() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try XCTUnwrap(UserDefaults(suiteName: "Atlas.LayoutTest." + folder.lastPathComponent))
        preferences.set(true, forKey: "atlas.reduceMotion")
        preferences.set(true, forKey: "atlas.map.paper")
        defer {
            try? FileManager.default.removeItem(at: folder)
            preferences.removePersistentDomain(forName: "Atlas.LayoutTest." + folder.lastPathComponent)
        }
        let state = AtlasState()
        let library = TravelLibrary(directory: folder)
        let sample = ChartFrameSample()
        let host = NSHostingController(rootView: AtlasWindow(library: library, state: state)
            .defaultAppStorage(preferences)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.dynamicTypeSize, .xxLarge)
            .onPreferenceChange(MapObstacleFrames.self) { frames in
                Task { @MainActor in sample.values = frames }
            })
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.setContentSize(NSSize(width: 900, height: 580))
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        let catalog = try GeoCatalog.load()
        let chosen = try XCTUnwrap(catalog.countries.max(by: { $0.name.count < $1.name.count }))
        state.showRegion(chosen.id)
        for _ in 0..<70 {
            if sample.values["place-slip"] != nil, findMap(in: host.view) != nil { break }
            try await Task.sleep(for: .milliseconds(65))
        }
        try await capture(window, "Atlas-paper-XXL")
        let map = try XCTUnwrap(findMap(in: host.view))
        let bounds = map.bounds.insetBy(dx: -1, dy: -1)
        let menu = try XCTUnwrap(sample.values["chart-menu"])
        let actions = try XCTUnwrap(sample.values["window-actions"])
        let slip = try XCTUnwrap(sample.values["place-slip"])
        for rect in [menu, actions, slip] {
            XCTAssertFalse(rect.isEmpty)
            XCTAssertTrue(bounds.contains(rect), "Floating content fits in the compact chart.")
        }
        XCTAssertFalse(menu.intersects(actions))
        XCTAssertFalse(slip.intersects(menu) || slip.intersects(actions))
        XCTAssertLessThan(slip.maxX, bounds.maxX - 65)
    }

    func testFilteredMapSlipOpensItsJourneyInsteadOfUnrelatedLastVisit() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = TravelLibrary(directory: folder)
        let catalog = try GeoCatalog.load()
        let journey = Journey(name: "江南春天")
        try library.save(journey)
        for (i, query) in ["上海", "南京", "Paris"].enumerated() {
            let place = try XCTUnwrap(catalog.search(query).first)
            var visit = Visit()
            visit.placeName = place.name; visit.regionID = place.regionID
            visit.countryID = place.countryID; visit.countryName = place.countryName
            visit.city = place.cityName ?? ""; visit.latitude = place.coordinate.latitude; visit.longitude = place.coordinate.longitude
            visit.arrival = TravelDay.normalized(Date(timeIntervalSince1970: 1_750_000_000 + Double(i) * 86400))
            visit.journeyID = i < 2 ? journey.id : nil
            try library.save(visit)
        }
        let state = AtlasState()
        state.routeID = journey.id.uuidString
        let frames = ChartFrameSample()
        let host = NSHostingController(rootView: AtlasWindow(library: library, state: state)
            .onPreferenceChange(MapObstacleFrames.self) { value in Task { @MainActor in frames.values = value } })
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 1070, height: 690))
        window.isReleasedWhenClosed = false
        window.center(); window.orderFront(nil)
        defer { window.close() }
        for _ in 0..<60 {
            if frames.values["place-slip"] != nil { break }
            try await Task.sleep(for: .milliseconds(75))
        }
        try await Task.sleep(for: .milliseconds(350))
        let map = try XCTUnwrap(findMap(in: host.view))
        let slip = try XCTUnwrap(frames.values["place-slip"])
        try click(map.convert(CGPoint(x: slip.midX, y: slip.midY), to: nil), in: window)
        try await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.section, .journeys)
        XCTAssertEqual(state.openJourney, journey.id)
        XCTAssertNil(state.routeID)
        XCTAssertNil(state.sheet)
    }

    private func click(_ point: CGPoint, in target: NSWindow) throws {
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0))
            target.sendEvent(event)
        }
    }

    private func findAnchor(_ id: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == "atlas.measure." + id { return view }
        for child in view.subviews { if let found = findAnchor(id, in: child) { return found } }
        return nil
    }

    private func findMap(in view: NSView) -> AtlasMapCanvas? {
        if let map = view as? AtlasMapCanvas { return map }
        for sub in view.subviews { if let map = findMap(in: sub) { return map } }
        return nil
    }

    private func capture(_ window: NSWindow, _ name: String) async throws {
        try await Task.sleep(for: .milliseconds(320))
        let view = try XCTUnwrap(window.contentView)
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(bytes.count, 12_000)
        if let folder = ProcessInfo.processInfo.environment["ATLAS_SCREENSHOT_DIRECTORY"] {
            let directory = URL(fileURLWithPath:folder,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            // Glass and AppKit surfaces are composited by WindowServer.
            let picture = directory.appendingPathComponent(name + ".png")
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l" + String(window.windowNumber), picture.path]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
        }
        let attachment = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.png")
        attachment.name = name + ".png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor private final class ChartFrameSample {
    var values: [String: CGRect] = [:]
}
