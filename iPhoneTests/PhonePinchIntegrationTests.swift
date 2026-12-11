import QuartzCore
import UIKit
import XCTest
@testable import Atlas

@MainActor
final class PhonePinchIntegrationTests: XCTestCase {
    private final class Pan: UIPanGestureRecognizer {
        var phase: UIGestureRecognizer.State = .possible
        var fingers = 1
        var finger = CGPoint.zero
        var distance = CGPoint.zero
        var speed = CGPoint.zero
        override var state: UIGestureRecognizer.State {
            get { phase }
            set { phase = newValue }
        }
        override var numberOfTouches: Int { fingers }
        override func location(in view: UIView?) -> CGPoint { finger }
        override func translation(in view: UIView?) -> CGPoint { distance }
        override func setTranslation(_ translation: CGPoint, in view: UIView?) {
            distance = translation
            speed = .zero
        }
        override func velocity(in view: UIView?) -> CGPoint { speed }
    }

    @MainActor
    private final class Session: NSObject {
        let canvas: PhoneMapCanvas
        let window: UIWindow
        let catalog: GeoCatalog
        let pinch = ScriptedMapPinch()
        let action = NSSelectorFromString("pinch:")
        var frames: [MapCamera] = []

        var size: CGSize { canvas.bounds.size }
        var view: MapViewport { MapViewport(size: size, camera: canvas.camera, wrapsHorizontally: true) }
        var midpoint: CGPoint { CGPoint(x: size.width * 0.36, y: size.height * 0.54) }

        init(scene: UIWindowScene) throws {
            window = UIWindow(windowScene: scene)
            canvas = PhoneMapCanvas(frame: window.bounds)
            catalog = try GeoCatalog.load()
            super.init()
            let controller = UIViewController()
            controller.view = canvas
            window.rootViewController = controller
            window.windowLevel = .normal + 1
            window.isHidden = false
            window.layoutIfNeeded()
            XCTAssertTrue(canvas.responds(to: action))
            reset()
        }

        func reduce(_ enabled: Bool) {
            canvas.update(catalog: catalog, visited: [], routes: [], selected: nil, paper: false, reduced: enabled,
                          differentiated: false, active: true, fontScale: 1, obstacles: [], annotation: nil,
                          strongInk: false, request: nil)
        }

        func reset() {
            reduce(true)
            canvas.apply(.world)
            canvas.apply(.locate(AtlasRouteStop(name: "Pacific", latitude: 4, longitude: 179.75)))
            reduce(false)
            canvas.layoutIfNeeded()
        }

        func send(_ phase: UIGestureRecognizer.State, scale: CGFloat, velocity: CGFloat = 0, at point: CGPoint? = nil) {
            pinch.phase = phase
            pinch.midpoint = point ?? midpoint
            pinch.scale = scale
            pinch.speed = velocity
            _ = canvas.perform(action, with: pinch)
        }

        func flick(speed: CGFloat, hold: Bool = false) async throws {
            send(.began, scale: 1)
            for step in 1...6 {
                try await Task.sleep(for: .milliseconds(16))
                send(.changed, scale: 1 + speed * CGFloat(step) / 60, velocity: speed)
            }
            if hold { try await Task.sleep(for: .milliseconds(225)) }
            send(.ended, scale: 1 + speed / 10, velocity: hold ? 0 : speed)
        }

        @objc func sample(_ link: CADisplayLink) {
            frames.append(canvas.camera)
        }

        func observe(for duration: Duration) async throws {
            frames = [canvas.camera]
            let link = CADisplayLink(target: self, selector: #selector(sample(_:)))
            link.add(to: .main, forMode: .common)
            defer { link.invalidate() }
            try await Task.sleep(for: duration)
            frames.append(canvas.camera)
            XCTAssertGreaterThan(frames.count, 5)
        }
    }

    private func makeSession() async throws -> Session {
        let scene = try await activeMapTestScene()
        return try Session(scene: scene)
    }

