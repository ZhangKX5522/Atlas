import AppKit
import SwiftUI
import XCTest

@testable import Atlas

/// Exercises the shipped SwiftUI views through their AppKit backing controls and window-local
/// mouse events. No event is posted to another app and no macOS accessibility grant is needed.
@MainActor
final class EditorInteractionTests: XCTestCase {
    private func show<V: View>(_ view: V) async -> NSWindow {
        let controller = NSHostingController(
            rootView: view.environment(\.locale, Locale(identifier: "zh_CN")).environment(\.measuresEditorControls, true))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.title = "Atlas"
        window.setContentSize(controller.view.fittingSize)
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        await settle()
        return window
    }

    private func settle(_ ms: Int = 120) async {
        try? await Task.sleep(for: .milliseconds(ms))
    }

    private func textField(in view: NSView, id: String, placeholder: String) -> NSTextField? {
        if let f = view as? NSTextField,
            f.cell?.accessibilityIdentifier() == id || f.placeholderString == placeholder
        {
            return f
        }
        for child in view.subviews {
            if let found = textField(in: child, id: id, placeholder: placeholder) { return found }
        }
        return nil
    }

    private func replaceText(_ text: String, in field: NSTextField, window: NSWindow) throws {
        field.selectText(nil)
        let editor = try XCTUnwrap(window.fieldEditor(false, for: field) as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    private func click(_ point: CGPoint, in window: NSWindow) throws {
        let now = ProcessInfo.processInfo.systemUptime
        for (offset, kind) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: kind, location: point, modifierFlags: [],
                    timestamp: now + Double(offset) * 0.05, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1 + offset, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
        }
    }

    private func primaryButton(in window: NSWindow) throws {
        let view = try XCTUnwrap(window.contentView)
        try click(CGPoint(x: view.bounds.width - 53, y: 24), in: window)
    }

    private func add(
        _ query: String, expectedRegion: String, to journey: Journey,
        library: TravelLibrary, catalog: GeoCatalog
    ) async throws {
        let before = library.visits.count
        let window = await show(VisitEditor(library: library, catalog: catalog, initialJourneyID: journey.id))
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let search = try XCTUnwrap(textField(in: content, id: "visit.search", placeholder: "搜索城市、国家或地区"))
        if query == "Shanghai" { try captureEditorWindow(window, "Atlas-first-visit") }
        try replaceText(query, in: search, window: window)
        await settle(450)
        let first = try XCTUnwrap(catalog.search(query).first)
        try click(try editorControlCenter("visit.place." + first.id, in: window), in: window)
        await settle()
        let name = try XCTUnwrap(textField(in: content, id: "visit.name", placeholder: "地点名称"))
        XCTAssertFalse(name.stringValue.isEmpty)
        try click(try editorControlCenter("visit.save", in: window), in: window)
        await settle()
        XCTAssertEqual(library.visits.count, before + 1)
        XCTAssertTrue(library.visits.contains { $0.regionID == expectedRegion && $0.journeyID == journey.id })
    }

    func testSearchBrowseDisambiguationAndPreferencesAtXXL() async throws {
        let catalog = try GeoCatalog.load()
        var preferred: GeoPlace?
        let search = await show(
            AtlasSearch(catalog: catalog, inspect: { preferred = $0 }, record: { preferred = $0 })
                .environment(\.dynamicTypeSize, .xxLarge)
                .environment(\.atlasMotion, AtlasMotion(reduced: true))
                .frame(width: 414, height: 440))
        defer { search.close() }
        try captureEditorWindow(search, "Atlas-index-compact-XXL")
        try click(try editorControlCenter("search.browse.prefecture", in: search), in: search)
        await settle(240)
        let first = try XCTUnwrap(catalog.prefectures.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.first)
        try click(try editorControlCenter("search.result." + first.id, in: search), in: search)
        let field = try XCTUnwrap(search.contentView.flatMap { textField(in: $0, id: "search.query", placeholder: "搜索地点") })
        try replaceText("Sydney", in: field, window: search)
        await settle(320)
        let alternatives = catalog.search("Sydney")
        let canada = try XCTUnwrap(alternatives.first { $0.countryID == "CAN" })
        try click(try editorControlCenter("search.result." + canada.id, in: search), in: search)
        try captureEditorWindow(search, "Atlas-search-disambiguation")
        try click(try editorControlCenter("search.record", in: search), in: search)
        XCTAssertEqual(preferred?.id, canada.id)
        let suite = "Atlas.SettingsTests." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let settings = await show(
            AtlasSettings(library: TravelLibrary(directory: folder)).defaultAppStorage(prefs)
                .environment(\.dynamicTypeSize, .xxLarge)
                .environment(\.atlasMotion, AtlasMotion(reduced: true))
                .frame(width: 414, height: 440))
        defer { settings.close() }
        try click(try editorControlCenter("settings.appearance.dark", in: settings), in: settings)
        await settle()
        XCTAssertEqual(prefs.string(forKey: "atlas.appearance"), "dark")
        try click(try editorControlCenter("settings.appearance.light", in: settings), in: settings)
        await settle()
        try captureEditorWindow(settings, "Atlas-settings-compact-XXL")
        try click(try editorControlCenter("settings.sources", in: settings), in: settings)
        await settle()
        _ = try editorControlCenter("settings.sources.links", in: settings)
        XCTAssertTrue(settings.isVisible)
    }

    func testAppearanceSwitchPropagatesAcrossPresentedSettingsAndMainWindow() async throws {
        let suite = "Atlas.PresentedAppearance." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        prefs.set("light", forKey: "atlas.appearance")
        let state = AtlasState()
        let shell = await show(
            AtlasWindow(library: TravelLibrary(directory: folder), state: state)
                .defaultAppStorage(prefs).frame(width: 1080, height: 660))
        defer { shell.close() }
        state.sheet = .settings
        for _ in 0..<35 {
            if shell.attachedSheet != nil { break }
            await settle(60)
        }
        let sheet = try XCTUnwrap(shell.attachedSheet)
        await settle(320)
        for (value, expected) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            try click(try editorControlCenter("settings.appearance." + value, in: sheet), in: sheet)
            await settle(370)
            XCTAssertEqual(prefs.string(forKey: "atlas.appearance"), value)
            XCTAssertEqual(shell.contentView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), expected)
            XCTAssertEqual(sheet.contentView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), expected)
            if value == "dark" { try captureEditorWindow(sheet, "Atlas-settings-dark-in-map") }
        }
    }

    func testVisitDeletionRequiresConfirmationAndKeepsOtherVisit() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = TravelLibrary(directory: directory)
        var first = Visit()
        first.placeName = "巴黎"
        first.countryName = "法国"
        first.regionID = "FRA"
        first.countryID = "FRA"
        first.city = "巴黎"
        first.latitude = 48.86
        first.longitude = 2.35
        try library.save(first)
        var second = first
        second.id = UUID()
        second.arrival = first.arrival.addingTimeInterval(86_400)
        try library.save(second)
        let window = await show(
            VisitDetail(visit: second, library: library, journey: nil, state: AtlasState()))
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let remove = CGPoint(x: 55, y: 30)
        let confirm = CGPoint(x: content.bounds.width - 48, y: 30)
        try click(remove, in: window)
        await settle()
        XCTAssertEqual(library.visits.count, 2)
        try click(CGPoint(x: content.bounds.width - 128, y: 30), in: window)
        await settle()
        XCTAssertEqual(library.visits.count, 2)
        try click(remove, in: window)
        await settle()
        try click(confirm, in: window)
        await settle()
        let reopened = TravelLibrary(directory: directory)
        XCTAssertEqual(reopened.visits.map(\.id), [first.id])
        XCTAssertEqual(JournalIndex(visits: reopened.visits).visitedIDs, ["FRA"])
    }

    func testNativeControlsCreateJourneySearchSelectSaveEditAndRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "AtlasEditorUI-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = TravelLibrary(directory: root)
        _ = NSApplication.shared
        let catalog = try GeoCatalog.load()
        let journeyWindow = await show(JourneyEditor(library: library))
        let name = try XCTUnwrap(
            textField(
                in: try XCTUnwrap(journeyWindow.contentView), id: "journey.name", placeholder: "例如，春日的关西"))
        try replaceText("海与列岛", in: name, window: journeyWindow)
        await settle()
        try click(try editorControlCenter("journey.save", in: journeyWindow), in: journeyWindow)
        await settle()
        journeyWindow.close()
        let journey = try XCTUnwrap(library.journeys.first)
        XCTAssertEqual(journey.name, "海与列岛")

        try await add(
            "Shanghai", expectedRegion: "CN-310000", to: journey, library: library, catalog: catalog)
        try await add("Tokyo", expectedRegion: "JPN", to: journey, library: library, catalog: catalog)
        let shanghai = try XCTUnwrap(library.visits.first { $0.regionID == "CN-310000" })
        let tokyo = try XCTUnwrap(library.visits.first { $0.regionID == "JPN" })
        XCTAssertEqual(tokyo.city, "东京")
        XCTAssertEqual(tokyo.cityID, catalog.search("Tokyo").first?.id)
        XCTAssertEqual(shanghai.cityID, "CN-310000")
        XCTAssertEqual(library.visits.sorted(by: Visit.chronological).map(\.id), [shanghai.id, tokyo.id])

        let state = AtlasState()
        let detail = await show(VisitDetail(visit: tokyo, library: library, journey: journey, state: state))
        try primaryButton(in: detail)
        await settle()
        detail.close()
        guard case .visit(let item, _, _) = state.sheet, let item else { return XCTFail("到访详情的编辑按钮未打开所选记录") }
        XCTAssertEqual(item.id, tokyo.id)

        var committed: [Visit] = []
        let editor = await show(
            VisitEditor(library: library, catalog: catalog, visit: item) { committed.append($0) })
        defer { editor.close() }
        let editorName = try XCTUnwrap(
            textField(in: try XCTUnwrap(editor.contentView), id: "visit.name", placeholder: "地点名称"))
        try replaceText(" ", in: editorName, window: editor)
        await settle()
        try click(try editorControlCenter("visit.save", in: editor), in: editor)
        await settle()
        XCTAssertEqual(library.visits.first { $0.id == tokyo.id }?.placeName, tokyo.placeName)
        XCTAssertTrue(committed.isEmpty)
        try replaceText("东京的初雪", in: editorName, window: editor)
        await settle()
        try click(try editorControlCenter("visit.save", in: editor), in: editor)
        await settle()
        let reloaded = TravelLibrary(directory: root)
        XCTAssertEqual(reloaded.visits.first { $0.id == tokyo.id }?.placeName, "东京的初雪")
        XCTAssertEqual(committed, reloaded.visits.filter { $0.id == tokyo.id })
        XCTAssertEqual(Set(reloaded.visits.compactMap(\.journeyID)), [journey.id])
        XCTAssertEqual(reloaded.visits.count, 2)
    }
}
