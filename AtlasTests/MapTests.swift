import AppKit
import ImageIO
import QuartzCore
import SwiftUI
import XCTest
@testable import Atlas

@MainActor
private final class MapFrameProbe {
    var frames: [String: CGRect] = [:]
}

@MainActor
final class MapTests: XCTestCase {
    func testPrefectureDetailKeepsOnlyExplicitNamesAndStillSelectsWuhan() throws {
        _ = NSApplication.shared
        let catalog = try GeoCatalog.load()
        let canvas = AtlasMapCanvas(frame: CGRect(x: 0, y: 0, width: 720, height: 480))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.orderFront(nil)
        window.displayIfNeeded()
        defer { canvas.shutdown(); window.close() }
        let id = "CN-420100"
        let wuhan = AtlasRouteStop(name: "武汉市", latitude: 30.59, longitude: 114.3)
        canvas.update(catalog: catalog, visited: [id], routes: [], selection: nil, paper: false,
                      reduced: true, request: AtlasMapRequest(action: .locate(wuhan)))
        let plate = try XCTUnwrap(canvas.plate)
        XCTAssertGreaterThan(canvas.viewport.scale, 35)
        XCTAssertTrue(plate.labelFeatures(visited: [id]).allSatisfy { $0.region.kind == .country })
        let ink = MapInkLayer()
        func visibleLabels(_ priority: [AtlasRouteStop]) throws -> Int {
            ink.update(view: canvas.viewport, plate: plate, ink: MapInks(paper: false), visited: [id],
                       drawings: [], playing: nil, progress: nil, time: 0, priority: priority,
                       obstacles: [], fontScale: 1, displayScale: 2)
            let text = try XCTUnwrap(ink.sublayers?.last)
            return text.sublayers?.filter { !$0.isHidden }.count ?? 0
        }
        XCTAssertEqual(try visibleLabels([]), 0)
        XCTAssertEqual(try visibleLabels([wuhan]), 1)
        XCTAssertEqual(try visibleLabels([]), 0)
        var selection: String?
        canvas.onSelection = { selection = $0 }
        let center = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: center, modifierFlags: [],
                timestamp: CACurrentMediaTime(), windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        XCTAssertEqual(selection, id)
    }

    func testZoomBlendsBothWaysAndKeepsPreviousTilesUntilReplacementIsReady() async throws {
        _ = NSApplication.shared
        let plate = MapPlate(catalog: try GeoCatalog.load())
        let map = MapBasemapLayer()
        let size = CGSize(width: 480, height: 360)
        let host = NSView(frame: CGRect(origin: .zero, size: size))
        host.wantsLayer = true
        let window = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let root = try XCTUnwrap(host.layer)
        root.addSublayer(map.terrain)
        root.addSublayer(map.cityBorders)
        window.orderFront(nil)
        window.displayIfNeeded()
        defer { map.suspend(); window.close() }
        let center = AtlasProjection.project(GeoPoint(longitude: 114.3, latitude: 30.59))
        let base = MapViewport(size: size, camera: MapCamera()).baseScale
        func zoom(_ scale: CGFloat, reduced: Bool = false) {
            let camera = MapCamera(center: center, zoom: scale / base)
            map.update(plate: plate, view: MapViewport(size: size, camera: camera),
                       paper: false, displayScale: 2, reduced: reduced)
        }
        for scale in [10, 12, 14, 18, 22, 18, 14, 12, 10] {
            zoom(CGFloat(scale))
            let detail = try XCTUnwrap(map.terrain.sublayers?.first?.sublayers?.last)
            XCTAssertEqual(map.cityBorders.opacity, scale < 12 ? 0 : (scale == 12 ? 0.5 : 1), accuracy: 0.001)
            XCTAssertEqual(detail.opacity, scale < 18 ? 0 : (scale == 18 ? 0.5 : 1), accuracy: 0.001)
        }
        let borders = try XCTUnwrap(map.cityBorders.sublayers?.first)
        func waitForGrid(after old: CALayer?) async throws -> CALayer {
            let deadline = CACurrentMediaTime() + 5
            while CACurrentMediaTime() < deadline {
                if let grid = borders.sublayers?.last, grid !== old { return grid }
                try await Task.sleep(for: .milliseconds(10))
            }
            return try XCTUnwrap(nil, "The complete grid should reach the compositor")
        }
        zoom(24, reduced: true)
        let previous = try await waitForGrid(after: nil)
        XCTAssertNil(previous.animation(forKey: "atlas.level"))
        XCTAssertTrue(previous.sublayers?.contains { $0.contents != nil } == true)
        zoom(42)
        XCTAssertTrue(borders.sublayers?.last === previous)
        let replacement = try await waitForGrid(after: previous)
        XCTAssertNotNil(replacement.animation(forKey: "atlas.level"))
        zoom(42, reduced: true)
        XCTAssertNil(replacement.animation(forKey: "atlas.level"))
        XCTAssertNil(previous.superlayer)
    }

