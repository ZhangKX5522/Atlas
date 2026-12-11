import XCTest
@testable import Atlas

final class MapPinchMotionTests: XCTestCase {
    private let screens = [
        CGSize(width: 402, height: 874), CGSize(width: 874, height: 402),
        CGSize(width: 1280, height: 800), CGSize(width: 1700, height: 750)
    ]

    private func presentation(_ camera: MapCamera, _ motion: MapPinchMotion, size: CGSize) -> MapPresentation {
        let view = MapViewport(size: size, camera: camera, wrapsHorizontally: true)
        return MapPresentation(viewport: view, pinch: motion, pull: 0)
    }

    // The map surface is centered in the window even when wrapped longitude
    // makes its own bounds wider than the screen during a squeeze.
    private func screen(_ world: CGPoint, in chart: MapPresentation, size: CGSize) -> CGPoint {
        let local = chart.view.screen(world)
        let relative = CGPoint(x: local.x - chart.view.size.width / 2, y: local.y - chart.view.size.height / 2)
        let transformed = relative.applying(chart.transform)
        return CGPoint(x: transformed.x + size.width / 2, y: transformed.y + size.height / 2)
    }

    private func assertCovered(_ chart: MapPresentation, size: CGSize,
                               file: StaticString = #filePath, line: UInt = #line) {
        let bounds = chart.view.chartBounds
            .offsetBy(dx: -chart.view.size.width / 2, dy: -chart.view.size.height / 2)
            .applying(chart.transform)
            .offsetBy(dx: size.width / 2, dy: size.height / 2)
        XCTAssertTrue(bounds.insetBy(dx: -1e-6, dy: -1e-6).contains(CGRect(origin: .zero, size: size)),
                      "Map coverage was \(bounds) for \(size)", file: file, line: line)
    }

    func testReleasedPinchKeepsItsAnchorAndDeceleratesAtTheSameRateAcrossRefreshRates() {
        for size in screens {
            let limits = MapCameraLimits(size: size)
            let pivot = CGPoint(x: size.width * 0.24, y: size.height * 0.61)
            let initial = MapCamera(center: CGPoint(x: 181, y: -4), zoom: 28)
            let landmark = MapViewport(size: size, camera: initial).world(pivot)
            for sign: CGFloat in [-1, 1] {
                var checkpoints: [CGFloat] = []
                var endpoints: [CGFloat] = []
                for hz in [30, 60, 120] {
                    var motion = MapPinchMotion()
                    motion.begin(at: pivot)
                    let scale = exp(sign * 0.11)
                    let velocity = sign * 2.7 * scale
                    var camera = motion.track(scale: scale, velocity: velocity, midpoint: pivot, at: 0,
                                              camera: initial, limits: limits, reduced: false)
                    motion.release(velocity: velocity, at: 0, camera: camera, reduced: false)
                    XCTAssertTrue(motion.needsFrame)
                    var lastRate: CGFloat = 2.7
                    for frame in 1...(hz * 2) {
                        let before = camera.zoom
                        camera = motion.advance(to: Double(frame) / Double(hz), camera: camera, limits: limits)
                        let rate = sign * log(camera.zoom / before) * CGFloat(hz)
                        XCTAssertGreaterThanOrEqual(rate, -1e-7)
                        XCTAssertLessThanOrEqual(rate, lastRate + 1e-7)
                        if frame == 1 { XCTAssertGreaterThan(rate, 1.5) }
                        lastRate = rate
                        if frame == hz / 5 { checkpoints.append(camera.zoom) }
                        let point = MapViewport(size: size, camera: camera).screen(landmark)
                        XCTAssertEqual(point.x, pivot.x, accuracy: 1e-6)
                        XCTAssertEqual(point.y, pivot.y, accuracy: 1e-6)
                    }
                    XCTAssertFalse(motion.needsFrame)
                    endpoints.append(camera.zoom)
                }
                for i in 1..<checkpoints.count {
                    XCTAssertEqual(checkpoints[i], checkpoints[0], accuracy: 1e-7)
                    XCTAssertEqual(endpoints[i] / endpoints[0], 1, accuracy: 0.0001)
                }
            }
        }
    }

