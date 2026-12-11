import AppKit
import SwiftUI
import XCTest

@testable import Atlas

@MainActor
final class CalendarControlTests: XCTestCase {
    func testHistoricalInputLeapDaysAndUTCRoundTrip() throws {
        for input in ["2000-02-29", " 2000年2月29日 ", "2000/2/29"] {
            let date = try XCTUnwrap(EditorCalendar.parse(input))
            XCTAssertEqual(EditorCalendar.iso(date), "2000-02-29")
            XCTAssertEqual(TravelDay.calendar.component(.hour, from: date), 12)
            XCTAssertEqual(date, TravelDay.normalized(date))
        }
        for invalid in ["", "1900-02-29", "2024-04-31", "2024-09", "-002-01-01", "05/03/24", "2024--03"] {
            XCTAssertNil(EditorCalendar.parse(invalid), invalid)
        }
    }

    func testMondayFirstGridSpansRealAdjacentMonths() throws {
        let january = try XCTUnwrap(EditorCalendar.parse("2021-01-20"))
        let actual = EditorCalendar.cells(in: january).compactMap { $0 }.map(EditorCalendar.iso)
        XCTAssertEqual(actual.count, 42)
        XCTAssertEqual(actual.first, "2020-12-28")
        XCTAssertEqual(actual.last, "2021-02-07")
        XCTAssertEqual(actual[4], "2021-01-01")
        let leap = try XCTUnwrap(EditorCalendar.parse("2024-02-29"))
        XCTAssertTrue(EditorCalendar.cells(in: leap).contains(leap))
    }

    func testCalendarPopoverTypedAndPickedDatesPersistAndCanBeRemoved() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = TravelLibrary(directory: folder)
        let catalog = try GeoCatalog.load()
        var visit = Visit()
        let place = try XCTUnwrap(catalog.search("Tokyo").first)
        visit.placeName = "东京的初雪"
        visit.countryName = place.countryName
        visit.countryID = place.countryID
        visit.regionID = place.regionID
        visit.city = place.name
        visit.latitude = place.coordinate.latitude
        visit.longitude = place.coordinate.longitude
        visit.arrival = try XCTUnwrap(EditorCalendar.parse("2024-02-27"))
        visit.notes = "沿着隅田川散步。"
        visit = try library.save(visit)
        let window = await show(VisitEditor(library: library, catalog: catalog, visit: visit))
        defer { window.close() }
        try captureEditorWindow(window, "Atlas-visit-editor")
        try await click("visit.arrival", in: window)
        let first = try await calendarPopover(from: window)
        try captureEditorWindow(first, "Atlas-calendar-arrival")
        try await type("1995-02-29", in: first)
        try await click("calendar.apply", in: first)
        XCTAssertTrue(first.isVisible)
        try await type("1996-02-28", in: first)
        let input = try XCTUnwrap(first.contentView.flatMap { field(in: $0) })
        let editor = try XCTUnwrap(first.fieldEditor(false, for: input) as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertFalse(first.isVisible)

        try await click("visit.departure", in: window)
        let second = try await calendarPopover(from: window)
        try await type("1996-02-27", in: second)
        try await click("calendar.apply", in: second)
        XCTAssertTrue(second.isVisible)
        try await click("calendar.next", in: second)
        try await click("calendar.period", in: second)
        try captureEditorWindow(second, "Atlas-calendar-months")
        try await click("calendar.next", in: second)
        try await click("calendar.previous", in: second)
        try await click("calendar.month.3", in: second)
        try await click("calendar.day.1996-03-02", in: second)
        XCTAssertFalse(second.isVisible)
        try await click("visit.departure", in: window)
        let range = try await calendarPopover(from: window)
        try captureEditorWindow(range, "Atlas-calendar-range")
        try await click("calendar.day.1996-03-02", in: range)
        try await click("visit.save", in: window)
        let saved = try XCTUnwrap(TravelLibrary(directory: folder).visits.first)
        XCTAssertEqual(EditorCalendar.iso(saved.arrival), "1996-02-28")
        XCTAssertEqual(saved.departure.map(EditorCalendar.iso), "1996-03-02")

        let reopened = await show(
            VisitEditor(library: library, catalog: catalog, visit: saved)
                .environment(\.dynamicTypeSize, .xxLarge)
                .environment(\.atlasMotion, AtlasMotion(reduced: true))
                .frame(width: 414, height: 465), appearance: .darkAqua)
        defer { reopened.close() }
        try captureEditorWindow(reopened, "Atlas-visit-editor-dark")
        try await click("visit.departure.remove", in: reopened)
        try await click("visit.appendix", in: reopened)
        try await click("visit.tags", in: reopened)
        let tags = try XCTUnwrap(reopened.firstResponder as? NSTextView)
        tags.insertText("初雪、散步", replacementRange: tags.selectedRange())
        try await click("visit.save", in: reopened)
        let final = try XCTUnwrap(TravelLibrary(directory: folder).visits.first)
        XCTAssertNil(final.departure)
        XCTAssertEqual(final.arrival, saved.arrival)
        XCTAssertEqual(final.notes, saved.notes)
        XCTAssertEqual(Set(final.tags), ["初雪", "散步"])
    }

