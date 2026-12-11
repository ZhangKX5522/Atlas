import QuartzCore
import UIKit
import XCTest
@testable import Atlas

@MainActor
final class PhoneMapFramePerformanceTests: XCTestCase {
    /// Observe the main run loop alongside the actual route's display link and onscreen layers.
    /// The 60 Hz observer supplies a fixed comparison interval on adaptive-refresh phones.
    private final class FrameProbe: NSObject {
        var times: [CFTimeInterval] = []
        var advance: ((CFTimeInterval) -> Void)?

        @objc func sample(_ link: CADisplayLink) {
            times.append(link.timestamp)
            advance?(link.timestamp)
        }
    }

    /// Feed reproducible translations to Atlas's own UIKit target without including XCTest network timing.
    private final class ScriptedPan: UIPanGestureRecognizer {
        var phase: UIGestureRecognizer.State = .possible
        var displacement: CGPoint = .zero
        override var state: UIGestureRecognizer.State {
            get { phase }
            set { phase = newValue }
        }
        override func translation(in view: UIView?) -> CGPoint { displacement }
        override func setTranslation(_ translation: CGPoint, in view: UIView?) { displacement = translation }
    }

    private func makeWindow() async throws -> (UIWindow, PhoneMapCanvas) {
        let scene = try await activeMapTestScene()
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        let canvas = PhoneMapCanvas(frame: window.bounds)
        controller.view = canvas
        window.rootViewController = controller
        window.windowLevel = .normal + 1
        window.isHidden = false
        return (window, canvas)
    }

