import XCTest
@testable import Atlas

final class PhonePanMotionTests: XCTestCase {
    private let size = CGSize(width: 402, height: 874)
    private var limits: PhoneCameraLimits { PhoneCameraLimits(size: size) }

    func testFlickIsTimeBasedAndEndsWithAContinuousTail() {
        var distances: [CGFloat] = []
        for frequency in [30, 60, 120] {
            let start = MapCamera(center: .zero, zoom: 12)
            let scale = MapViewport(size: size, camera: start).scale
            let v = CGPoint(x: 1100, y: 0)
            var motion = PhonePanMotion()
            motion.begin(at: 0)
            motion.release(velocity: v, at: 0, camera: start, limits: limits, reduced: false)
            var camera = start
            var previous = v.x
            for frame in 1...(2 * frequency) {
                let next = motion.advance(to: Double(frame) / Double(frequency), camera: camera, limits: limits)
                let speed = (camera.center.x - next.center.x) * scale * CGFloat(frequency)
                XCTAssertGreaterThanOrEqual(speed, -1e-8)
                XCTAssertLessThanOrEqual(speed, previous + 1e-8)
                if frame == 1 { XCTAssertGreaterThan(speed, v.x * 0.9) }
                previous = speed
                camera = next
            }
            XCTAssertFalse(motion.needsFrame)
            distances.append(-camera.center.x * scale)
        }
        XCTAssertEqual(distances[0], distances[1], accuracy: 1e-6)
        XCTAssertEqual(distances[1], distances[2], accuracy: 1e-6)
    }

    func testFingerComplianceSettlesAtItsTargetThroughRepeatedDirectionChanges() {
        var motion = PhonePanMotion()
        var camera = MapCamera(center: .zero, zoom: 9)
        let scale = MapViewport(size: size, camera: camera).scale
        motion.begin(at: 0)
        for (i, x) in [18.0, 36, 34, 31, 5, 6, 19, 22, 0].enumerated() {
            camera = motion.track(translation: CGPoint(x: x, y: 0), velocity: .zero, at: Double(i + 1) / 60,
                                  camera: camera, limits: limits, reduced: false)
            let error = abs(x + camera.center.x * scale)
            XCTAssertLessThanOrEqual(error, 4.00001)
            if i == 0 { XCTAssertGreaterThan(error, 1) }
        }
        camera = motion.advance(to: 0.35, camera: camera, limits: limits)
        XCTAssertEqual(camera.center.x, 0, accuracy: 1e-8)
        motion.release(velocity: CGPoint(x: 850, y: 0), at: 0.36, camera: camera, limits: limits, reduced: false)
        XCTAssertFalse(motion.needsFrame, "An old velocity cannot restart a stopped map")
    }

    func testLandscapeFlickWrapsWithoutLatitudeDriftOrStretchAtMinimumZoom() {
        let wide = CGSize(width: 874, height: 402)
        let limits = PhoneCameraLimits(size: wide)
        var camera = MapCamera(center: CGPoint(x: 179, y: 0), zoom: limits.minimumZoom)
        var motion = PhonePanMotion()
        motion.begin(at: 0)
        let velocity = CGPoint(x: -1800, y: 2400)
        camera = motion.track(translation: CGPoint(x: -30, y: 40), velocity: velocity, at: 1.0 / 60,
                              camera: camera, limits: limits, reduced: false)
        motion.release(velocity: velocity, at: 1.0 / 60, camera: camera, limits: limits, reduced: false)
        for frame in 2...120 {
            let next = motion.advance(to: Double(frame) / 60, camera: camera, limits: limits)
            XCTAssertEqual(next.center.y, 0)
            XCTAssertGreaterThanOrEqual(next.center.x, camera.center.x)
            XCTAssertEqual(motion.edgePull, 0)
            camera = next
        }
        XCTAssertGreaterThan(camera.center.x, 360)
        XCTAssertFalse(motion.needsFrame)
    }

    func testBothEdgesResistProgressivelyAndReturnWithoutExposingBackground() {
        for sign: CGFloat in [-1, 1] {
            var motion = PhonePanMotion()
            var camera = MapCamera(center: .zero, zoom: 18)
            let scale = MapViewport(size: size, camera: camera).scale
            camera.center.y = -sign * (AtlasProjection.polarY - (size.height / 2 + 40) / scale)
            motion.begin(at: 0)
            var previous: CGFloat = 10
            for step in 1...15 {
                let shift = CGPoint(x: CGFloat(step) * 5, y: sign * CGFloat(step) * 10)
                let next = motion.track(translation: shift, velocity: CGPoint(x: 300, y: sign * 600),
                                        at: Double(step) / 60, camera: camera, limits: limits, reduced: false)
                let dy = sign * (camera.center.y - next.center.y) * scale
                XCTAssertGreaterThanOrEqual(dy, -1e-6)
                if step > 2 { XCTAssertLessThanOrEqual(dy, previous + 1e-6) }
                XCTAssertGreaterThan((camera.center.x - next.center.x) * scale, 2)
                previous = dy
                camera = next
            }
            XCTAssertEqual(limits.remainingTravel(camera, toward: sign), 0, accuracy: 1e-6)
            XCTAssertGreaterThan(sign * motion.edgePull, 3)
            XCTAssertLessThan(abs(motion.edgePull), 17)
            motion.release(velocity: CGPoint(x: 600, y: sign * 950), at: 0.25, camera: camera, limits: limits, reduced: false)
            for frame in 1...120 {
                let before = motion.edgePull
                let old = camera
                camera = motion.advance(to: 0.25 + Double(frame) / 60, camera: camera, limits: limits)
                XCTAssertLessThanOrEqual(abs(motion.edgePull), abs(before))
                XCTAssertGreaterThanOrEqual(sign * motion.edgePull, 0)
                XCTAssertEqual(camera.center.y, old.center.y, accuracy: 1e-7)
                if frame <= 10 { XCTAssertLessThan(camera.center.x, old.center.x) }
                let chart = MapViewport(size: size, camera: camera).chartBounds
                XCTAssertEqual(chart.height, size.height, accuracy: 1e-6)
            }
            XCTAssertFalse(motion.needsFrame)
            XCTAssertEqual(motion.edgePull, 0)
        }
    }
}
