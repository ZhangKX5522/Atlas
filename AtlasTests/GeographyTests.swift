import XCTest
@testable import Atlas

final class GeographyTests: XCTestCase {
    func testExportFramingFitsAnEntireWorldAndEveryChinaComponent() throws {
        let catalog = try GeoCatalog.load()
        let world = AtlasExportScope.world.viewport(in: catalog)
        XCTAssertEqual(world.camera.center, .zero)
        XCTAssertEqual(world.extent.width, 360, accuracy: 0.1)
        XCTAssertLessThanOrEqual(world.extent.minY, -AtlasProjection.polarY + 1e-6)
        XCTAssertGreaterThanOrEqual(world.extent.maxY, AtlasProjection.polarY - 1e-6)
        let china = AtlasExportScope.china.viewport(in: catalog)
        let sheet = CGRect(origin: .zero, size: china.size).insetBy(dx: 8, dy: 8)
        let units = try ["CHN", "HKG", "MAC", "TWN"].map { try XCTUnwrap(catalog.regionsByID[$0]) } + catalog.prefectures
        for region in units {
            for shape in region.polygons {
                let box = shape.bounds
                XCTAssertTrue(sheet.contains(china.screen(CGPoint(x: box.west, y: -AtlasProjection.northing(box.north)))), region.id)
                XCTAssertTrue(sheet.contains(china.screen(CGPoint(x: box.east, y: -AtlasProjection.northing(box.south)))), region.id)
            }
        }
        XCTAssertLessThan(china.extent.width, 100)
    }

    func testPublishedCoverageAndEveryRegionAnchor() throws {
        let atlas = try GeoCatalog.load()
        XCTAssertEqual(atlas.countries.count, 258)
        XCTAssertEqual(atlas.prefectures.count, 369)
        XCTAssertEqual(atlas.regionsByID.count, 627)
        for region in atlas.countries + atlas.prefectures {
            XCTAssertFalse(region.polygons.isEmpty, region.id)
            XCTAssertFalse(region.coarsePolygons.isEmpty, region.id)
            XCTAssertEqual(atlas.region(at: region.center, includingPrefectures: region.kind == .prefecture)?.id, region.id)
        }
    }

    func testPrefecturesAndSpecialAdministration() throws {
        let atlas = try GeoCatalog.load()
        let cases: [(Double, Double, String)] = [
            (121.4737, 31.2304, "CN-310000"), (116.4074, 39.9042, "CN-110000"),
            (117.2000, 39.1333, "CN-120000"), (106.5516, 29.5630, "CN-500000"),
            (114.0579, 22.5431, "CN-440300"), (120.1551, 30.2741, "CN-330100"),
            (102.1875, 38.5162, "CN-620300"), (80.2651, 41.1688, "CN-652900"),
            (101.4851, 47.0150, "MNG"), (101.7068, 26.5824, "CN-510400"),
            (100.2676, 25.6065, "CN-532900"), (112.6019, 35.0672, "CN-419001"),
            (114.1694, 22.3193, "HKG"), (113.5439, 22.1987, "MAC"), (121.5654, 25.0330, "TWN")
        ]
        for (lon, lat, id) in cases {
            let coordinate = GeoPoint(longitude: lon, latitude: lat)
            XCTAssertEqual(atlas.region(at: coordinate)?.id, id, "\(lon), \(lat)")
            if id.hasPrefix("CN-") {
                XCTAssertEqual(atlas.region(at: coordinate, includingPrefectures: false)?.id, "CHN")
            }
        }
    }

    func testContinentsIslandsEnclavesAndOcean() throws {
        let atlas = try GeoCatalog.load()
        let coordinates: [(Double, Double, String?)] = [
            (139.6917, 35.6895, "JPN"), (126.9780, 37.5665, "KOR"), (2.3522, 48.8566, "FRA"),
            (-157.8583, 21.3069, "USA"), (-52.3324, 4.9333, "FRA"),
            (27.4833, -29.3167, "LSO"), (12.4534, 41.9029, "VAT"),
            (178.43, -18.10, "FJI"), (-179.98, -16.827, "FJI"),
            (0, 0, nil), (.nan, 31, nil), (200, 35, nil)
        ]
        for (lon, lat, id) in coordinates {
            XCTAssertEqual(atlas.region(at: GeoPoint(longitude: lon, latitude: lat))?.id, id, "\(lon), \(lat)")
        }
    }

    func testSearchKeepsHomonymsAndTheirCountryAndSubdivision() throws {
        let atlas = try GeoCatalog.load()
        for query in ["上海", "上海市", "Shanghai", "SHÀNG HǍI", "CN-310000"] {
            XCTAssertEqual(atlas.search(query).first?.regionID, "CN-310000", query)
        }
        let sydney = atlas.search("Sydney")
        XCTAssertTrue(sydney.contains { $0.countryID == "AUS" })
        XCTAssertTrue(sydney.contains { $0.countryID == "CAN" })
        XCTAssertEqual(atlas.search("Sydney Canada").first?.countryID, "CAN")
        let springfield = atlas.search("Springfield").filter { $0.countryID == "USA" }
        XCTAssertGreaterThan(Set(springfield.compactMap(\.subdivision)).count, 1)
        XCTAssertEqual(atlas.search("东京").first?.regionID, "JPN")
        XCTAssertEqual(atlas.search("서울특별시").first?.regionID, "KOR")
        XCTAssertEqual(atlas.search("臺北").first?.regionID, "TWN")
        XCTAssertEqual(atlas.search("Juba").first?.regionID, "SSD")
        XCTAssertEqual(atlas.search("Longyearbyen").first?.regionID, "NOR")
        XCTAssertEqual(atlas.search("东京", limit: 0), [])
        XCTAssertEqual(atlas.search("zqzq不存在的地名"), [])
        XCTAssertEqual(atlas.search("..."), [])
    }

    func testPolygonHoleExcludedAndNearbyLandSelectable() {
        func point(_ x: Double, _ y: Double) -> GeoPoint { GeoPoint(longitude: x, latitude: y) }
        let area = GeoPolygon(rings: [
            [point(0,0), point(9,0), point(9,9), point(0,9), point(0,0)],
            [point(2,2), point(2,6), point(6,6), point(6,2), point(2,2)]
        ])
        XCTAssertTrue(area.contains(point(1, 3)))
        XCTAssertFalse(area.contains(point(3, 3)))
        XCTAssertFalse(area.contains(point(12, 4)))
        XCTAssertFalse(GeoPolygon(rings: []).contains(point(0, 0)))
    }

    func testRejectsMissingUnknownAndTruncatedMapData() throws {
        let meta = try AtlasResources.geographyURL("AtlasGazetteer", "json")
        let rawMetadata = try Data(contentsOf: meta)
        XCTAssertThrowsError(try GeoCatalog(metadata: rawMetadata, geometry: Data()))
        XCTAssertThrowsError(try GeoCatalog(metadata: rawMetadata, geometry: Data("AAAAAAAA".utf8)))
        let geo = try AtlasResources.geographyURL("AtlasBoundaries", "atlasgeo")
        var rawGeo = try Data(contentsOf: geo)
        rawGeo.removeLast(4)
        XCTAssertThrowsError(try GeoCatalog(metadata: rawMetadata, geometry: rawGeo))
    }
}
