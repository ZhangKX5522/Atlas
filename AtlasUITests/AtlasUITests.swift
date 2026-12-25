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
    private func navigate(_ number: Int) {
        app.activate()
        let open = app.buttons["contents.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 6))
        open.click()
        let row = app.buttons["nav.\(number)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        if number == 1 {
            let newBook = app.buttons["record.new"]
            XCTAssertTrue(newBook.waitForExistence(timeout: 4))
            XCTAssertEqual(newBook.label, "新建旅行", app.debugDescription)
        }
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
    private func addStop(_ query: String, resultPrefix: String, title: String? = nil) {
        app.buttons["record.new"].click()
        let input = app.textFields["visit.search"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.click()
        input.typeText(query)
        let option = result(resultPrefix)
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        option.click()
        if let title {
            let field = app.textFields["visit.name"]
            XCTAssertTrue(field.waitForExistence(timeout: 4))
            field.click()
            field.typeKey("a", modifierFlags: .command)
            field.typeText(title)
        }
        let save = app.buttons["visit.save"]
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
    }
    func testVisitDeletionRequiresConfirmationAndKeepsOtherVisit() {
        launchLibrary()
        addStop("Paris", resultPrefix: "visit.place.", title: "Paris one")
        addStop("Paris", resultPrefix: "visit.place.", title: "Paris two")
        navigate(2)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'visit.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(rows.count, 2)
        let first = rows.matching(NSPredicate(format: "label CONTAINS 'Paris one'")).firstMatch
        let second = rows.matching(NSPredicate(format: "label CONTAINS 'Paris two'")).firstMatch
        XCTAssertTrue(first.exists)
        second.click()
        let remove = app.buttons["visit.delete"]
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        remove.click()
        let cancel = app.buttons["visit.delete.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        cancel.click()
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        remove.click()
        let confirm = app.buttons["visit.delete.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        navigate(2)
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertFalse(second.exists)
        XCTAssertEqual(rows.count, 1)
    }

    func testJourneyFromBlankLibraryThroughPlaybackAndRelaunch() throws {
        launchLibrary()
        navigate(1)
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
        navigate(2)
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
        navigate(2)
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

    func testCollectExistingVisitsAndAdjustWithoutDuplicatingTimeline() {
        launchLibrary()
        addStop("Shanghai", resultPrefix: "visit.place.CN-310000")
        addStop("Japan", resultPrefix: "visit.place.JPN")
        navigate(1)
        app.buttons["record.new"].click()
        let title = app.textFields["journey.name"]
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        title.click()
        title.typeText("East Asia")
        app.buttons["journey.import"].click()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey.import.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(rows.count, 2)
        app.buttons["journey.import.all"].click()
        XCTAssertTrue(app.buttons["取消全选"].waitForExistence(timeout: 4))
        evidence("Choose-existing-visits")
        app.buttons["journey.import.apply"].click()
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 5))
        evidence("New-journey-map")
        app.buttons["journey.save"].click()
        XCTAssertTrue(app.buttons["journey.play"].waitForExistence(timeout: 7))
        app.buttons["journey.organize"].click()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        let query = app.textFields["journey.import.search"]
        query.click()
        query.typeText("JPN")
        XCTAssertEqual(rows.count, 1)
        rows.firstMatch.click()
        app.buttons["journey.import.apply"].click()
        XCTAssertTrue(app.buttons["journey.play"].waitForNonExistence(timeout: 7))
        let remove = app.buttons["journey.delete"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.click()
        let confirm = app.buttons["journey.delete.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        evidence("Delete-journey-review")
        app.buttons["journey.delete.cancel"].click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 4))
        remove.click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 6))
        navigate(2)
        let timeline = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'visit.row.'"))
        XCTAssertTrue(timeline.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(timeline.count, 2)
    }

    func testEmptyMapNavigationSearchAndAppearance() {
        launchLibrary()
        XCTAssertTrue(app.buttons["map.menu"].waitForExistence(timeout: 20))
        evidence("World-map-light")
        for i in 1...4 {
            navigate(i)
            XCTAssertTrue(app.windows.firstMatch.exists)
        }
        navigate(0)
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
        app.buttons["contents.open"].click()
        app.buttons["settings.open"].click()
        let motion = app.descendants(matching: .any).matching(identifier: "settings.motion").firstMatch
        XCTAssertTrue(motion.waitForExistence(timeout: 6))
        motion.click()
        app.buttons["settings.appearance.dark"].click()
        app.buttons["settings.close"].click()
        evidence("World-map-dark")
    }
}