    func testContinuousDragPinchAndRemainingFingerTransferWithoutAJump() async throws {
        let map = try await makeSession()
        defer { map.window.isHidden = true }
        let pan = Pan()
        let drag = NSSelectorFromString("drag:")
        func move(_ phase: UIGestureRecognizer.State, to x: CGFloat, translation: CGFloat, fingers: Int = 1) {
            pan.phase = phase
            pan.fingers = fingers
            pan.finger = CGPoint(x: x, y: map.midpoint.y + 70)
            pan.distance = CGPoint(x: translation, y: 0)
            pan.speed = CGPoint(x: 1450, y: 0)
            _ = map.canvas.perform(drag, with: pan)
        }

        move(.began, to: 50, translation: 0)
        move(.changed, to: 100, translation: 50)
        let before = map.canvas.camera
        map.send(.began, scale: 1)
        XCTAssertEqual(map.canvas.camera, before)
        map.send(.changed, scale: 1.6, velocity: 4)
        let zoomed = map.view
        XCTAssertEqual(zoomed.camera.zoom, before.zoom * 1.6, accuracy: 1e-6)
        move(.changed, to: 175, translation: 125, fingers: 2)
        XCTAssertTrue(map.canvas.gestureRecognizer(map.pinch, shouldReceive: UITouch()))
        map.send(.changed, scale: 1.2, at: CGPoint(x: 140, y: 426))
        XCTAssertEqual(map.canvas.camera, zoomed.camera)
        // A staggered lift changes the recognizer's center even without motion.
        move(.changed, to: 258, translation: 208)
        move(.changed, to: 259, translation: 209)
        XCTAssertEqual(map.canvas.camera, zoomed.camera)
        move(.changed, to: 282, translation: 232)
        let carried = (zoomed.camera.center.x - map.canvas.camera.center.x) * zoomed.scale
        XCTAssertEqual(pan.distance.x, 24)
        XCTAssertTrue((19.99...24.01).contains(carried))
        XCTAssertEqual(map.canvas.camera.zoom, zoomed.camera.zoom)

        // The same pinch recognizer can resume with a different span and center.
        let resumed = map.canvas.camera
        let other = CGPoint(x: 264, y: 320)
        map.send(.changed, scale: 2.4, at: other)
        XCTAssertEqual(map.canvas.camera, resumed)
        map.send(.changed, scale: 1.8, velocity: -3, at: other)
        XCTAssertEqual(map.canvas.camera.zoom, resumed.zoom * 0.75, accuracy: 1e-6)
        move(.changed, to: 94, translation: -90)
        move(.changed, to: 74, translation: -110)
        let last = map.canvas.camera
        map.send(.ended, scale: 1.8, velocity: -3)
        move(.cancelled, to: 74, translation: -20)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(map.canvas.camera, last)
        print(String(format: "ATLAS_PINCH handoff=%.2f pt of 24 pt, final drift=%.5f",
                     carried, map.canvas.camera.zoom - last.zoom))
    }

    func testMovingCentroidAndReleasedZoomPreserveTheUnwrappedAnchor() async throws {
        let map = try await makeSession()
        defer { map.window.isHidden = true }
        let first = CGPoint(x: map.size.width * 0.68, y: map.size.height * 0.40)
        let last = map.midpoint
        let anchor = map.view.world(first)
        XCTAssertGreaterThan(anchor.x, 180)
        map.send(.began, scale: 1, at: first)
        var worstError: CGFloat = 0
        for step in 1...8 {
            try await Task.sleep(for: .milliseconds(16))
            let t = CGFloat(step) / 8
            let center = CGPoint(x: first.x + (last.x - first.x) * t, y: first.y + (last.y - first.y) * t)
            map.send(.changed, scale: 1 + t * 0.4, velocity: 3, at: center)
            let projected = map.view.screen(anchor)
            worstError = max(worstError, hypot(projected.x - center.x, projected.y - center.y))
        }
        let lift = map.canvas.camera
        XCTAssertGreaterThan(lift.center.x, 180)
        map.send(.ended, scale: 1.4, velocity: 3)
        try await map.observe(for: .milliseconds(950))
        var previous = lift.zoom
        for camera in map.frames {
            XCTAssertGreaterThanOrEqual(camera.zoom, previous - 0.0001)
            previous = camera.zoom
            let projected = MapViewport(size: map.size, camera: camera).screen(anchor)
            worstError = max(worstError, hypot(projected.x - last.x, projected.y - last.y))
        }
        print(String(format: "ATLAS_PINCH anchor error=%.5f pt, release factor=%.4f", worstError, previous / lift.zoom))
        XCTAssertLessThan(worstError, 0.5)
        XCTAssertGreaterThan(previous, lift.zoom * 1.01)
    }

