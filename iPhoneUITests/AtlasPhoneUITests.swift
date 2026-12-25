import XCTest
import UIKit
import Vision

@MainActor
final class AtlasPhoneUITests: XCTestCase {
    private func launch(_ session: UUID, appearance: String = "light", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--atlas-ui-testing", session.uuidString, "-atlas.appearance", appearance, "-AppleLanguages", "(zh-Hans)"] + extra
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.windows.firstMatch.screenshot()
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testAtlasContentsAndYearGlobe() {
        let app = launch(UUID())
        let contents = app.buttons["contents.open"]
        XCTAssertTrue(contents.waitForExistence(timeout: 14))
        capture(app, "World")
        contents.tap()
        let annual = app.buttons["nav.4"]
        XCTAssertTrue(annual.waitForExistence(timeout: 6))
        capture(app, "Contents")
        annual.tap()
        let july = app.buttons["7 月"]
        XCTAssertTrue(july.waitForExistence(timeout: 8))
        july.tap()
        let root = app.windows.firstMatch
        root.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.56)).press(
            forDuration: 0.08, thenDragTo: root.coordinate(withNormalizedOffset: CGVector(dx: 0.73, dy: 0.56)))
        capture(app, "Globe")
        app.buttons["地图"].tap()
        XCTAssertTrue(app.buttons["phone.map.search"].waitForExistence(timeout: 5))
    }

    func testMinimumScaleLocksLatitudeAndStillPansAcrossLongitudes() throws {
        let app = launch(UUID(), extra: ["-atlas.reduceMotion", "YES"])
        let out = app.buttons["phone.map.zoomOut"]
        XCTAssertTrue(out.waitForExistence(timeout: 12))
        if out.isEnabled { out.tap() }
        let anchor = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.45))
        let down = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.64))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.45))
        func mapPatch() throws -> Data {
            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            // The middle of the chart excludes the status bar, controls, and tab bar.
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let rect = CGRect(x: w * 0.28, y: h * 0.30, width: w * 0.35, height: h * 0.24).integral
            let patch = try XCTUnwrap(image.cropping(to: rect))
            return try XCTUnwrap(UIImage(cgImage: patch).pngData())
        }
        let initial = try mapPatch()
        anchor.press(forDuration: 0.15, thenDragTo: down)
        XCTAssertEqual(try mapPatch(), initial, "The map should stay at the same latitude at minimum zoom")
        anchor.press(forDuration: 0.15, thenDragTo: right)
        XCTAssertNotEqual(try mapPatch(), initial, "The same zoom level should permit horizontal travel")
    }

    func testBothFixedExportChoicesOpenTheSystemShareSheet() throws {
        for scope in ["world", "china"] {
            let app = launch(UUID(), extra: ["-atlas.reduceMotion", "YES"])
            let menu = app.buttons["phone.map.menu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 12))
            menu.tap()
            let exports = app.buttons["phone.map.export"]
            XCTAssertTrue(exports.waitForExistence(timeout: 5))
            exports.tap()
            // iOS presents nested UIMenu actions with their visible localized titles.
            let world = app.buttons["世界全图"], china = app.buttons["中国全图"]
            XCTAssertTrue(world.waitForExistence(timeout: 5))
            XCTAssertTrue(china.exists)
            (scope == "world" ? world : china).tap()
            let name = scope == "world" ? "世界全图" : "中国全图"
            let preview = NSPredicate { _, _ in
                let filename = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Atlas-" + name))
                if filename.firstMatch.exists { return true }
                // Some OS releases draw the system-owned sheet without exposing its preview in the app's AX tree.
                // Read only its file header, above the share destinations.
                guard let screen = app.windows.firstMatch.screenshot().image.cgImage else { return false }
                let text = VNRecognizeTextRequest()
                text.recognitionLanguages = ["zh-Hans", "en-US"]
                text.regionOfInterest = CGRect(x: 0.1, y: 0.76, width: 0.8, height: 0.22)
                guard (try? VNImageRequestHandler(cgImage: screen).perform([text])) != nil else { return false }
                let header = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined()
                return header.contains(name) && header.contains("PNG") && header.contains("Atlas")
            }
            let presented = XCTNSPredicateExpectation(predicate: preview, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [presented], timeout: 15), .completed)
            app.terminate()
        }
    }

    func testPaperMapReachesBothScreenEdgesWithSystemNavigation() throws {
        let app = launch(UUID(), extra: ["-atlas.map.paper", "YES", "-atlas.reduceMotion", "YES"])
        let chart = app.descendants(matching: .any).matching(identifier: "phone.map.canvas").firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(chart.frame.minY, screen.minY + 1, "The map should reach the status bar")
        XCTAssertGreaterThanOrEqual(chart.frame.maxY, screen.maxY - 1, "The map should extend past the floating tabs")
        XCTAssertTrue(app.buttons["contents.open"].isHittable)
        capture(app, "07-Paper-full-bleed")
        let firstStop = app.buttons["phone.map.firstStop"]
        firstStop.tap()
        XCTAssertTrue(app.textFields["visit.search"].waitForExistence(timeout: 6))
        let cancel = app.buttons["visit.cancel"]
        let formIsReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: cancel)
        XCTAssertEqual(XCTWaiter.wait(for: [formIsReady], timeout: 5), .completed)
        cancel.tap()
        let dismissesUnchangedDraft = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                                 object: app.textFields["visit.search"])
        XCTAssertEqual(XCTWaiter.wait(for: [dismissesUnchangedDraft], timeout: 5), .completed,
                       "Cancel should dismiss an unchanged travel draft without confirmation")
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        device.orientation = .landscapeLeft
        let landscape = NSPredicate { _, _ in
            app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height &&
                firstStop.isHittable && app.buttons["phone.map.search"].isHittable
        }
        let expectation = XCTNSPredicateExpectation(predicate: landscape, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed)
        XCTAssertTrue(firstStop.isHittable)
        XCTAssertTrue(app.buttons["phone.map.search"].isHittable)
        capture(app, "09-Landscape")
    }

    func testFindRegionOnMapRecordAndOpenItsVisit() throws {
        let app = launch(UUID())
        let search = app.buttons["phone.map.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 12))
        search.tap()
        let query = app.textFields["search.query"]
        query.tap()
        query.typeText("France")
        let france = app.buttons["search.result.FRA"]
        XCTAssertTrue(france.waitForExistence(timeout: 6))
        france.tap()
        let record = app.buttons["phone.map.recordPlace"]
        XCTAssertTrue(record.waitForExistence(timeout: 6))
        capture(app, "08-Selection")
        record.tap()
        XCTAssertTrue(app.buttons["visit.save"].waitForExistence(timeout: 6))
        app.buttons["visit.save"].tap()
        let recent = app.buttons["最近到访"]
        XCTAssertTrue(recent.waitForExistence(timeout: 6))
        recent.tap()
        let actions = app.buttons["phone.visit.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 6))
        actions.tap()
        app.buttons["编辑记录"].tap()
        XCTAssertTrue(app.buttons["visit.save"].waitForExistence(timeout: 6))
        app.buttons["visit.cancel"].tap()
    }

    func testCollectExistingVisitsAndReviewLocationPreferences() {
        continueAfterFailure = false
        let app = launch(UUID())
        let search = app.buttons["phone.map.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        for (query, id) in [("Shanghai", "CN-310000"), ("Japan", "JPN")] {
            search.tap()
            let field = app.textFields["search.query"]
            XCTAssertTrue(field.waitForExistence(timeout: 6))
            field.tap()
            field.typeText(query)
            let match = app.buttons["search.result." + id]
            XCTAssertTrue(match.waitForExistence(timeout: 6))
            match.tap()
            let record = app.buttons["phone.map.recordPlace"]
            XCTAssertTrue(record.waitForExistence(timeout: 6))
            record.tap()
            let save = app.buttons["visit.save"]
            XCTAssertTrue(save.waitForExistence(timeout: 6))
            save.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 6))
        }
        app.buttons["contents.open"].tap()
        app.buttons["nav.1"].tap()
        XCTAssertTrue(app.buttons["nav.1"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["新建旅行"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["新建旅行"].firstMatch.tap()
        let name = app.descendants(matching: .any).matching(identifier: "journey.name").firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("East Asia")
        app.buttons["journey.import"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey.import.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(rows.count, 2)
        app.buttons["journey.import.all"].tap()
        capture(app, "Choose-existing-visits")
        app.buttons["journey.import.apply"].tap()
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["journey.import"].label.contains("2 站"))
        capture(app, "New-journey-map")
        app.buttons["journey.save"].tap()
        XCTAssertTrue(app.buttons["phone.journey.replay"].waitForExistence(timeout: 8))
        let remove = app.buttons["journey.delete"]
        if !remove.isHittable { app.swipeUp() }
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        capture(app, "Journey-detail-actions")
        remove.tap()
        let confirm = app.buttons["journey.delete.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture(app, "Delete-journey-review")
        app.buttons["journey.delete.cancel"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["phone.journey.replay"].exists)
        app.buttons["地图"].tap()
        capture(app, "Home-without-itinerary")
        app.buttons["phone.map.menu"].tap()
        let discover = app.buttons["phone.map.discover"]
        XCTAssertTrue(discover.waitForExistence(timeout: 6))
        discover.tap()
        XCTAssertTrue(app.switches["location.enabled"].firstMatch.waitForExistence(timeout: 6))
        capture(app, "Region-discovery-preferences")
    }

    func testWriteTwoStopsFollowRouteAndReopenTheJournal() throws {
        let session = UUID()
        let app = launch(session)
        XCTAssertTrue(app.buttons["phone.map.search"].waitForExistence(timeout: 15))
        capture(app, "01-World-map")
        app.buttons["contents.open"].tap()
        app.buttons["nav.1"].tap()
        XCTAssertTrue(app.buttons["nav.1"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["新建旅行"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["新建旅行"].firstMatch.tap()
        let title = app.descendants(matching: .any).matching(identifier: "journey.name").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        title.tap()
        title.typeText("Coastal notebook")
        app.buttons["journey.save"].tap()
        for (query, key) in [("Shanghai", "CN-310000"), ("Japan", "JPN")] {
            let add = app.buttons["添加一站"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 8))
            add.tap()
            let search = app.textFields["visit.search"]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText(query)
            let result = app.buttons["visit.place." + key]
            XCTAssertTrue(result.waitForExistence(timeout: 6))
            result.tap()
            let save = app.buttons["visit.save"]
            XCTAssertTrue(save.waitForExistence(timeout: 6))
            if key == "CN-310000" {
                app.buttons["visit.arrival"].tap()
                XCTAssertTrue(app.buttons["visit.calendar.apply"].waitForExistence(timeout: 5))
                capture(app, "02-Travel-calendar")
                app.buttons["visit.calendar.apply"].tap()
            }
            save.tap()
        }
        let replay = app.buttons["phone.journey.replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: 8))
        capture(app, "03-Journey")
        replay.tap()
        XCTAssertTrue(app.buttons["phone.map.menu"].waitForExistence(timeout: 6))
        capture(app, "04-Journey-playback")
        app.terminate()
        let reopened = launch(session, appearance: "dark")
        XCTAssertTrue(reopened.buttons["phone.map.menu"].waitForExistence(timeout: 10))
        capture(reopened, "Home-after-playback")
        reopened.buttons["contents.open"].tap()
        reopened.buttons["nav.1"].tap()
        let trip = reopened.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey.row.'")).firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 6))
        capture(reopened, "Journeys-cover-dark")
        trip.tap()
        XCTAssertTrue(reopened.buttons["phone.journey.replay"].waitForExistence(timeout: 6))
        let delete = reopened.buttons["journey.delete"]
        if !delete.isHittable { reopened.swipeUp() }
        delete.tap()
        let confirm = reopened.buttons["journey.delete.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture(reopened, "Delete-journey-dark")
        confirm.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 6))
        reopened.buttons["chapter.contents"].tap()
        reopened.buttons["nav.3"].tap()
        let group = reopened.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "phone.place.row.")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 8))
        capture(reopened, "05-Places-dark")
        reopened.buttons["phone.places.insights"].tap()
        capture(reopened, "06-Insights-dark")
    }
}
