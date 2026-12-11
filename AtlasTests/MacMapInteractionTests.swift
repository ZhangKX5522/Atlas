import AppKit
import QuartzCore
import XCTest
@testable import Atlas

@MainActor
final class MacMapInteractionTests: XCTestCase {
    private func host() throws -> (NSWindow, AtlasMapCanvas, GeoCatalog) {
        _ = NSApplication.shared
        let catalog = try GeoCatalog.load()
        let canvas = AtlasMapCanvas(frame: CGRect(x: 0, y: 0, width: 936, height: 650))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.center()
        window.orderFront(nil)
        canvas.update(catalog: catalog, visited: ["CN-420100", "CN-310000", "JPN"], routes: [],
                      selection: nil, paper: false, reduced: true, request: nil)
        canvas.perform(.locate(AtlasRouteStop(name: "武汉", latitude: 30.59, longitude: 114.3)))
        canvas.update(catalog: catalog, visited: canvas.visitedIDs, routes: [], selection: nil,
                      paper: false, reduced: false, request: nil)
        window.displayIfNeeded()
        return (window, canvas, catalog)
    }

    func testAppKitMouseFlickBrakesBeforePickingAPlaceAndHeldDragStaysPut() async throws {
        let (window, canvas, _) = try host()
        defer { canvas.shutdown(); window.close() }
        var taps = 0
        canvas.onSelection = { _ in taps += 1 }
        func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 325),
                modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            window.sendEvent(event)
        }
        try send(.leftMouseDown, 320)
        for i in 1...6 {
            try await Task.sleep(for: .milliseconds(16))
            try send(.leftMouseDragged, 320 + 16 * CGFloat(i))
        }
        try send(.leftMouseUp, 416)
        let released = canvas.viewport
        try await Task.sleep(for: .milliseconds(105))
        let caught = canvas.viewport.camera
        let drift = (released.camera.center.x - caught.center.x) * released.scale
        XCTAssertGreaterThan(drift, 15)
        try send(.leftMouseDown, 416)
        try send(.leftMouseUp, 416)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(canvas.viewport.camera, caught)
        XCTAssertEqual(taps, 0)
        try send(.leftMouseDown, 416)
        try send(.leftMouseDragged, 366)
        try await Task.sleep(for: .milliseconds(200))
        try send(.leftMouseUp, 366)
        let held = canvas.viewport.camera
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(canvas.viewport.camera, held)
        try send(.leftMouseDown, 366)
        try send(.leftMouseUp, 366)
        XCTAssertEqual(taps, 1)
        print(String(format: "ATLAS_MAC mouse after 105ms=%.2f pt; held=0", drift))
    }

    func testTrackpadTransferAndPinchAnchorThroughCoastAndReduceMotion() async throws {
        let (window, canvas, catalog) = try host()
        defer { canvas.shutdown(); window.close() }
        let a = CGPoint(x: 316, y: 295)
        let b = CGPoint(x: 391, y: 249)
        func input(_ source: MacMapInteraction.Source, _ phase: NSEvent.Phase, _ delta: CGPoint, _ point: CGPoint) {
            canvas.receiveGesture(source, phase: phase, delta: delta, anchor: point, at: CACurrentMediaTime())
        }
        input(.trackpad, .began, .zero, a)
        input(.trackpad, .changed, CGPoint(x: 54, y: -2), a)
        let initial = canvas.viewport
        let landmark = initial.world(a)
        input(.pinch, .began, .zero, a)
        input(.trackpad, .ended, .zero, a)
        XCTAssertEqual(initial.camera, canvas.viewport.camera)
        for i in 1...8 {
            try await Task.sleep(for: .milliseconds(16))
            let point = CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / 8, y: a.y + (b.y - a.y) * CGFloat(i) / 8)
            input(.pinch, .changed, CGPoint(x: 0, y: 0.05), point)
        }
        let lift = canvas.viewport.camera.zoom
        input(.pinch, .ended, .zero, .zero)
        try await Task.sleep(for: .milliseconds(175))
        let projected = canvas.viewport.screen(landmark)
        let error = hypot(projected.x - b.x, projected.y - b.y)
        XCTAssertLessThan(error, 0.001)
        XCTAssertGreaterThan(canvas.viewport.camera.zoom, lift * 1.03)
        print(String(format: "ATLAS_MAC pinch factor=%.4f anchor error=%.6f pt", canvas.viewport.camera.zoom / lift, error))
        let caught = canvas.viewport.camera
        input(.trackpad, .began, .zero, b)
        input(.pinch, .ended, .zero, .zero)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(canvas.viewport.camera, caught)
        input(.trackpad, .changed, CGPoint(x: 32, y: 0), b)
        input(.trackpad, .ended, .zero, .zero)
        canvas.update(catalog: catalog, visited: canvas.visitedIDs, routes: [], selection: nil,
                      paper: false, reduced: true, request: nil)
        input(.pinch, .began, .zero, a)
        input(.pinch, .changed, CGPoint(x: 0, y: -0.3), a)
        input(.pinch, .ended, .zero, .zero)
        let stopped = canvas.viewport.camera
        XCTAssertLessThan(stopped.zoom, caught.zoom)
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(canvas.viewport.camera, stopped)
    }

    func testWheelAtWorldLimitAndResizePreservePoles() async throws {
        let (window, canvas, catalog) = try host()
        defer { canvas.shutdown(); window.close() }
        for pointer in [CGPoint(x: 198, y: 201), CGPoint(x: 569, y: 366)] {
            let point = canvas.viewport.world(pointer)
            canvas.receiveGesture(.wheel, phase: [], delta: CGPoint(x: 0, y: 0.12),
                                  anchor: pointer, at: CACurrentMediaTime())
            XCTAssertEqual(canvas.viewport.screen(point).x, pointer.x, accuracy: 0.001)
            XCTAssertEqual(canvas.viewport.screen(point).y, pointer.y, accuracy: 0.001)
        }
        canvas.update(catalog: catalog, visited: canvas.visitedIDs, routes: [], selection: nil,
                      paper: true, reduced: true, request: nil)
        canvas.perform(.world)
        canvas.update(catalog: catalog, visited: canvas.visitedIDs, routes: [], selection: nil,
                      paper: true, reduced: false, request: nil)
        let anchor = CGPoint(x: 15, y: 125)
        canvas.receiveGesture(.wheel, phase: [], delta: CGPoint(x: 0, y: -0.35), anchor: anchor, at: CACurrentMediaTime())
        XCTAssertLessThan(canvas.presentation.transform.a, 1)
        XCTAssertEqual(canvas.presentation.transform.d, 1)
        try await Task.sleep(for: .milliseconds(730))
        XCTAssertEqual(canvas.presentation.transform, .identity)
        let start = canvas.viewport.camera
        canvas.receiveGesture(.trackpad, phase: .began, delta: CGPoint(x: 100, y: 350), anchor: anchor, at: CACurrentMediaTime())
        XCTAssertLessThan(canvas.viewport.camera.center.x, start.center.x)
        XCTAssertEqual(canvas.viewport.camera.center.y, 0)
        for size in [CGSize(width: 630, height: 791), CGSize(width: 1210, height: 450)] {
            window.setContentSize(size)
            canvas.layoutSubtreeIfNeeded()
            XCTAssertEqual(canvas.viewport.camera.zoom, MapCameraLimits(size: size).minimumZoom, accuracy: 0.00001)
            XCTAssertEqual(canvas.viewport.chartBounds.height, size.height, accuracy: 0.00001)
            XCTAssertEqual(canvas.viewport.camera.center.y, 0)
        }
    }
}
