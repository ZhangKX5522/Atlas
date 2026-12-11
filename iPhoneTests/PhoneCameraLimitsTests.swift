import XCTest
import UIKit
@testable import Atlas

final class PhoneCameraLimitsTests: XCTestCase {
    private let portrait = CGSize(width: 402, height: 874)
    private let landscape = CGSize(width: 874, height: 402)

    private func assertFilled(_ camera: MapCamera, in size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        let view = MapViewport(size: size, camera: camera)
        let north = view.screen(CGPoint(x: camera.center.x, y: -AtlasProjection.polarY))
        let south = view.screen(CGPoint(x: camera.center.x, y: AtlasProjection.polarY))
        XCTAssertLessThanOrEqual(north.y, 1e-8, file: file, line: line)
        XCTAssertGreaterThanOrEqual(south.y, size.height - 1e-8, file: file, line: line)
    }

    func testMinimumFillsBothEdgesAndPanningWrapsOnlyInLongitude() {
        for size in [portrait, landscape, CGSize(width: 375, height: 667)] {
            let limits = PhoneCameraLimits(size: size)
            let camera = limits.constrained(MapCamera(center: CGPoint(x: 179, y: -60), zoom: 0.01))
            let view = MapViewport(size: size, camera: camera)
            XCTAssertEqual(view.extent.minY, -AtlasProjection.polarY, accuracy: 1e-8)
            XCTAssertEqual(view.extent.maxY, AtlasProjection.polarY, accuracy: 1e-8)
            XCTAssertEqual(limits.panned(camera, by: CGPoint(x: 0, y: 300)), camera)
            let panned = limits.panned(camera, by: CGPoint(x: -110, y: -300))
            XCTAssertGreaterThan(panned.center.x, 180)
            XCTAssertEqual(panned.center.y, 0)
            let repeated = limits.zoomed(panned, to: 0.01, from: CGPoint(x: 25, y: 80), to: CGPoint(x: 25, y: 80))
            XCTAssertEqual(repeated.center.x, panned.center.x, accuracy: 1e-8)
            XCTAssertEqual(repeated.zoom, limits.minimumZoom)
            assertFilled(repeated, in: size)
        }
    }

    func testPolesAreReachableAndPinchKeepsAnOffCentreAnchor() {
        let limits = PhoneCameraLimits(size: portrait)
        let initial = limits.constrained(MapCamera(center: CGPoint(x: 179, y: 0), zoom: 18))
        let finger = CGPoint(x: 80, y: 250), moved = CGPoint(x: 117, y: 274)
        let target = limits.zoomed(initial, to: 26, from: finger, to: moved)
        let before = MapViewport(size: portrait, camera: initial).world(finger)
        let after = MapViewport(size: portrait, camera: target).world(moved)
        XCTAssertEqual(before.x, after.x, accuracy: 1e-9)
        XCTAssertEqual(before.y, after.y, accuracy: 1e-9)
        for direction in [-1.0, 1.0] {
            let pole = limits.panned(target, by: CGPoint(x: 0, y: -direction * 100_000))
            let view = MapViewport(size: portrait, camera: pole)
            let outerEdge = direction < 0 ? view.extent.minY : view.extent.maxY
            XCTAssertEqual(outerEdge, direction * AtlasProjection.polarY, accuracy: 1e-8)
            assertFilled(pole, in: portrait)
            let locked = limits.zoomed(pole, to: 0.02, from: finger, to: moved)
            XCTAssertEqual(locked.center.y, 0)
            assertFilled(locked, in: portrait)
        }
    }

    func testRotationAndLongFlightNeverOpenAPolarGap() {
        let tall = PhoneCameraLimits(size: portrait), wide = PhoneCameraLimits(size: landscape)
        for factor in [1.0, 2.75] {
            let start = tall.constrained(MapCamera(center: CGPoint(x: 164, y: 8), zoom: factor * tall.minimumZoom))
            let turned = wide.resized(start, from: portrait)
            XCTAssertEqual(turned.zoom, factor * wide.minimumZoom, accuracy: 1e-8)
            XCTAssertEqual(turned.center.x, start.center.x)
            assertFilled(turned, in: landscape)
            let returned = tall.resized(turned, from: landscape)
            XCTAssertEqual(returned.zoom, start.zoom, accuracy: 1e-8)
            assertFilled(returned, in: portrait)
        }
        let north = tall.constrained(MapCamera(center: CGPoint(x: -90, y: -AtlasProjection.polarY), zoom: 19))
        let south = tall.constrained(MapCamera(center: CGPoint(x: 90, y: AtlasProjection.polarY), zoom: 19))
        let move = MapCameraFlight(from: north, to: south, viewport: MapViewport(size: portrait, camera: north), start: 0, duration: 1)
        for frame in 0...120 { assertFilled(tall.constrained(move.position(at: Double(frame) / 120)), in: portrait) }
    }

