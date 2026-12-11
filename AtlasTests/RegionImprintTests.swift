import XCTest
import CoreGraphics
@testable import Atlas

@MainActor
final class RegionImprintTests: XCTestCase {
    private func counts(_ path: CGPath) -> (rings: Int, lines: Int) {
        var rings = 0
        var lines = 0
        path.applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint: rings += 1
            case .addLineToPoint: lines += 1
            default: break
            }
        }
        return (rings, lines)
    }

    func testHongKongAndMacaoKeepTheirMajorIslands() throws {
        let catalog = try GeoCatalog.load()
        for (id, ringCount, minimumLines) in [("HKG", 4, 350), ("MAC", 2, 50)] {
            let region = try XCTUnwrap(catalog.regionsByID[id])
            let path = try XCTUnwrap(RegionImprint.normalizedOutline(for: region))
            let rendered = counts(path)
            XCTAssertEqual(rendered.rings, ringCount, id)
            XCTAssertGreaterThanOrEqual(rendered.lines, minimumLines, id)
            XCTAssertGreaterThan(path.boundingBoxOfPath.width, 0.50, id)
            XCTAssertGreaterThan(path.boundingBoxOfPath.height, 0.65, id)
        }
    }

    func testEveryImprintAvoidsSingleTrianglesAndRetainsGeographicCoverage() throws {
        let catalog = try GeoCatalog.load()
        var unrepresented = Set<String>()
        for region in catalog.countries + catalog.prefectures {
            guard let path = RegionImprint.normalizedOutline(for: region) else {
                unrepresented.insert(region.id)
                continue
            }
            XCTAssertGreaterThan(counts(path).lines, 3, region.id)
            let bounds = path.boundingBoxOfPath
            XCTAssertTrue(CGRect(x: -0.00001, y: -0.00001, width: 1.00002, height: 1.00002).contains(bounds), region.id)
            XCTAssertEqual(max(bounds.width, bounds.height), 1, accuracy: 0.00001, region.id)
        }
        XCTAssertEqual(unrepresented, ["CSI", "SER"])
        for id in ["BJN", "SCR", "VAT"] {
            let region = try XCTUnwrap(catalog.regionsByID[id])
            XCTAssertEqual(region.polygons.first?.rings.first?.count, 4, "Map layer stays independent of the imprint for " + id)
            let outline = try XCTUnwrap(RegionImprint.normalizedOutline(for: region))
            XCTAssertGreaterThan(counts(outline).lines, 3, id)
        }
    }
}