    func testGlideIntoEitherLimitSpringsBackWithoutExposingAnyEdge() {
        for size in screens {
            let limits = MapCameraLimits(size: size)
            for sign: CGFloat in [-1, 1] {
                let bound = sign > 0 ? limits.maximumZoom : limits.minimumZoom
                let pivot = CGPoint(x: size.width * (sign > 0 ? 0.04 : 0.97), y: size.height * 0.17)
                for hz in [30, 60, 120] {
                    var camera = MapCamera(center: CGPoint(x: 179, y: 0), zoom: bound * exp(-sign * 0.05))
                    var motion = MapPinchMotion()
                    motion.begin(at: pivot)
                    camera = motion.track(scale: exp(sign * 0.02), velocity: sign * 3.4, midpoint: pivot, at: 0,
                                          camera: camera, limits: limits, reduced: false)
                    XCTAssertEqual(motion.stretch, 0)
                    motion.release(velocity: sign * 3.4, at: 0, camera: camera, reduced: false)
                    var peak: CGFloat = 0
                    var returning = false
                    var previous: CGFloat = 0
                    for frame in 1...hz {
                        camera = motion.advance(to: Double(frame) / Double(hz), camera: camera, limits: limits)
                        let deflection = motion.stretch * sign
                        XCTAssertGreaterThanOrEqual(deflection, 0)
                        if deflection < previous { returning = true }
                        if returning { XCTAssertLessThanOrEqual(deflection, previous + 1e-7) }
                        if deflection > 0 { XCTAssertEqual(camera.zoom, bound, accuracy: 1e-7) }
                        assertCovered(presentation(camera, motion, size: size), size: size)
                        previous = deflection
                        peak = max(peak, deflection)
                    }
                    XCTAssertGreaterThan(peak, 0.005)
                    XCTAssertLessThan(peak, 0.065)
                    XCTAssertEqual(camera.zoom, bound, accuracy: 1e-7)
                    XCTAssertEqual(motion.stretch, 0)
                    XCTAssertFalse(motion.needsFrame)
                }
            }
        }
    }

    func testReversalUnwindsOnlyVisibleStretchAfterALongSqueezeOrSpread() {
        for size in screens {
            let limits = MapCameraLimits(size: size)
            for sign: CGFloat in [-1, 1] {
                let pivot = CGPoint(x: 12, y: size.height * 0.7)
                let bound = sign > 0 ? limits.maximumZoom : limits.minimumZoom
                var camera = MapCamera(center: .zero, zoom: bound)
                var motion = MapPinchMotion()
                motion.begin(at: pivot)
                let extreme = exp(sign * 3)
                camera = motion.track(scale: extreme, velocity: 0, midpoint: pivot, at: 0,
                                      camera: camera, limits: limits, reduced: false)
                let stretched = abs(motion.stretch)
                XCTAssertGreaterThan(stretched, 0.02)
                assertCovered(presentation(camera, motion, size: size), size: size)
                camera = motion.track(scale: extreme * exp(-sign * 0.01), velocity: 0, midpoint: pivot, at: 0.01,
                                      camera: camera, limits: limits, reduced: false)
                XCTAssertLessThan(abs(motion.stretch), stretched)
                camera = motion.track(scale: extreme * exp(-sign * 0.12), velocity: 0, midpoint: pivot, at: 0.02,
                                      camera: camera, limits: limits, reduced: false)
                XCTAssertEqual(motion.stretch, 0)
                XCTAssertGreaterThan(sign * log(bound / camera.zoom), 0.04)
            }
        }
    }

    func testRegrippingDuringReboundPreservesTheTerrainAtTheNewMidpoint() {
        for size in screens {
            let limits = MapCameraLimits(size: size)
            let oldPivot = CGPoint(x: size.width * 0.11, y: size.height * 0.18)
            let newPivot = CGPoint(x: size.width * 0.83, y: size.height * 0.72)
            for sign: CGFloat in [-1, 1] {
                let bound = sign > 0 ? limits.maximumZoom : limits.minimumZoom
                var camera = MapCamera(center: CGPoint(x: 181, y: 0), zoom: bound)
                var motion = MapPinchMotion()
                motion.begin(at: oldPivot)
                camera = motion.track(scale: exp(sign), velocity: 0, midpoint: oldPivot, at: 0,
                                      camera: camera, limits: limits, reduced: false)
                motion.release(velocity: 0, at: 0, camera: camera, reduced: false)
                camera = motion.advance(to: 0.035, camera: camera, limits: limits)
                XCTAssertGreaterThan(abs(motion.stretch), 0.01)
                let before = presentation(camera, motion, size: size)
                let landmark = MapViewport(size: size, camera: camera).world(newPivot)
                let oldPoint = screen(landmark, in: before, size: size)
                motion.begin(at: newPivot)
                camera = motion.track(scale: 1, velocity: 0, midpoint: newPivot, at: 0.035,
                                      camera: camera, limits: limits, reduced: false)
                let after = presentation(camera, motion, size: size)
                let point = screen(landmark, in: after, size: size)
                XCTAssertEqual(point.x, oldPoint.x, accuracy: 1e-6)
                XCTAssertEqual(point.y, oldPoint.y, accuracy: 1e-6)
                assertCovered(after, size: size)
                XCTAssertFalse(motion.needsFrame)
            }
        }
    }
}
