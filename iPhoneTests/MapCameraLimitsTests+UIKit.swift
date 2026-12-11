import UIKit
import XCTest
@testable import Atlas

extension MapCameraLimitsTests {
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
        XCTAssertEqual(canvas.camera.zoom, MapCameraLimits(size: portrait).minimumZoom, accuracy: 1e-8)
        XCTAssertEqual(canvas.camera.center.y, 0)
        canvas.accessibilityIncrement()
        XCTAssertGreaterThan(canvas.camera.zoom, MapCameraLimits(size: portrait).minimumZoom)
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