    private func start(_ probe: FrameProbe) -> CADisplayLink {
        let link = CADisplayLink(target: probe, selector: #selector(FrameProbe.sample(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        return link
    }

    private func intervals(_ probe: FrameProbe) -> [Double] {
        zip(probe.times.dropFirst(), probe.times).map { ($0.0 - $0.1) * 1000 }
    }

    private func report(_ scenario: String, _ values: [Double]) {
        guard values.count > 20 else { XCTFail("Too few samples for " + scenario); return }
        let sorted = values.sorted()
        let count = sorted.count
        let summary = String(format: "samples=%d, p50=%.2f ms, p95=%.2f ms, p99=%.2f ms, intervals>25ms=%d",
                             count, sorted[count / 2], sorted[Int(Double(count) * 0.95)],
                             sorted[Int(Double(count) * 0.99)], sorted.filter { $0 > 25 }.count)
        print("ATLAS_" + scenario + "_FRAMES " + summary)
        let attachment = XCTAttachment(string: summary + "\n" + values.map { String(format: "%.3f", $0) }.joined(separator: "\n"))
        attachment.name = scenario + " 60Hz main-thread display link intervals in milliseconds"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testWorldAndRegionalDragFrameIntervals() async throws {
        let (window, canvas) = try await makeWindow()
        defer { window.isHidden = true }
        let catalog = try GeoCatalog.load()
        canvas.update(catalog: catalog, visited: ["FRA", "JPN", "CN-310000", "CN-420100"], routes: [], selected: nil,
                      paper: false, reduced: true, differentiated: false, active: true, fontScale: 1,
                      obstacles: [], annotation: nil, strongInk: false, request: nil)
        let pan = ScriptedPan()
        let action = NSSelectorFromString("drag:")
        XCTAssertTrue(canvas.responds(to: action))
        for scenario in ["WORLD_PAN", "CHINA_PAN"] {
            if scenario == "WORLD_PAN" { canvas.apply(.world) }
            else { canvas.apply(.locate(AtlasRouteStop(name: "Wuhan", latitude: 30.59, longitude: 114.30))) }
            try await Task.sleep(for: .milliseconds(450))
            let original = canvas.camera
            pan.displacement = .zero
            pan.phase = .began
            _ = canvas.perform(action, with: pan)
            var anchor: Double?
            var moved = false
            let probe = FrameProbe()
            probe.advance = { timestamp in
                let start = anchor ?? timestamp
                anchor = start
                let displacement = sin((timestamp - start) * .pi) * canvas.bounds.width * 0.66
                pan.displacement = CGPoint(x: displacement, y: 0)
                pan.phase = .changed
                _ = canvas.perform(action, with: pan)
                if abs(canvas.camera.center.x - original.center.x) > 0.5 { moved = true }
            }
            let link = start(probe)
            try await Task.sleep(for: .seconds(8))
            link.invalidate()
            pan.phase = .ended
            _ = canvas.perform(action, with: pan)
            XCTAssertTrue(moved, "The gesture must move the actual geographic camera")
            report(scenario, intervals(probe))
        }
    }

    func testMovingPinchAcrossTileLevelsAndReleaseFrameIntervals() async throws {
        let (window, canvas) = try await makeWindow()
        defer { window.isHidden = true }
        let catalog = try GeoCatalog.load()
        func prepare(reduced: Bool) {
            canvas.update(catalog: catalog, visited: ["CN-310000", "CN-420100", "JPN"], routes: [], selected: nil,
                          paper: false, reduced: reduced, differentiated: false, active: true, fontScale: 1,
                          obstacles: [], annotation: nil, strongInk: false, request: nil)
        }
        prepare(reduced: true)
        canvas.apply(.locate(AtlasRouteStop(name: "Wuhan", latitude: 30.59, longitude: 114.30)))
        prepare(reduced: false)
        try await Task.sleep(for: .milliseconds(450))
        let original = canvas.camera.zoom
        let pinch = ScriptedMapPinch()
        let center = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        let action = NSSelectorFromString("pinch:")
        pinch.midpoint = center
        pinch.phase = .began
        _ = canvas.perform(action, with: pinch)
        var low = original, high = original
        var anchor: Double?
        let probe = FrameProbe()
        probe.advance = { timestamp in
            let start = anchor ?? timestamp
            anchor = start
            let t = (timestamp - start) * .pi
            pinch.phase = .changed
            pinch.midpoint = CGPoint(x: center.x + 44 * sin(t), y: center.y + 32 * sin(2 * t))
            pinch.scale = exp(1.6 * sin(t))
            pinch.speed = 1.6 * .pi * cos(t) * pinch.scale
            _ = canvas.perform(action, with: pinch)
            low = min(low, canvas.camera.zoom)
            high = max(high, canvas.camera.zoom)
        }
        let link = start(probe)
        defer { link.invalidate() }
        try await Task.sleep(for: .seconds(6))
        probe.advance = nil
        let released = canvas.camera.zoom
        pinch.phase = .ended
        _ = canvas.perform(action, with: pinch)
        try await Task.sleep(for: .seconds(1))
        XCTAssertLessThan(low, original / 4)
        XCTAssertGreaterThan(high, original * 4)
        XCTAssertGreaterThan(canvas.camera.zoom, released)
        report("PINCH", intervals(probe))
    }

    func testOnscreenJourneyFrameIntervals() async throws {
        let (window, canvas) = try await makeWindow()
        defer { window.isHidden = true }
        let catalog = try GeoCatalog.load()
        let route = AtlasRoute(id: "frame-test", title: "Pacific", stops: [
            AtlasRouteStop(name: "Shanghai", latitude: 31.2304, longitude: 121.4737),
            AtlasRouteStop(name: "Tokyo", latitude: 35.6762, longitude: 139.6503),
            AtlasRouteStop(name: "San Francisco", latitude: 37.7749, longitude: -122.4194)
        ])
        let visits: Set<String> = ["CN-310000", "JPN", "USA"]
        func prepare(reduced: Bool) {
            canvas.update(catalog: catalog, visited: visits, routes: [route], selected: nil,
                          paper: false, reduced: reduced, differentiated: false, active: true, fontScale: 1,
                          obstacles: [], annotation: nil, strongInk: false, request: nil)
        }
        var all: [Double] = []
        for _ in 0..<3 {
            prepare(reduced: true)
            canvas.apply(.world)
            prepare(reduced: false)
            try await Task.sleep(for: .milliseconds(350))
            let arrived = expectation(description: "The actual route reached its destination")
            canvas.onStory = { story in
                if story?.arrived == true { arrived.fulfill() }
            }
            let probe = FrameProbe()
            let link = start(probe)
            canvas.apply(.playRoute(route.id))
            await fulfillment(of: [arrived], timeout: 20)
            link.invalidate()
            canvas.onStory = nil
            all.append(contentsOf: intervals(probe))
        }
        report("REPLAY", all)
    }
}
