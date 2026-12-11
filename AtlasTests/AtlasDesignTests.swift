import AppKit
import SwiftUI
import XCTest

@testable import Atlas

@MainActor
final class AtlasDesignTests: XCTestCase {
    func testPrintedTextAndNavigationContrastInBothAppearances() throws {
        let pairs: [(String, Color, Color)] = [
            ("body", Ink.text, Ink.paper), ("secondary", Ink.muted, Ink.paper),
            ("caption on warm paper", Ink.faint, Ink.sidebar), ("caption on selection", Ink.faint, Ink.selected),
            ("binding", Ink.bindingMuted, Ink.binding), ("active index tab", Ink.bindingText, Ink.bindingSelection),
            ("primary action", Ink.onSolid, Ink.solid), ("accent action", Ink.accent, Ink.paper),
            ("brass on paper", Ink.gold, Ink.paper)
        ]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                for (label, foreground, background) in pairs {
                    let a = luminance(foreground), b = luminance(background)
                    XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5,
                                                "\(label), \(name.rawValue)")
                }
            }
        }
    }

    private func luminance(_ color: Color) -> CGFloat {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return .nan }
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
    }

    func testRegionImprintPreservesPacificSeamAndInteriorHole() throws {
        func polygon(_ rings: [[(Double, Double)]]) -> GeoPolygon {
            GeoPolygon(rings: rings.map { ring in ring.map { GeoPoint(longitude: $0.0, latitude: $0.1) } })
        }
        let land = polygon([[(178, -2), (-178, -2), (-178, 2), (178, 2), (178, -2)],
                            [(179, -1), (179, 1), (-179, 1), (-179, -1), (179, -1)]])
        let isolate = polygon([[(5, 5), (6, 5), (6, 6), (5, 6), (5, 5)]])
        let region = GeoRegion(id: "test", name: "", englishName: "", countryID: "", continent: "",
                               center: GeoPoint(longitude: 178.5, latitude: 0), kind: .country,
                               subdivision: nil, polygons: [land, isolate], coarsePolygons: [])
        let path = try XCTUnwrap(RegionImprint.normalizedOutline(for: region))
        XCTAssertLessThanOrEqual(path.boundingBoxOfPath.width, 1.00001)
        XCTAssertGreaterThan(path.boundingBoxOfPath.width, 0.90)
        XCTAssertTrue(path.contains(CGPoint(x: 0.1, y: 0.5), using: .evenOdd))
        XCTAssertFalse(path.contains(CGPoint(x: 0.5, y: 0.5), using: .evenOdd))
    }
}
