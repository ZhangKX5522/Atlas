import XCTest
@testable import Atlas

final class MapCameraLimitsTests: XCTestCase {
    let portrait = CGSize(width: 402, height: 874)
    let landscape = CGSize(width: 874, height: 402)

    func assertFilled(_ camera: MapCamera, in size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        let view = MapViewport(size: size, camera: camera)
        let north = view.screen(CGPoint(x: camera.center.x, y: -AtlasProjection.polarY))
        let south = view.screen(CGPoint(x: camera.center.x, y: AtlasProjection.polarY))
        XCTAssertLessThanOrEqual(north.y, 1e-8, file: file, line: line)
        XCTAssertGreaterThanOrEqual(south.y, size.height - 1e-8, file: file, line: line)
    }

    func testMinimumFillsBothEdgesAndPanningWrapsOnlyInLongitude() {
        for size in [portrait, landscape, CGSize(width: 375, height: 667), CGSize(width: 1280, height: 800)] {
            let limits = MapCameraLimits(size: size)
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
        let limits = MapCameraLimits(size: portrait)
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
        let tall = MapCameraLimits(size: portrait), wide = MapCameraLimits(size: landscape)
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
}
