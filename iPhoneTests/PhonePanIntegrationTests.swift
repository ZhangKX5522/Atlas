import QuartzCore
import UIKit
import XCTest
@testable import Atlas

@MainActor
final class PhonePanIntegrationTests: XCTestCase {
    private final class Pan: UIPanGestureRecognizer {
        var phase: UIGestureRecognizer.State = .possible
        var distance = CGPoint.zero
        var speed = CGPoint.zero
        override var state: UIGestureRecognizer.State {
            get { phase }
            set { phase = newValue }
        }
        override func translation(in view: UIView?) -> CGPoint { distance }
        override func velocity(in view: UIView?) -> CGPoint { speed }
    }

    private final class Pinch: UIPinchGestureRecognizer {
        var phase: UIGestureRecognizer.State = .possible
        override var state: UIGestureRecognizer.State {
            get { phase }
            set { phase = newValue }
        }
        override func location(in view: UIView?) -> CGPoint {
            CGPoint(x: 180, y: 380)
        }
    }

    @MainActor
    private final class MapSession: NSObject {
        let window: UIWindow
        let canvas: PhoneMapCanvas
        let catalog: GeoCatalog
        let pan = Pan()
        let action = NSSelectorFromString("drag:")
        var samples: [(time: Double, camera: MapCamera)] = []

        var view: MapViewport { MapViewport(size: canvas.bounds.size, camera: canvas.camera) }

        init(scene: UIWindowScene) throws {
            catalog = try GeoCatalog.load()
            window = UIWindow(windowScene: scene)
            canvas = PhoneMapCanvas(frame: window.bounds)
            super.init()
            let controller = UIViewController()
            controller.view = canvas
            window.rootViewController = controller
            window.windowLevel = .normal + 1
            window.isHidden = false
            window.layoutIfNeeded()
            XCTAssertTrue(canvas.responds(to: action))
            prepare(.world)
        }

        func prepare(_ action: AtlasMapRequest.Action) {
            reduceMotion(true)
            canvas.apply(action)
            reduceMotion(false)
            canvas.layoutIfNeeded()
        }

        func reduceMotion(_ enabled: Bool) {
            canvas.update(catalog: catalog, visited: [], routes: [], selected: nil, paper: false,
                          reduced: enabled, differentiated: false, active: true, fontScale: 1,
                          obstacles: [], annotation: nil, strongInk: false, request: nil)
        }

        func send(_ state: UIGestureRecognizer.State, speed: CGPoint = .zero) {
            pan.phase = state
            pan.speed = speed
            if state == .began { pan.distance = .zero }
            _ = canvas.perform(action, with: pan)
        }

        func drag(x: CGFloat, y: CGFloat = 0, hold: Bool = false) async throws {
            let velocity = CGPoint(x: x, y: y)
            send(.began)
            for step in 1...6 {
                try await Task.sleep(for: .milliseconds(16))
                pan.distance = CGPoint(x: x * CGFloat(step) / 60, y: y * CGFloat(step) / 60)
                send(.changed, speed: velocity)
            }
            // UIKit leaves the cumulative translation intact when the finger lifts.
            if hold { try await Task.sleep(for: .milliseconds(240)) }
            send(.ended, speed: hold ? .zero : velocity)
        }

        @objc func record(_ display: CADisplayLink) {
            samples.append((display.timestamp, canvas.camera))
        }

        func observe(_ duration: Duration, label: String) async throws -> CGFloat {
            let start = view
            samples.removeAll(keepingCapacity: true)
            let link = CADisplayLink(target: self, selector: #selector(record(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            defer { link.invalidate() }
            try await Task.sleep(for: duration)
            let intervals = zip(samples.dropFirst(), samples).map { ($0.time - $1.time) * 1000 }.sorted()
            let dx = (start.camera.center.x - canvas.camera.center.x) * start.scale
            let p95 = intervals.isEmpty ? 0 : intervals[Int(Double(intervals.count) * 0.95)]
            XCTAssertGreaterThan(intervals.count, 10)
            print(String(format: "ATLAS_PAN %@ dx=%.2f pt, n=%d, p95=%.2f ms, intervals>25ms=%d",
                         label, dx, intervals.count, p95, intervals.filter { $0 > 25 }.count))
            return dx
        }
    }

    private func makeSession() throws -> MapSession {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        return try MapSession(scene: scene)
    }

    func testReleaseSpeedControlsTravelAndGlideSettlesWithoutReversing() async throws {
        let map = try makeSession()
        defer { map.window.isHidden = true }
        try await map.drag(x: 100)
        let slow = try await map.observe(.milliseconds(750), label: "slow")
        XCTAssertGreaterThan(slow, 0)
        XCTAssertLessThan(slow, 35)

        map.prepare(.world)
        try await map.drag(x: 1000)
        let fast = try await map.observe(.milliseconds(2200), label: "fast")
        XCTAssertGreaterThan(fast, max(80, slow * 4))
        XCTAssertLessThan(fast, 500)
        let frames = map.samples
        let first = try XCTUnwrap(frames.first)
        let early = try XCTUnwrap(frames.first { $0.time - first.time >= 0.20 })
        let late = try XCTUnwrap(frames.first { $0.time - first.time >= 0.40 })
        XCTAssertGreaterThan(first.camera.center.x - early.camera.center.x, early.camera.center.x - late.camera.center.x)
        for (a, b) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThanOrEqual(b.camera.center.x, a.camera.center.x + 1e-7)
        }
        XCTAssertTrue(frames.suffix(5).allSatisfy { $0.camera == map.canvas.camera })
        try await map.drag(x: 1000, hold: true)
        let paused = try await map.observe(.milliseconds(320), label: "held")
        XCTAssertEqual(paused, 0, accuracy: 1)
    }

