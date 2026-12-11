import XCTest

@MainActor
final class PhoneDragPerformanceTests: XCTestCase {
    func testContinuousWuhanMapDraggingHitches() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("XCTHitchMetric requires iOS 26") }
        let app = XCUIApplication()
        app.launchArguments = ["--atlas-ui-testing", UUID().uuidString, "-atlas.map.paper", "NO", "-atlas.reduceMotion", "NO"]
        app.launch()
        let search = app.buttons["phone.map.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 12))
        search.tap()
        let field = app.textFields["search.query"]
        field.tap()
        field.typeText("Wuhan")
        let wuhan = app.buttons["search.result.CN-420100"]
        XCTAssertTrue(wuhan.waitForExistence(timeout: 8))
        wuhan.tap()
        XCTAssertTrue(app.buttons["phone.map.recordPlace"].waitForExistence(timeout: 8))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.44))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.44))
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTHitchMetric(application: app), XCTCPUMetric(application: app)], options: options) {
            for _ in 0..<2 {
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 240, thenHoldForDuration: 0)
                end.press(forDuration: 0.05, thenDragTo: start, withVelocity: 240, thenHoldForDuration: 0)
            }
        }
    }
}