    func testFastReleaseTravelsFurtherWhileAHeldPinchStaysPut() async throws {
        let map = try await makeSession()
        defer { map.window.isHidden = true }
        func factor(_ speed: CGFloat, hold: Bool = false) async throws -> CGFloat {
            map.reset()
            try await map.flick(speed: speed, hold: hold)
            let start = map.canvas.camera.zoom
            try await Task.sleep(for: .milliseconds(850))
            return map.canvas.camera.zoom / start
        }
        let slow = try await factor(0.25)
        let fast = try await factor(4)
        let held = try await factor(4, hold: true)
        let inward = try await factor(-2.5)
        print(String(format: "ATLAS_PINCH slow=%.4f fast=%.4f held=%.4f inward=%.4f", slow, fast, held, inward))
        XCTAssertGreaterThanOrEqual(slow, 0.9999)
        XCTAssertGreaterThan(fast, slow + 0.02)
        XCTAssertEqual(held, 1, accuracy: 0.001)
        XCTAssertLessThan(inward, 0.99)
    }

    func testContactReversePinchAndReduceMotionStopAnExistingGlide() async throws {
        let map = try await makeSession()
        defer { map.window.isHidden = true }
        let tap = try XCTUnwrap(map.canvas.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }
            .first { $0.numberOfTapsRequired == 1 })
        try await map.flick(speed: 4)
        try await Task.sleep(for: .milliseconds(65))
        let caught = map.canvas.camera
        XCTAssertFalse(map.canvas.gestureRecognizer(tap, shouldReceive: UITouch()))
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(caught, map.canvas.camera)
        XCTAssertTrue(map.canvas.gestureRecognizer(tap, shouldReceive: UITouch()))

        try await map.flick(speed: 3)
        try await Task.sleep(for: .milliseconds(55))
        let before = map.canvas.camera
        map.send(.began, scale: 1)
        XCTAssertEqual(map.canvas.camera, before)
        map.send(.changed, scale: 0.8, velocity: -3)
        XCTAssertLessThan(map.canvas.camera.zoom, before.zoom)
        map.send(.cancelled, scale: 0.8, velocity: -3)
        let cancelled = map.canvas.camera
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(map.canvas.camera, cancelled)

        try await map.flick(speed: -2)
        try await Task.sleep(for: .milliseconds(60))
        map.reduce(true)
        let frozen = map.canvas.camera
        try await Task.sleep(for: .milliseconds(175))
        XCTAssertEqual(map.canvas.camera, frozen)
        try await map.flick(speed: 4)
        let released = map.canvas.camera
        XCTAssertGreaterThan(released.zoom, frozen.zoom)
        try await Task.sleep(for: .milliseconds(175))
        XCTAssertEqual(released, map.canvas.camera)
    }

    func testBothScaleLimitsRecoverWithoutAnExposedPole() async throws {
        let map = try await makeSession()
        defer { map.window.isHidden = true }
        for upper in [false, true] {
            map.reduce(true)
            map.canvas.apply(.world)
            if upper {
                for _ in 0..<16 { map.canvas.apply(.zoomIn) }
            }
            let limit = map.canvas.camera.zoom
            map.reduce(false)
            let scale = upper ? 2.0 : 0.5
            let speed = upper ? 4.0 : -3.0
            map.send(.began, scale: 1)
            map.send(.changed, scale: scale, velocity: speed)
            let held = map.view
            XCTAssertEqual(held.chartBounds.height, map.size.height, accuracy: 0.0001)
            map.send(.ended, scale: scale, velocity: speed)
            try await map.observe(for: .milliseconds(850))
            for camera in map.frames {
                let view = MapViewport(size: map.size, camera: camera, wrapsHorizontally: true)
                XCTAssertEqual(view.chartBounds.height, map.size.height, accuracy: 0.0001)
                XCTAssertTrue(camera.zoom.isFinite)
            }
            XCTAssertEqual(map.canvas.camera.zoom, limit, accuracy: 0.001)
            if !upper { XCTAssertEqual(map.canvas.camera.center.y, 0, accuracy: 0.0001) }
        }
    }
}
