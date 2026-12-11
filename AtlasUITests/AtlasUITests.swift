import XCTest

@MainActor
final class AtlasUITests: XCTestCase {
    private var app: XCUIApplication!
    private func launchLibrary() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["ATLAS_TEST_LIBRARY"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-NSQuitAlwaysKeepsWindows", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["record.new"].waitForExistence(timeout: 20))
    }
    private func evidence(_ name: String) {
        let screenshot = app.windows.firstMatch.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func result(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
    }
    private func addStop(_ query: String, resultPrefix: String) {
        app.buttons["record.new"].click()
        let input = app.textFields["visit.search"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.click()
        input.typeText(query)
        let option = result(resultPrefix)
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        option.click()
        let save = app.buttons["visit.save"]
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
    }
    func testJourneyFromBlankLibraryThroughPlaybackAndRelaunch() throws {
        launchLibrary()
        let nav = app.buttons["nav.1"]
        XCTAssertTrue(nav.waitForExistence(timeout: 10))
        nav.click()
        app.buttons["record.new"].click()
        let title = app.textFields["journey.name"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.click()
        title.typeText("Spring passage")
        app.buttons["journey.save"].click()
        let trip = result("journey.row.")
        XCTAssertTrue(trip.waitForExistence(timeout: 6))
        trip.click()
        addStop("Shanghai", resultPrefix: "visit.place.CN-310000")
        addStop("Tokyo", resultPrefix: "visit.place.")
        addStop("Paris", resultPrefix: "visit.place.")
        evidence("Journey-with-three-stops")
        let play = app.buttons["journey.play"]
        XCTAssertTrue(play.exists)
        play.click()
        XCTAssertTrue(app.buttons["map.menu"].waitForExistence(timeout: 8))
        evidence("Journey-playback")
        app.buttons["nav.2"].click()
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'visit.row.'")).count, 3)
        result("visit.row.").click()
        app.buttons["visit.edit"].click()
        let name = app.textFields["visit.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Paris in spring")
        app.buttons["visit.save"].click()
        app.terminate()
        app.launch()
        app.buttons["nav.2"].click()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", "Paris in spring")
            ).firstMatch.waitForExistence(timeout: 8))
        result("visit.row.").click()
        app.buttons["visit.delete"].click()
        app.buttons["visit.delete.confirm"].click()
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'visit.row.'")).count, 2)
    }

    func testEmptyMapNavigationSearchAndAppearance() {
        launchLibrary()
        XCTAssertTrue(app.buttons["map.menu"].waitForExistence(timeout: 20))
        evidence("World-map-light")
        for i in 1...4 {
            app.buttons["nav.\(i)"].click()
            XCTAssertTrue(app.windows.firstMatch.exists)
        }
        app.buttons["nav.0"].click()
        app.buttons["search.open"].click()
        let query = app.textFields["search.query"]
        XCTAssertTrue(query.waitForExistence(timeout: 6))
        query.click()
        query.typeText("Shanghai")
        let match = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'search.result.'")
        ).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        match.click()
        app.buttons["在地图查看"].click()
        XCTAssertTrue(app.buttons["记录此地"].waitForExistence(timeout: 6))
        app.buttons["settings.open"].click()
        let motion = app.descendants(matching: .any).matching(identifier: "settings.motion").firstMatch
        XCTAssertTrue(motion.waitForExistence(timeout: 6))
        motion.click()
        app.buttons["settings.appearance.dark"].click()
        app.buttons["settings.close"].click()
        evidence("World-map-dark")
    }
}