    func testProjectionPolesSeamAndPacificViewport() throws {
        for latitude in [-90.0, -80, -23.4, 0, 31.2, 68, 90] {
            for longitude in [-180.0, -75, 0, 120, 179.999] {
                let point = GeoPoint(longitude: longitude, latitude: latitude)
                let decoded = try XCTUnwrap(AtlasProjection.unproject(AtlasProjection.project(point)))
                XCTAssertEqual(decoded.longitude, longitude, accuracy: 0.00001)
                XCTAssertEqual(decoded.latitude, latitude, accuracy: 0.00001)
            }
        }
        XCTAssertNil(AtlasProjection.unproject(CGPoint(x: 0, y: AtlasProjection.polarY + 1)))
        let rect = try XCTUnwrap(AtlasProjection.envelope([CGPoint(x: 178, y: -20), CGPoint(x: -179, y: 37)]))
        XCTAssertEqual(rect.width, 3, accuracy: 0.00001)
        XCTAssertEqual(rect.height, 57, accuracy: 0.00001)
        let wide = MapViewport(size: CGSize(width: 1400, height: 430), camera: MapCamera())
        XCTAssertEqual(wide.chartBounds.width / wide.scale, 360, accuracy: 0.00001)
    }

    func testGreatCircleContinuityAntipodesAndMultipleStops() throws {
        let tokyo = AtlasRouteStop(name: "东京", latitude: 35.68, longitude: 139.69)
        let sf = AtlasRouteStop(name: "旧金山", latitude: 37.77, longitude: -122.42)
        let helsinki = AtlasRouteStop(name: "赫尔辛基", latitude: 60.17, longitude: 24.94)
        let drawing = AtlasRouteDrawing(AtlasRoute(id: "pacific", title: "跨太平洋", stops: [tokyo,sf,helsinki]))
        XCTAssertEqual(drawing.legs.count, 2)
        let pacific = drawing.legs[0]
        XCTAssertGreaterThan(pacific.lengthKilometers, 8100)
        XCTAssertLessThan(pacific.lengthKilometers, 8500)
        XCTAssertGreaterThan(try XCTUnwrap(AtlasProjection.unproject(pacific.point(at: 0.5))).latitude, 47)
        XCTAssertGreaterThan(try XCTUnwrap(pacific.points.last).x, 180)
        for (a,b) in zip(pacific.points, pacific.points.dropFirst()) { XCTAssertLessThan(abs(b.x - a.x), 2) }
        XCTAssertEqual(drawing.legs[1].points.first, pacific.points.last)
        let quarter = try XCTUnwrap(drawing.position(at: pacific.duration * 0.25))
        XCTAssertEqual(quarter.fraction, 0.15625, accuracy: 0.000001)
        XCTAssertEqual(drawing.position(at: pacific.duration + 0.25)?.fraction, 1)
        XCTAssertEqual(drawing.position(at: pacific.duration + 0.46)?.leg, 1)
        XCTAssertEqual(drawing.position(at: drawing.duration)?.fraction, 1)
        let same = AtlasRouteLeg(from: tokyo.coordinate, to: tokyo.coordinate)
        let opposed = AtlasRouteLeg(from: GeoPoint(longitude: 0, latitude: 0), to: GeoPoint(longitude: 180, latitude: 0))
        XCTAssertTrue((same.points + opposed.points).allSatisfy { $0.x.isFinite && $0.y.isFinite })
        XCTAssertEqual(same.lengthKilometers, 0, accuracy: 0.001)
    }

    func testCameraFlightUsesShortestSeamAndPullsBackBetweenDistantStops() {
        let start = MapCamera(center: CGPoint(x: 175, y: 15), zoom: 36)
        let view = MapViewport(size: CGSize(width: 850, height: 500), camera: start)
        let end = MapCamera(center: CGPoint(x: -174, y: -41), zoom: 36)
        let flight = MapCameraFlight(from: start, to: end, viewport: view, start: 0, duration: 0.6)
        let middle = flight.position(at: 0.5)
        XCTAssertEqual(middle.center.x, 180.5, accuracy: 0.0001)
        XCTAssertLessThan(middle.zoom, 8)
        XCTAssertEqual(flight.position(at: 0).zoom, 36, accuracy: 0.0001)
        XCTAssertEqual(flight.position(at: 1).zoom, 36, accuracy: 0.0001)
        XCTAssertEqual(flight.position(at: 1).center.x, 186, accuracy: 0.0001)
    }