    @MainActor
    func testLandscapePaintsAndSelectsAlaskaAcrossTheAntimeridian() throws {
        let canvas = PhoneMapCanvas(frame: CGRect(origin: .zero, size: landscape))
        let catalog = try GeoCatalog.load()
        func update(_ visits: Set<String>) {
            canvas.update(catalog: catalog, visited: visits, routes: [], selected: nil, paper: true, reduced: true,
                          differentiated: false, active: true, fontScale: 1, obstacles: [], annotation: nil,
                          strongInk: false, request: nil)
        }
        update([])
        canvas.apply(.world)
        let view = MapViewport(size: landscape, camera: canvas.camera, wrapsHorizontally: true)
        let alaska = AtlasProjection.project(GeoPoint(longitude: -154, latitude: 65))
        let land = view.screen(alaska)
        let repeatedLand = view.screen(CGPoint(x: alaska.x + 360, y: alaska.y))
        let pacific = view.screen(CGPoint(x: alaska.x + 360, y: -AtlasProjection.northing(-25)))
        XCTAssertTrue(view.chartBounds.contains(repeatedLand))
        XCTAssertFalse(MapViewport(size: landscape, camera: canvas.camera).chartBounds.contains(repeatedLand))
        XCTAssertEqual(canvas.place(at: land)?.countryID, "USA")
        XCTAssertEqual(canvas.place(at: repeatedLand)?.countryID, "USA")
        XCTAssertNil(canvas.place(at: pacific))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: landscape, format: format)
        func frame() throws -> CGImage {
            canvas.layoutIfNeeded()
            return try XCTUnwrap(renderer.image { canvas.layer.render(in: $0.cgContext) }.cgImage)
        }
        func sample(_ image: CGImage, at point: CGPoint) throws -> Data {
            let patch = CGRect(x: point.x.rounded() - 2, y: point.y.rounded() - 2, width: 5, height: 5)
            let crop = try XCTUnwrap(image.cropping(to: patch))
            return try XCTUnwrap(UIImage(cgImage: crop).pngData())
        }

        let before = try frame()
        update(["USA"])
        let after = try frame()
        XCTAssertNotEqual(try sample(before, at: repeatedLand), try sample(before, at: pacific))
        for point in [land, repeatedLand] {
            XCTAssertNotEqual(try sample(before, at: point), try sample(after, at: point))
        }
        XCTAssertEqual(try sample(before, at: pacific), try sample(after, at: pacific))
    }

    @MainActor
    func testNativeWorldControlsAndPolarDestinationHonorTheViewport() throws {
        let catalog = try GeoCatalog.load()
        let canvas = PhoneMapCanvas(frame: CGRect(origin: .zero, size: portrait))
        let arctic = AtlasRouteStop(name: "Nord", latitude: 89, longitude: 150)
        let southern = AtlasRouteStop(name: "Sud", latitude: -88.5, longitude: -174)
        let route = AtlasRoute(id: "polar", title: "Polar", stops: [arctic, southern])
        canvas.update(catalog: catalog, visited: [], routes: [route], selected: nil, paper: false, reduced: true,
                      differentiated: false, active: true, fontScale: 1, obstacles: [], annotation: nil,
                      strongInk: false, request: nil)
        canvas.apply(.playRoute(route.id))
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        XCTAssertEqual(AtlasProjection.normalizedLongitude(canvas.camera.center.x), southern.longitude, accuracy: 1e-8)
        assertFilled(canvas.camera, in: portrait)
        canvas.apply(.world)
        canvas.accessibilityDecrement()
        XCTAssertEqual(canvas.camera.zoom, PhoneCameraLimits(size: portrait).minimumZoom, accuracy: 1e-8)
        XCTAssertEqual(canvas.camera.center.y, 0)
        canvas.accessibilityIncrement()
        XCTAssertGreaterThan(canvas.camera.zoom, PhoneCameraLimits(size: portrait).minimumZoom)
        canvas.apply(.locate(arctic))
        assertFilled(canvas.camera, in: portrait)
        canvas.apply(.playRoute(route.id))
        XCTAssertLessThan(canvas.camera.center.y, AtlasProjection.polarY)
        assertFilled(canvas.camera, in: portrait)
        canvas.bounds.size = landscape
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        assertFilled(canvas.camera, in: landscape)
        canvas.apply(.world)
        XCTAssertEqual(canvas.camera.center.y, 0)
    }
}
