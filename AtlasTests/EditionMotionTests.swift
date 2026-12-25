import AppKit
import QuartzCore
import SwiftUI
import XCTest
@testable import Atlas

/// Measures main-thread scheduling only. A display-link callback is not a presented frame.
@MainActor
final class EditionMotionTests: XCTestCase {
    @MainActor private final class Probe: NSObject {
        var times: [Double] = []
        @objc func tick(_ link: CADisplayLink) { times.append(CACurrentMediaTime()) }
    }

    func testDirectoryAndYearTransitionsUnderDisplayLink() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = TravelLibrary(directory: folder)
        let catalog = try GeoCatalog.load()
        let journey = Journey(name: "年鉴")
        try library.save(journey)
        for (i, query) in ["Tokyo","Paris","Seoul"].enumerated() {
            let city = try XCTUnwrap(catalog.search(query).first)
            var visit = Visit()
            visit.placeName = city.name
            visit.countryName = city.countryName
            visit.countryID = city.countryID
            visit.regionID = city.regionID
            visit.latitude = city.coordinate.latitude
            visit.longitude = city.coordinate.longitude
            visit.arrival = try XCTUnwrap(EditorCalendar.parse("2026-0\(i+1)-01"))
            visit.journeyID = journey.id
            try library.save(visit)
        }
        let state = AtlasState()
        let host = NSHostingController(rootView: AtlasWindow(library: library, state: state))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1180,height:730))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for:.seconds(1.5))
        let probe = Probe()
        let link = host.view.displayLink(target: probe, selector: #selector(Probe.tick(_:)))
        link.add(to:.main,forMode:.common)
        defer { link.invalidate() }
        try await Task.sleep(for: .seconds(2))
        let idle = zip(probe.times,probe.times.dropFirst()).map { ($1-$0)*1000 }.sorted()
        if idle.count > 10 {
            print("ATLAS_IDLE screen=\(window.screen?.maximumFramesPerSecond ?? 0) callbacks=\(idle.count) p50=\(idle[idle.count/2]) p95=\(idle[idle.count*95/100]) max=\(idle.last!)")
        }
        probe.times.removeAll()
        for destination in [AtlasSection.journeys,.insights,.map,.insights,.journeys,.map] {
            state.contents = true
            try await Task.sleep(for:.milliseconds(420))
            state.navigate(destination)
            try await Task.sleep(for:.milliseconds(550))
            XCTAssertFalse(state.contents)
        }
        let gaps = zip(probe.times,probe.times.dropFirst()).map { ($1-$0)*1000 }.sorted()
        if gaps.count > 10 {
            print("ATLAS_EDITION callbacks=\(gaps.count) p50=\(gaps[gaps.count/2]) p95=\(gaps[gaps.count*95/100]) max=\(gaps.last!) above33ms=\(gaps.filter{$0>33.4}.count)")
        }
    }
}
