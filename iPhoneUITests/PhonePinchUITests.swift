import UIKit
import XCTest

@MainActor
final class PhonePinchUITests: XCTestCase {
    func testLandscapeClosingPinchReturnsToTheWorldWithoutCrossingTabs() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--atlas-ui-testing", UUID().uuidString, "-atlas.map.paper", "NO", "-atlas.reduceMotion", "NO"]
        app.launch()
        let device = XCUIDevice.shared
        defer {
            device.orientation = .portrait
            app.terminate()
        }
        let map = app.descendants(matching: .any).matching(identifier: "phone.map.canvas").firstMatch
        guard map.waitForExistence(timeout: 12) else { return XCTFail("The map did not appear") }
        let window = app.windows.firstMatch
        device.orientation = .landscapeLeft
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            window.frame.width > window.frame.height && app.buttons["phone.map.zoomOut"].isHittable
        }, object: nil)
        guard XCTWaiter.wait(for: [rotated], timeout: 8) == .completed else {
            return XCTFail("Atlas did not enter landscape")
        }
        app.buttons["phone.map.zoomOut"].tap()
        let world = try settledTerrain(window)
        app.buttons["phone.map.zoomIn"].tap()
        let detail = try settledTerrain(window)
        let enlarged = scale(from: world, to: detail)
        XCTAssertGreaterThan(enlarged, 1.25)
        map.pinch(withScale: 0.32, velocity: -2)
        guard map.isHittable else { return XCTFail("The closing pinch left the map") }
        let closed = scale(from: world, to: try settledTerrain(window))
        print("ATLAS_PINCH landscape opening=\(enlarged) closing=\(closed)")
        XCTAssertEqual(closed, 1, accuracy: 0.08)
    }

    func testSystemPinchesMagnifyTheTerrainAndZoomOutRestoresThePoleToPoleView() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--atlas-ui-testing", UUID().uuidString, "-atlas.map.paper", "NO", "-atlas.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }
        let map = app.descendants(matching: .any).matching(identifier: "phone.map.canvas").firstMatch
        guard map.waitForExistence(timeout: 12) else {
            return XCTFail("The map did not appear")
        }
        let window = app.windows.firstMatch
        let zoomOut = app.buttons["phone.map.zoomOut"]

        // XCTest starts the touches only a few points apart. Give even a slow
        // gesture enough travel to clear UIKit's pinch recognition threshold.
        for velocity: CGFloat in [0.7, 4] {
            let world = try settledTerrain(window)
            map.pinch(withScale: 2.4, velocity: velocity)
            guard map.isHittable else { return XCTFail("The opening pinch left the map") }
            let detail = try settledTerrain(window)
            let enlarged = scale(from: world, to: detail)
            XCTAssertGreaterThan(enlarged, 1.15)
            // In portrait XCTest starts a closing pinch inside the floating tab bar.
            // Use the map's zoom-out button to check the lower bound without switching tabs.
            var restored = detail
            var returned = enlarged
            for _ in 0..<3 {
                zoomOut.tap()
                restored = try settledTerrain(window)
                returned = scale(from: world, to: restored)
                if abs(returned - 1) <= 0.04 { break }
            }
            print("ATLAS_PINCH velocity=\(velocity) magnification=\(enlarged) restored=\(returned)")
            XCTAssertEqual(returned, 1, accuracy: 0.08)
            XCTAssertFalse(app.buttons["phone.map.recordPlace"].exists)

            // Compare thin strips of map outside the status bar and tab controls.
            // Blank or transparent margins must not replace the polar ink.
            for row in [1, height - 2] {
                let strip = (row * width)..<((row + 1) * width)
                let change = strip.reduce(0) { $0 + abs(Int(world[$1]) - Int(restored[$1])) }
                XCTAssertLessThan(change, width * 18)
            }
        }
    }

    private let width = 160
    private let height = 320

    private func settledTerrain(_ window: XCUIElement) throws -> [UInt8] {
        var previous = try sample(window)
        let deadline = CACurrentMediaTime() + 4
        repeat {
            let next = try sample(window)
            let change = stride(from: width * 65, to: width * 240, by: 7).reduce(0) {
                $0 + abs(Int(previous[$1]) - Int(next[$1]))
            }
            if change < 160 { return next }
            previous = next
        } while CACurrentMediaTime() < deadline
        XCTFail("The atlas was still moving after the pinch")
        return previous
    }

    private func sample(_ window: XCUIElement) throws -> [UInt8] {
        let shot = window.screenshot().image
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bitmap = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            shot.draw(in: CGRect(origin: .zero, size: size))
        }
        let image = try XCTUnwrap(bitmap.cgImage)
        var pixels = [UInt8](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: width,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(origin: .zero, size: size))
        }
        return pixels
    }

    /// Find the magnification whose coastlines best explain the post-gesture image.
    /// The center is the midpoint of the system pinch. Bound individual pixel costs
    /// so changes in map labels and grid spacing cannot dominate the match.
    private func scale(from source: [UInt8], to result: [UInt8]) -> Double {
        var bestScale = 1.0
        var bestCost = Int.max
        for step in 40...160 {
            let scale = Double(step) / 50
            var cost = 0
            for y in stride(from: 80, through: 235, by: 3) {
                let sy = (Double(y - height / 2) / scale).rounded()
                let row = (height / 2 + Int(sy)) * width
                for x in stride(from: 28, through: 132, by: 3) {
                    let sx = width / 2 + Int((Double(x - width / 2) / scale).rounded())
                    cost += min(65, abs(Int(source[row + sx]) - Int(result[y * width + x])))
                }
            }
            if cost < bestCost {
                bestCost = cost
                bestScale = scale
            }
        }
        return bestScale
    }
}
