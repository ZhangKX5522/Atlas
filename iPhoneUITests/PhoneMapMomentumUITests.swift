import UIKit
import XCTest

@MainActor
final class PhoneMapMomentumUITests: XCTestCase {
    func testEqualDragsTravelFartherWithFasterReleaseAndStopAfterAHold() throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "Momentum is suppressed by Reduce Motion.")
        let slow = try displacement(velocity: 100)
        let fast = try displacement(velocity: 460)
        let held = try displacement(velocity: 460, hold: 0.4)
        print("ATLAS_PAN_TRAVEL slow=\(slow)pt fast=\(fast)pt held=\(held)pt")
        XCTAssertGreaterThan(fast, slow + 20)
        XCTAssertGreaterThan(fast, held + 20)
        XCTAssertEqual(Double(held), Double(slow), accuracy: 20)
    }

    func testLandscapeAtTheZoomFloorAcceptsOnlyTheHorizontalPartOfAFlick() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--atlas-ui-testing", UUID().uuidString, "-atlas.map.paper", "NO", "-atlas.reduceMotion", "NO"]
        app.launch()
        let out = app.buttons["phone.map.zoomOut"]
        XCTAssertTrue(out.waitForExistence(timeout: 12))
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        device.orientation = .landscapeLeft
        let window = app.windows.firstMatch
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            window.frame.width > window.frame.height && out.isHittable
        }, object: nil)
        guard XCTWaiter.wait(for: [turned], timeout: 8) == .completed else {
            XCTFail("The device did not turn to landscape")
            return
        }
        out.tap()
        Thread.sleep(forTimeInterval: 0.6)
        let width = Int(window.frame.width.rounded())
        let before = try terrain(app, width: width)
        let origin = window.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.36))
        let south = window.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.63))
        let diagonal = window.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.63))
        origin.press(forDuration: 0.06, thenDragTo: south, withVelocity: 650, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 0.5)
        let vertical = try terrain(app, width: width)
        XCTAssertEqual(try matchingShift(before: before, after: vertical, width: width), 0)
        origin.press(forDuration: 0.06, thenDragTo: diagonal, withVelocity: 650, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 1.4)
        let moved = try matchingShift(before: vertical, after: terrain(app, width: width), width: width)
        print("ATLAS_LANDSCAPE_PAN horizontal=\(moved)pt")
        XCTAssertGreaterThan(moved, width / 7)
    }

    private func displacement(velocity: XCUIGestureVelocity, hold: TimeInterval = 0) throws -> Int {
        let app = XCUIApplication()
        app.launchArguments = ["--atlas-ui-testing", UUID().uuidString, "-atlas.map.paper", "NO", "-atlas.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["phone.map.search"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["phone.map.search"].isHittable)
        let width = Int(app.frame.width.rounded())
        let before = try terrain(app, width: width)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.31, dy: 0.42))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.42))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: velocity, thenHoldForDuration: hold)

        // XCTest can wait for the app to idle at the end of a gesture. Compare settled
        // geography, so the measurement is independent of when the first screenshot returns.
        Thread.sleep(forTimeInterval: 1.5)
        let after = try terrain(app, width: width)
        XCTAssertFalse(app.buttons["phone.map.recordPlace"].exists)
        let shift = try matchingShift(before: before, after: after, width: width)
        XCTAssertGreaterThan(shift, width / 10, "The map must visibly follow the gesture")
        return shift
    }

    /// Sample a strip of coastlines and relief, clear of navigation chrome, at one pixel per horizontal point.
    private func terrain(_ app: XCUIApplication, width: Int) throws -> [UInt8] {
        XCTAssertEqual(app.state, .runningForeground)
        // A landscape screenshot may store its pixels in portrait order with
        // an orientation tag. UIKit applies that tag before we match coastlines.
        let window = app.windows.firstMatch
        let size = window.frame.size
        let screen = window.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let strip = CGSize(width: size.width, height: size.height / 3)
        let upright = UIGraphicsImageRenderer(size: strip, format: format).image { _ in
            screen.draw(in: CGRect(x: 0, y: -size.height / 4, width: size.width, height: size.height))
        }
        let chart = try XCTUnwrap(upright.cgImage)
        let height = 64
        var pixels = [UInt8](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: width,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.interpolationQuality = .high
            context.draw(chart, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    private func matchingShift(before: [UInt8], after: [UInt8], width: Int) throws -> Int {
        // The left fifth of the atlas remains visible even after a substantial flick to the right.
        let samples = stride(from: 0, to: before.count, by: width).flatMap { row in
            stride(from: row + width / 24, to: row + width / 4, by: 3)
        }
        let costs = (0...width * 3 / 5).map { offset in
            samples.reduce(0) { sum, i in sum + abs(Int(before[i]) - Int(after[i + offset])) }
        }
        let best = try XCTUnwrap(costs.indices.min { costs[$0] < costs[$1] })
        if best > 0 {
            XCTAssertLessThan(costs[best] * 2, costs[0], "The same terrain must be identifiable in the final frame")
        } else {
            XCTAssertLessThanOrEqual(costs[0], samples.count, "A locked axis must keep the same map pixels")
        }
        return best
    }
}