    func testFingerRetakesCameraAndCancelReduceMotionOrFlightClearMomentum() async throws {
        let map = try makeSession()
        defer { map.window.isHidden = true }
        try await map.drag(x: 1000)
        try await Task.sleep(for: .milliseconds(95))
        map.send(.began)
        let caught = map.canvas.camera
        try await Task.sleep(for: .milliseconds(125))
        XCTAssertEqual(map.canvas.camera, caught)
        map.pan.distance = CGPoint(x: -35, y: 0)
        map.send(.changed, speed: CGPoint(x: -700, y: 0))
        try await Task.sleep(for: .milliseconds(110))
        XCTAssertGreaterThan(map.canvas.camera.center.x, caught.center.x)
        map.send(.cancelled, speed: CGPoint(x: -700, y: 0))
        let cancelled = map.canvas.camera
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(map.canvas.camera, cancelled)

        try await map.drag(x: -1000)
        try await Task.sleep(for: .milliseconds(90))
        map.reduceMotion(true)
        let still = map.canvas.camera
        try await Task.sleep(for: .milliseconds(210))
        XCTAssertEqual(map.canvas.camera, still)
        map.reduceMotion(false)
        try await map.drag(x: 1000)
        try await Task.sleep(for: .milliseconds(80))
        map.canvas.apply(.world)
        try await Task.sleep(for: .milliseconds(740))
        XCTAssertEqual(AtlasProjection.normalizedLongitude(map.canvas.camera.center.x), 0, accuracy: 1e-7)
        XCTAssertEqual(map.canvas.camera.center.y, 0, accuracy: 1e-7)
    }

    func testTouchDownBrakesWithoutSelectionAndPinchTakesOverWithoutTrailingVelocity() async throws {
        let map = try makeSession()
        defer { map.window.isHidden = true }
        let tap = try XCTUnwrap(map.canvas.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }
            .first(where: { $0.numberOfTapsRequired == 1 }))
        XCTAssertTrue(tap.delegate === map.canvas)
        try await map.drag(x: 1100)
        try await Task.sleep(for: .milliseconds(70))
        let caught = map.canvas.camera
        XCTAssertFalse(map.canvas.gestureRecognizer(tap, shouldReceive: UITouch()))
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(map.canvas.camera, caught)
        XCTAssertTrue(map.canvas.gestureRecognizer(tap, shouldReceive: UITouch()))

        try await map.drag(x: -1200)
        try await Task.sleep(for: .milliseconds(65))
        let action = NSSelectorFromString("pinch:")
        let pinch = Pinch()
        pinch.phase = .began
        _ = map.canvas.perform(action, with: pinch)
        pinch.phase = .changed
        pinch.scale = 2
        _ = map.canvas.perform(action, with: pinch)
        let zoomed = map.canvas.camera
        XCTAssertGreaterThan(zoomed.zoom, caught.zoom)
        pinch.phase = .ended
        _ = map.canvas.perform(action, with: pinch)
        map.send(.ended, speed: CGPoint(x: -1100, y: 0))
        try await Task.sleep(for: .milliseconds(225))
        XCTAssertEqual(map.canvas.camera, zoomed)
    }

    func testDiagonalFlickContinuesAcrossTheDateLineAtTheNorthLimit() async throws {
        let map = try makeSession()
        defer { map.window.isHidden = true }
        let size = map.canvas.bounds.size
        let scale = MapViewport(size: size, camera: MapCamera(zoom: 32)).scale
        let start = CGPoint(x: 180 - 145 / scale, y: -AtlasProjection.polarY + (size.height / 2 + 145) / scale)
        let coordinate = try XCTUnwrap(AtlasProjection.unproject(start))
        map.prepare(.locate(AtlasRouteStop(name: "Arctic", latitude: coordinate.latitude, longitude: coordinate.longitude)))
        try await map.drag(x: -1050, y: 1050)
        XCTAssertLessThan(map.canvas.camera.center.x, 180)
        let travel = try await map.observe(.milliseconds(1300), label: "diagonal")
        XCTAssertLessThan(travel, -50)
        XCTAssertGreaterThan(map.canvas.camera.center.x, 180)
        let margins = map.samples.map { (MapViewport(size: size, camera: $0.camera).extent.minY + AtlasProjection.polarY) * scale }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(margins.min()), -1e-5)
        XCTAssertLessThan(try XCTUnwrap(margins.min()), 25)

        map.prepare(.world)
        try await map.drag(x: 800, y: 900)
        let horizontal = try await map.observe(.milliseconds(520), label: "minimum-zoom")
        XCTAssertGreaterThan(horizontal, 35)
        XCTAssertTrue(map.samples.allSatisfy { $0.camera.center.y == 0 })
    }
}