    func testHiddenCanvasPreservesCameraDefersRequestsAndCancelsPlayback() async throws {
        let catalog = try GeoCatalog.load()
        let canvas = AtlasMapCanvas(frame: CGRect(x: 0, y: 0, width: 780, height: 450))
        defer { canvas.shutdown() }
        let stops = [AtlasRouteStop(name: "巴黎", latitude: 48.86, longitude: 2.35),
                     AtlasRouteStop(name: "罗马", latitude: 41.90, longitude: 12.50)]
        let first = AtlasRoute(id: "a", title: "旅行一", stops: stops)
        let other = AtlasRoute(id: "b", title: "旅行二", stops: stops.reversed())
        func update(_ active: Bool, _ routes: [AtlasRoute], _ request: AtlasMapRequest?, reduced: Bool = false) {
            canvas.update(catalog: catalog, visited: [], routes: routes, selection: nil, paper: false,
                          reduced: reduced, request: request, isActive: active)
        }
        var changes: [String?] = []
        canvas.onPlayback = { changes.append($0) }
        let play = AtlasMapRequest(action: .playRoute(first.id))
        update(true, [first, other], play)
        update(true, [other, first], play)
        XCTAssertEqual(changes, [first.id])
        update(false, [other, first], play)
        let hidden = canvas.viewport.camera
        XCTAssertEqual(changes, [first.id, nil])
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertEqual(canvas.viewport.camera, hidden)
        update(true, [other, first], play)
        XCTAssertEqual(changes, [first.id, nil], "Returning to the chart must preserve its last view")
        let focus = AtlasMapRequest(action: .focus("CN-310000"))
        update(false, [], focus, reduced: true)
        XCTAssertEqual(canvas.viewport.camera, hidden)
        update(true, [], focus, reduced: true)
        XCTAssertGreaterThan(canvas.viewport.camera.zoom, 30)
        XCTAssertGreaterThan(canvas.viewport.camera.center.x, 120)
        canvas.perform(.world)
        update(true, [], focus, reduced: true)
        XCTAssertEqual(canvas.viewport.camera.zoom, MapCameraLimits(size: canvas.bounds.size).minimumZoom)
        XCTAssertEqual(canvas.viewport.chartBounds.height, canvas.bounds.height, accuracy: 1e-6)
        XCTAssertEqual(canvas.viewport.camera.center.y, 0)
    }