    func testCalendarInMainWindowAndCancellingAnOptionalDeparture() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = TravelLibrary(directory: folder)
        let catalog = try GeoCatalog.load()
        let kyoto = try XCTUnwrap(catalog.search("Kyoto").first)
        var visit = Visit()
        visit.placeName = "京都 · 鸭川"
        visit.city = kyoto.cityName ?? kyoto.name
        visit.regionID = kyoto.regionID
        visit.countryID = kyoto.countryID
        visit.countryName = kyoto.countryName
        visit.latitude = kyoto.coordinate.latitude
        visit.longitude = kyoto.coordinate.longitude
        visit.arrival = try XCTUnwrap(EditorCalendar.parse("2024-04-30"))
        visit.notes = "傍晚，沿鸭川看樱花。"
        visit = try library.save(visit)
        let state = AtlasState()
        let window = await show(AtlasWindow(library: library, state: state).frame(width: 1150, height: 730))
        defer { window.close() }
        state.sheet = .visit(visit, nil, nil)
        var editor: NSWindow?
        for _ in 0..<60 {
            if let sheet = window.attachedSheet, let view = sheet.contentView, containsNameField(view) {
                editor = sheet
                break
            }
            try await Task.sleep(for: .milliseconds(75))
        }
        let sheet = try XCTUnwrap(editor, "到访编辑器必须显示在主窗口内")
        try await Task.sleep(for: .milliseconds(350))
        try await click("visit.departure", in: sheet)
        let popover = try await calendarPopover(from: sheet)
        try captureEditorWindow(popover, "Atlas-calendar-in-map")
        try key("\u{f703}", code: 124, in: popover)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(popover.contentView.flatMap { field(in: $0) }?.stringValue, "2024-05-01")
        try key("\u{f703}", code: 124, in: popover)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(popover.contentView.flatMap { field(in: $0) }?.stringValue, "2024-05-02")
        try key("\u{1b}", code: 53, in: popover)
        try await Task.sleep(for: .milliseconds(270))
        XCTAssertFalse(popover.isVisible)
        XCTAssertTrue(sheet.isVisible)
        try await click("visit.save", in: sheet)
        let result = try XCTUnwrap(TravelLibrary(directory: folder).visits.first)
        XCTAssertNil(result.departure)
        XCTAssertEqual(result.id, visit.id)
    }

    private func key(_ character: String, code: UInt16, in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }

    private func containsNameField(_ view: NSView) -> Bool {
        if let text = view as? NSTextField, text.placeholderString == "地点名称" { return true }
        for child in view.subviews {
            if containsNameField(child) { return true }
        }
        return false
    }

    private func show<V: View>(_ view: V, appearance: NSAppearance.Name = .aqua) async -> NSWindow {
        let host = NSHostingController(rootView: view.environment(\.locale, Locale(identifier: "zh_CN")).environment(\.measuresEditorControls, true))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = "Atlas"
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(host.view.fittingSize)
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(320))
        return window
    }

    private func field(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.placeholderString == "YYYY-MM-DD" { return field }
        for child in view.subviews {
            if let match = field(in: child) { return match }
        }
        return nil
    }

    private func calendarPopover(from window: NSWindow) async throws -> NSWindow {
        for _ in 0..<20 {
            if let found = NSApp.windows.first(where: {
                $0 !== window && $0.isVisible && $0.contentView.flatMap { field(in: $0) } != nil
            }) { return found }
            try await Task.sleep(for: .milliseconds(50))
        }
        return try XCTUnwrap(nil, "未找到日历浮层")
    }

    private func type(_ date: String, in window: NSWindow) async throws {
        let field = try XCTUnwrap(window.contentView.flatMap { self.field(in: $0) })
        field.selectText(nil)
        let editor = try XCTUnwrap(window.fieldEditor(false, for: field) as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(date, replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(100))
    }

    private func element(_ id: String, in node: NSAccessibilityProtocol, depth: Int = 0) -> NSAccessibilityProtocol? {
        if node.accessibilityIdentifier() == id { return node }
        guard depth < 25 else { return nil }
        for child in node.accessibilityChildren() ?? [] {
            if let ax = child as? NSAccessibilityProtocol, let match = element(id, in: ax, depth: depth + 1) { return match }
        }
        return nil
    }

    private func click(_ id: String, in window: NSWindow) async throws {
        let p: NSPoint
        if let node = element(id, in: window), !node.accessibilityFrame().isEmpty {
            let frame = node.accessibilityFrame()
            p = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        } else {
            p = try editorControlCenter(id, in: window)
        }
        let now = ProcessInfo.processInfo.systemUptime
        for (offset, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [], timestamp: now + Double(offset) * 0.045,
                windowNumber: window.windowNumber, context: nil, eventNumber: offset + 1, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(300))
    }


}

/// Resolve the rendered control in this process when macOS does not vend virtual AX children
/// to a standalone unit-test host. The caller still delivers a native button click at its actual center.
@MainActor
func editorControlCenter(_ id: String, in window: NSWindow) throws -> NSPoint {
    func find(in view: NSView) -> NSView? {
        if view.identifier?.rawValue == "atlas.measure." + id { return view }
        for child in view.subviews {
            if let hit = find(in: child) { return hit }
        }
        return nil
    }
    let anchor = try XCTUnwrap(window.contentView.flatMap(find), "找不到控件 " + id)
    if !anchor.visibleRect.contains(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY)) {
        anchor.scrollToVisible(anchor.bounds)
        window.contentView?.layoutSubtreeIfNeeded()
    }
    let rect = anchor.convert(anchor.bounds, to: nil)
    XCTAssertFalse(rect.isEmpty, id)
    return NSPoint(x: rect.midX, y: rect.midY)
}

@MainActor
func captureEditorWindow(_ window: NSWindow, _ name: String) throws {
    guard let directory = ProcessInfo.processInfo.environment["ATLAS_SCREENSHOT_DIRECTORY"] else { return }
    let output = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    window.displayIfNeeded()
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", "-o", "-l", String(window.windowNumber),
                      output.appendingPathComponent(name + ".png").path]
    try task.run()
    task.waitUntilExit()
    XCTAssertEqual(task.terminationStatus, 0)
}