    func testMapControlsAndBothChartPalettesInNativeWindow() async throws {
        _ = NSApplication.shared
        let catalog = try GeoCatalog.load()
        let suite = "Atlas.MapTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let route = AtlasRoute(id: "atlantic", title: "跨大西洋", stops: [
            AtlasRouteStop(name: "巴黎", latitude: 48.86, longitude: 2.35),
            AtlasRouteStop(name: "纽约", latitude: 40.71, longitude: -74.01)])
        let probe = MapFrameProbe()
        let component = AtlasMapView(catalog: catalog, visitedIDs: ["FRA","USA","JPN"], routes: [route],
                                     selection: .constant(nil), request: AtlasMapRequest(action: .world))
            .defaultAppStorage(preferences)
            .onPreferenceChange(MapObstacleFrames.self) { probe.frames = $0 }
        let host = NSHostingController(rootView: component)
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 900, height: 490))
        window.orderFront(nil)
        defer { window.close() }

        func click(_ point: CGPoint, in target: NSWindow) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                target.sendEvent(event)
            }
        }
        func clickTool(_ id: String) throws {
            let rect = try XCTUnwrap(probe.frames[id], "Expected a visible tool " + id)
            let p = CGPoint(x: rect.midX, y: host.view.bounds.height - rect.midY)
            try click(p, in: window)
        }
        func capture(_ name: String, in target: NSWindow) throws -> Data {
            let view = try XCTUnwrap(target.contentView)
            view.layoutSubtreeIfNeeded()
            target.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            if let map = canvas(in: view) {
                // AppKit's view cache skips retained layers below SwiftUI's hosting surface.
                let root = try XCTUnwrap(map.layer)
                let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
                let context = graphics.cgContext
                context.concatenate(context.ctm.inverted())
                context.scaleBy(x: CGFloat(bitmap.pixelsWide) / map.bounds.width,
                                y: CGFloat(bitmap.pixelsHigh) / map.bounds.height)
                root.render(in: context)
                context.flush()
            } else {
                view.cacheDisplay(in: view.bounds, to: bitmap)
            }
            let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            if let folder = ProcessInfo.processInfo.environment["ATLAS_SCREENSHOT_DIRECTORY"] {
                let url = URL(fileURLWithPath: folder, isDirectory: true)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try bytes.write(to: url.appendingPathComponent(name + ".png"), options: .atomic)
                if ProcessInfo.processInfo.environment["ATLAS_MAP_COMPOSITOR"] == "1" {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    process.arguments = ["-x", "-o", "-l", String(target.windowNumber),
                                         url.appendingPathComponent(name + "-window.png").path]
                    try process.run()
                    process.waitUntilExit()
                    XCTAssertEqual(process.terminationStatus, 0)
                }
            }
            let attachment = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.png")
            attachment.name = name; attachment.lifetime = .keepAlways
            add(attachment)
            return bytes
        }

        try await Task.sleep(for: .milliseconds(900))
        func canvas(in view: NSView) -> AtlasMapCanvas? {
            if let map = view as? AtlasMapCanvas { return map }
            return view.subviews.lazy.compactMap { canvas(in: $0) }.first
        }
        let map = try XCTUnwrap(canvas(in: host.view))
        let blue = try capture("Atlas-map-blue", in: window)
        try clickTool("map.zoomIn")
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertGreaterThan(map.viewport.camera.zoom, 1)
        map.perform(.world)
        let existingWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        try clickTool("map.appearance")
        try await Task.sleep(for: .milliseconds(350))
        let popover = try XCTUnwrap(NSApp.windows.first { $0.isVisible && !existingWindows.contains($0.windowNumber) })
        let area = try XCTUnwrap(popover.contentView?.bounds)
        _ = try capture("Atlas-map-appearance", in: popover)
        try click(CGPoint(x: area.width * 0.72, y: area.midY), in: popover)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(preferences.bool(forKey: "atlas.map.paper"))
        let paper = try capture("Atlas-map-paper", in: window)
        XCTAssertNotEqual(blue, paper)
        XCTAssertEqual(map.viewport.camera.zoom, 1)
        window.setContentSize(NSSize(width: 640, height: 410))
        try await Task.sleep(for: .milliseconds(240))
        try clickTool("map.replay")
        try await Task.sleep(for: .milliseconds(1100))
        let zoomBox = try XCTUnwrap(probe.frames["map.zoom"])
        let player = try XCTUnwrap(probe.frames["map.player"])
        XCTAssertGreaterThan(player.width, 140)
        XCTAssertLessThan(zoomBox.width, 54)
        XCTAssertGreaterThan(player.minX, host.view.bounds.width / 2)
        _ = try capture("Atlas-map-replay-compact", in: window)
        try clickTool("map.replay.stop")
    }

    func testLetteringReservesRealSurfacesAndPicksAvailableAnchor() throws {
        let size = CGSize(width: 600, height: 450)
        let sheet = CGRect(x: 22, y: 272, width: 260, height: 115)
        let insideSheet = CGRect(x: 35, y: 300, width: 90, height: 20)
        var space = MapLettering(size: size, surfaces: [insideSheet, sheet])
        XCTAssertEqual(space.surfaces.count, 1)
        let label = CGSize(width: 60, height: 18)
        let blocked = CGPoint(x: sheet.midX, y: sheet.midY)
        let available = CGPoint(x: 300, y: 150)
        let placed = try XCTUnwrap(space.reserve(label, centers: [blocked, available]))
        XCTAssertEqual(placed.midY, available.y)
        XCTAssertNil(space.reserve(label, centers: [available]))
        XCTAssertNil(space.reserve(label, centers: [.zero]))
    }

    func testChartLabelContrastOnEachPrintedSurface() throws {
        func luminance(_ color: NSColor) throws -> Double {
            let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
            func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        for paper in [true, false] {
            let ink = MapInks(paper: paper)
            for pair in [(ink.text, ink.ocean), (ink.oceanText, ink.ocean), (ink.landText, ink.land), (ink.visitedText, ink.visited)] {
                let a = try luminance(pair.0), b = try luminance(pair.1)
                XCTAssertGreaterThanOrEqual((max(a,b) + 0.05) / (min(a,b) + 0.05), 4.5)
            }
        }
    }

    func testVoiceOverMapActionsAndExportIndependenceFromHUD() throws {
        let catalog = try GeoCatalog.load()
        let map = AtlasMapCanvas(frame: CGRect(x: 0, y: 0, width: 760, height: 480))
        let window = NSWindow(contentRect: map.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = map
        defer { map.shutdown(); window.close() }
        let ids: Set<String> = ["FRA", "CN-310000"]
        func update(_ rects: [CGRect], striped: Bool = false, textScale: CGFloat = 1) {
            map.update(catalog: catalog, visited: ids, routes: [], selection: nil, paper: true,
                       reduced: true, request: nil, obstacles: rects, differentiated: striped, textScale: textScale)
        }
        update([])
        let actions = map.accessibilityCustomActions() ?? []
        let next = try XCTUnwrap(actions.first { $0.name == "查看下一个到访地区" }?.handler)
        var selections: [String?] = []
        map.onSelection = { selections.append($0) }
        XCTAssertTrue(next())
        XCTAssertTrue(next())
        XCTAssertEqual(selections, ["CN-310000", "FRA"])
        XCTAssertTrue((map.accessibilityValue() as? String)?.contains("法国") == true)
        let pan = try XCTUnwrap(actions.first { $0.name == "向东平移" }?.handler)
        let prior = map.viewport.camera.center.x
        XCTAssertTrue(pan())
        XCTAssertGreaterThan(map.viewport.camera.center.x, prior)
        update([])
        let normal = try map.snapshotPNG(scope: .world)
        update([map.bounds])
        XCTAssertEqual(try map.snapshotPNG(scope: .world), normal)
        update([map.bounds], striped: true)
        XCTAssertNotEqual(try map.snapshotPNG(scope: .world), normal)
        update([], textScale: 1.45)
        XCTAssertNotEqual(try map.snapshotPNG(scope: .world), normal)
    }

    private func liveBitmap(_ canvas: AtlasMapCanvas) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        return rep
    }

    func testScopePrintsKeepGeographyAndRoutesWhenLiveViewportChanges() throws {
        let catalog = try GeoCatalog.load()
        let stops = [AtlasRouteStop(name: "上海", latitude: 31.23, longitude: 121.47),
                     AtlasRouteStop(name: "巴黎", latitude: 48.86, longitude: 2.35)]
        let route = AtlasRoute(id: "trip", title: "春日旅行", stops: stops)
        let map = AtlasMapCanvas(frame: CGRect(x: 0, y: 0, width: 500, height: 350))
        defer { map.shutdown() }
        let visited: Set<String> = ["FRA", "CN-310000", "CN-110000"]
        func update(routes: [AtlasRoute], selection: String? = nil, action: AtlasMapRequest.Action? = nil) {
            map.update(catalog: catalog, visited: visited, routes: routes, selection: selection, paper: true,
                       reduced: false, request: action.map(AtlasMapRequest.init(action:)))
        }
        update(routes: [route])
        var sheets: [AtlasExportScope: Data] = [:]
        for scope in AtlasExportScope.allCases {
            let data = try map.snapshotPNG(scope: scope)
            sheets[scope] = data
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, Int(scope.imageSize.width))
            XCTAssertEqual(image.height, Int(scope.imageSize.height + scope.footerHeight))
            if let path = ProcessInfo.processInfo.environment["ATLAS_SCREENSHOT_DIRECTORY"] {
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent(scope.filename))
            }
        }
        XCTAssertNotEqual(sheets[.world], sheets[.china])
        map.setFrameSize(CGSize(width: 1100, height: 380))
        update(routes: [route], selection: "FRA", action: .playRoute(route.id))
        let liveCamera = map.viewport.camera
        for scope in AtlasExportScope.allCases {
            XCTAssertEqual(try map.snapshotPNG(scope: scope), sheets[scope], scope.title)
        }
        XCTAssertEqual(map.viewport.camera, liveCamera)
        update(routes: [], selection: "FRA", action: .locate(stops[1]))
        XCTAssertNotEqual(try map.snapshotPNG(scope: .world), sheets[.world], "A selected itinerary should be printed in full.")
    }

    func testNativePolygonFillsAndAttributedPNG() throws {
        let catalog = try GeoCatalog.load()
        let canvas = AtlasMapCanvas(frame: CGRect(x: 0, y: 0, width: 900, height: 490))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { canvas.shutdown(); window.close() }
        for id in ["FRA","CN-310000"] {
            canvas.update(catalog: catalog, visited: [], routes: [], selection: nil, paper: false,
                          reduced: true, request: AtlasMapRequest(action: .focus(id)))
            let before = try liveBitmap(canvas)
            canvas.update(catalog: catalog, visited: [id], routes: [], selection: nil, paper: false,
                          reduced: true, request: nil)
            let after = try liveBitmap(canvas)
            var illuminated = 0
            var background = 0
            for x in stride(from: 30, to: after.pixelsWide - 30, by: 20) {
                for y in stride(from: 30, to: after.pixelsHigh - 30, by: 20) {
                    let color = try XCTUnwrap(after.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    let prior = try XCTUnwrap(before.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    if color.redComponent > prior.redComponent + 0.2 && color.redComponent > color.blueComponent + 0.2 {
                        illuminated += 1
                    }
                    if abs(color.redComponent - prior.redComponent) < 0.01 { background += 1 }
                }
            }
            XCTAssertGreaterThan(illuminated, 65, "Region must have a polygonal interior")
            XCTAssertGreaterThan(background, illuminated, "Independent neighboring terrain must retain its original color")
            let scope: AtlasExportScope = id == "FRA" ? .world : .china
            let data = try canvas.snapshotPNG(scope: scope)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
            let xmp = try XCTUnwrap(CGImageMetadataCreateXMPData(metadata, nil) as Data?)
            let metadataText = String(decoding: xmp, as: UTF8.self)
            XCTAssertTrue(metadataText.contains("creativecommons.org/licenses/by/4.0"))
            XCTAssertTrue(metadataText.contains("zenodo"))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "Map-highlight-" + id
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testNativePlaybackMovesCameraStopsAtArrivalAndRespectsReducedMotion() async throws {
        let catalog = try GeoCatalog.load()
        let stops = [AtlasRouteStop(name: "上海", latitude: 31.23, longitude: 121.47),
                     AtlasRouteStop(name: "苏州", latitude: 31.30, longitude: 120.58),
                     AtlasRouteStop(name: "杭州", latitude: 30.27, longitude: 120.15)]
        let route = AtlasRoute(id: "delta", title: "江南", stops: stops)
        let canvas = AtlasMapCanvas(frame: CGRect(x: 0, y: 0, width: 780, height: 470))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { canvas.shutdown(); window.close() }
        var changes: [String?] = []
        var legs: [Int] = []
        var arrivals: [String?] = []
        canvas.onArrival = { arrivals.append($0) }
        canvas.onPlayback = { changes.append($0) }
        canvas.onPlaybackLeg = { legs.append($0) }
        let request = AtlasMapRequest(action: .playRoute(route.id))
        func update(_ request: AtlasMapRequest?, reduced: Bool) {
            canvas.update(catalog: catalog, visited: [], routes: [route], selection: nil, paper: false,
                          reduced: reduced, request: request)
        }
        update(request, reduced: false)
        update(request, reduced: false)
        try await Task.sleep(for: .milliseconds(1400))
        let firstPosition = canvas.viewport.camera.center
        let firstFrame = try XCTUnwrap(liveBitmap(canvas).representation(using: .png, properties: [:]))
        try await Task.sleep(for: .milliseconds(1000))
        XCTAssertGreaterThan(abs(canvas.viewport.camera.center.x - firstPosition.x), 0.1)
        XCTAssertNotEqual(try liveBitmap(canvas).representation(using: .png, properties: [:]), firstFrame)
        for _ in 0..<70 where changes.count < 2 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes[0], route.id)
        XCTAssertEqual(legs, [1])
        XCTAssertEqual(arrivals, [route.id])
        XCTAssertNil(changes.last ?? nil)
        let arrival = AtlasProjection.project(stops[2].coordinate)
        XCTAssertEqual(canvas.viewport.camera.center.x, arrival.x, accuracy: 0.00001)
        XCTAssertEqual(canvas.viewport.camera.center.y, arrival.y, accuracy: 0.00001)
        canvas.perform(.world)
        update(AtlasMapRequest(action: .playRoute(route.id)), reduced: true)
        XCTAssertEqual(changes.count, 2, "Reduced Motion should complete the route synchronously")
        XCTAssertEqual(arrivals, [route.id, nil, route.id])
        XCTAssertEqual(canvas.viewport.camera.center.x, arrival.x, accuracy: 0.00001)
    }
}
